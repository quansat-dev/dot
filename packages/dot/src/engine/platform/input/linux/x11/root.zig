//! X11 input backend for the Linux OS

const std = @import("std");

const contract = @import("engine").lib.platform.InputContract;
const shared = @import("engine").lib.shared;
const x11 = struct {
    pub const c = @import("x11_c");
    pub const atoms = @import("atoms.zig");
    pub const apps = @import("apps.zig");
    pub const connection = @import("connection.zig");
    pub const constants = @import("constants.zig");
    pub const keymap = @import("keymap.zig");
    pub const property = @import("property.zig");
};

pub const Input = struct {
    pub const InitOptions = contract.InitOptions;
    pub const StartOptions = contract.StartOptions;
    pub const Listener = contract.Listener;

    // set on init
    io: std.Io,
    connection: x11.connection.Connection,
    atoms: x11.atoms.Atoms,
    apps: x11.apps.AppLookup,
    keymap: x11.keymap.Keymap,
    logger: *const shared.Logger,

    // set on start
    listener: ?Listener = null,
    thread: ?std.Thread = null,
    stop_fd: std.posix.fd_t = -1,
    record_ctx: x11.c.XRecordContext = 0,

    /// Opens the control and data X11 displays and interns the atoms used by the backend
    pub fn init(options: InitOptions) !Input {
        // Calls `XInitThreads` before any Xlib because the capture loop runs on its own thread
        if (x11.c.XInitThreads() == 0) return error.XInitThreadsFailed;

        var connection = try x11.connection.open();
        errdefer connection.deinit();

        const atoms = try x11.atoms.intern(connection.control);

        var apps = x11.apps.AppLookup.init(options.allocator);
        errdefer apps.deinit();

        const keymap = try x11.keymap.Keymap.init(.{
            .display = connection.control,
            .logger = options.logger,
        });

        return .{
            .io = options.io,
            .connection = connection,
            .apps = apps,
            .atoms = atoms,
            .keymap = keymap,
            .logger = options.logger,
        };
    }

    /// Stops capture, closes X11 connections and releases the app-info cache
    pub fn deinit(self: *Input) void {
        // Joins the capture thread first: XRecord async handler may still deliver
        // already-queued intercepts during `XCloseDisplay`
        self.stop();
        self.connection.deinit();
        self.apps.deinit();
    }

    /// Configures the XRecord context and starts the capture thread
    pub fn start(self: *Input, options: StartOptions) !void {
        if (self.thread != null) return error.InputAlreadyStarted;

        // Sets listener here instead of in .init() because the context oftens points to the parent
        // structs that own this Input instance, which is not available at init time yet.
        self.listener = options.listener;

        const data = self.connection.data;
        const control = self.connection.control;

        var major: c_int = 0;
        var minor: c_int = 0;
        if (x11.c.XRecordQueryVersion(control, &major, &minor) == 0)
            return error.RecordExtensionUnavailable;

        const range_ptr = x11.c.XRecordAllocRange();
        if (range_ptr == null) return error.OutOfMemory;
        defer x11.c.free(@ptrCast(range_ptr));

        const range: *x11.c.XRecordRange = @ptrCast(&range_ptr[0]);
        range.* = std.mem.zeroes(x11.c.XRecordRange);
        range.device_events.first = x11.constants.key_press;
        range.device_events.last = x11.constants.motion_notify;
        var ranges = [_][*c]x11.c.XRecordRange{range_ptr};

        var clients = [_]x11.c.XRecordClientSpec{@intCast(x11.c.XRecordAllClients)};

        const ctx = x11.c.XRecordCreateContext(control, 0, &clients, 1, &ranges, 1);
        if (ctx == 0) return error.ContextCreationFailed;
        errdefer _ = x11.c.XRecordFreeContext(control, ctx);

        // The context is created on the control connection but enabled on the data
        // connection. Flush first so the server knows the context before the data
        // connection references it.
        _ = x11.c.XSync(control, 0);

        if (x11.c.XRecordEnableContextAsync(data, ctx, onRecord, @ptrCast(self)) == 0)
            return error.ContextEnableFailed;
        errdefer _ = x11.c.XRecordDisableContext(control, ctx);

        const stop_fd: std.posix.fd_t = blk: {
            const rc = std.c.eventfd(0, std.os.linux.EFD.CLOEXEC | std.os.linux.EFD.NONBLOCK);
            if (std.posix.errno(rc) != .SUCCESS) return error.StopEventFdFailed;
            break :blk @intCast(rc);
        };
        errdefer _ = std.c.close(stop_fd);

        self.record_ctx = ctx;
        self.stop_fd = stop_fd;
        self.thread = std.Thread.spawn(.{}, capture, .{self}) catch |err| {
            self.record_ctx = 0;
            self.stop_fd = -1;
            self.listener = null;
            return err;
        };
    }

    pub fn stop(self: *Input) void {
        if (self.thread) |thread| {
            // Sends signal to eventfd for thread to exit
            if (self.stop_fd >= 0) {
                const value: u64 = 1;
                const bytes = std.mem.asBytes(&value);
                _ = std.c.write(self.stop_fd, bytes.ptr, bytes.len);
            }

            thread.join();
            self.thread = null;
        }

        if (self.record_ctx != 0) {
            _ = x11.c.XRecordDisableContext(self.connection.control, self.record_ctx);
            _ = x11.c.XRecordFreeContext(self.connection.control, self.record_ctx);
            self.record_ctx = 0;
        }

        if (self.stop_fd >= 0) {
            _ = std.c.close(self.stop_fd);
            self.stop_fd = -1;
        }

        self.listener = null;
    }

    /// Capture thread: waits for X11 data or the backend stop event.
    fn capture(self: *Input) void {
        const data = self.connection.data;

        var fds = [_]std.posix.pollfd{
            .{
                .fd = x11.c.XConnectionNumber(data),
                .events = std.posix.POLL.IN,
                .revents = 0,
            },
            .{
                .fd = self.stop_fd,
                .events = std.posix.POLL.IN,
                .revents = 0,
            },
        };

        while (true) {
            for (&fds) |*poll_fd| poll_fd.revents = 0;

            // TODO: this may have some unexpected implications, revisit later
            _ = std.posix.poll(&fds, -1) catch return;

            if (fds[0].revents != 0) {
                while (x11.c.XPending(data) > 0) x11.c.XRecordProcessReplies(data);
            }

            if (fds[1].revents != 0) {
                // drain the fd
                var buf: [8]u8 = undefined;
                _ = std.posix.read(self.stop_fd, &buf) catch {};
                break;
            }
        }
    }
};

/// C ABI callback invoked by XRecord with intercepted X11 data.
fn onRecord(closure: x11.c.XPointer, raw: [*c]x11.c.XRecordInterceptData) callconv(.c) void {
    if (raw == null) return;
    defer x11.c.XRecordFreeData(raw);

    const ctx: *Input = @ptrCast(@alignCast(closure));
    const data: *x11.c.XRecordInterceptData = @ptrCast(&raw[0]);
    if (data.category != x11.constants.record_from_server) return;

    const byte_len: usize = @intCast(data.data_len * 4);
    if (byte_len != @sizeOf(x11.c.xEvent)) return;
    const bytes = data.data[0..byte_len];
    const x11_event: *const x11.c.xEvent = @ptrCast(@alignCast(bytes.ptr));

    const event = switch (x11_event.u.u.type) {
        x11.constants.key_press => shared.Event{
            .key = .{
                .meta = .{
                    .app = ctx.apps.active(ctx.connection.control, ctx.atoms) catch null,
                    .time = shared.Timestamp.now(ctx.io),
                },
                .detail = .{
                    .code = ctx.keymap.get(@intCast(x11_event.u.u.detail)),
                    // there is more data via .u.u.keyButtonPointer, but we don't need them for now
                },
            },
        },
        x11.constants.button_press => shared.Event{
            .click = .{
                .meta = .{
                    .app = ctx.apps.active(ctx.connection.control, ctx.atoms) catch null,
                    .time = shared.Timestamp.now(ctx.io),
                },
                .detail = .{
                    .button = @intCast(x11_event.u.u.detail),
                    .x = @intCast(x11_event.u.keyButtonPointer.rootX),
                    .y = @intCast(x11_event.u.keyButtonPointer.rootY),
                },
            },
        },
        x11.constants.motion_notify => shared.Event{
            .motion = .{
                .meta = .{
                    .app = ctx.apps.active(ctx.connection.control, ctx.atoms) catch null,
                    .time = shared.Timestamp.now(ctx.io),
                },
                .detail = .{
                    .x = @intCast(x11_event.u.keyButtonPointer.rootX),
                    .y = @intCast(x11_event.u.keyButtonPointer.rootY),
                },
            },
        },
        else => null,
    } orelse return;

    if (ctx.listener) |listener| {
        listener.handle(listener.context, event);
    }
}

test {
    std.testing.refAllDecls(@This());
    // keymap_table.zig lives behind a private nested namespace, so reference it
    // explicitly to pull its test blocks into this module's test binary.
    std.testing.refAllDecls(@import("keymap_table.zig"));
}
