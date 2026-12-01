//! X11 backend for the Linux OS

const std = @import("std");

const shared = @import("shared");
const x11 = struct {
    pub const c = @import("x11_c");
    pub const atoms = @import("atoms.zig");
    pub const apps = @import("apps.zig");
    pub const connection = @import("connection.zig");
    pub const constants = @import("constants.zig");
    pub const property = @import("property.zig");
};
const platform = struct {
    pub const syspoll = @import("syspoll");
    pub const contract = @import("backend_contract");
};

pub const Backend = struct {
    io: std.Io,
    connection: x11.connection.Connection,
    atoms: x11.atoms.Atoms,
    apps: x11.apps.AppLookup,
    tick: *platform.syspoll.Timer,
    shutdown: ?*platform.syspoll.Shutdown,
    sink: platform.contract.Sink,

    /// Opens the control and data X11 displays and interns the atoms used by the backend.
    pub fn init(options: platform.contract.InitOptions) !Backend {
        var connection = try x11.connection.open();
        errdefer connection.deinit();

        const atoms = try x11.atoms.intern(connection.control);

        var apps = x11.apps.AppLookup.init(options.allocator);
        errdefer apps.deinit();

        return .{
            .io = options.io,
            .connection = connection,
            .apps = apps,
            .atoms = atoms,
            .shutdown = options.shutdown,
            .tick = options.tick,
            .sink = options.sink,
        };
    }

    /// Closes both X11 connections and releases the app-info cache.
    ///
    /// The data display is closed first: its XRecord async handler may still
    /// deliver already-queued intercepts during `XCloseDisplay`.
    pub fn deinit(self: *Backend) void {
        self.connection.deinit();
        self.apps.deinit();
    }

    /// Configures the XRecord context and blocks while delivering decoded events
    /// to `sink`.
    ///
    /// Configuration uses the control connection; the event stream uses the data
    /// connection. The context is created before it is enabled on `data`.
    pub fn listen(self: *Backend) !void {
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
        defer _ = x11.c.XRecordFreeContext(control, ctx);

        // The context is created on the control connection but enabled on the data
        // connection. Flush first so the server knows the context before the data
        // connection references it.
        _ = x11.c.XSync(control, 0);

        if (x11.c.XRecordEnableContextAsync(data, ctx, onRecord, @ptrCast(self)) == 0)
            return error.ContextEnableFailed;
        defer _ = x11.c.XRecordDisableContext(control, ctx);

        var fds = [_]std.posix.pollfd{
            .{
                .fd = x11.c.XConnectionNumber(data),
                .events = std.posix.POLL.IN,
                .revents = 0,
            },
            .{
                .fd = self.tick.fd,
                .events = std.posix.POLL.IN,
                .revents = 0,
            },
            .{
                .fd = if (self.shutdown) |s| s.fd else -1,
                .events = std.posix.POLL.IN,
                .revents = 0,
            },
        };

        while (true) {
            for (&fds) |*poll_fd| poll_fd.revents = 0;

            _ = try std.posix.poll(&fds, -1);

            // Drain X data before honouring shutdown, so final input is not lost.
            if (fds[0].revents != 0) {
                while (x11.c.XPending(data) > 0) x11.c.XRecordProcessReplies(data);
            }

            if (fds[1].revents != 0) {
                self.tick.drain();
                self.sink.on_tick(self.sink.context);
            }

            if (fds[2].revents != 0) {
                (self.shutdown orelse unreachable).drain();
                break;
            }
        }
    }
};

/// C ABI callback invoked by XRecord with intercepted X11 data.
///
/// Stamps time first, filters bookkeeping records, decodes one X11 event,
/// resolves the active app, and forwards an owned `ObservedEvent` to the sink.
/// `closure` points to the backend-owned `State`.
fn onRecord(closure: x11.c.XPointer, raw: [*c]x11.c.XRecordInterceptData) callconv(.c) void {
    if (raw == null) return;
    defer x11.c.XRecordFreeData(raw);

    const ctx: *Backend = @ptrCast(@alignCast(closure));
    const data: *x11.c.XRecordInterceptData = @ptrCast(&raw[0]);
    if (data.category != x11.constants.record_from_server) return;

    const byte_len: usize = @intCast(data.data_len * 4);
    if (byte_len != @sizeOf(x11.c.xEvent)) return;
    const bytes = data.data[0..byte_len];
    const x11_event: *const x11.c.xEvent = @ptrCast(@alignCast(bytes.ptr));

    const event = switch (x11_event.u.u.type) {
        x11.constants.key_press, x11.constants.key_release => shared.event.Event{
            .key = .{
                .meta = .{
                    .app = ctx.apps.active(ctx.connection.control, ctx.atoms) catch null,
                    .time = shared.time.Timestamp.now(ctx.io),
                },
                .detail = .{
                    .action = if (x11_event.u.u.type == x11.constants.key_press) .press else .release,
                    .code = @intCast(x11_event.u.u.detail),
                    // there is more data via .u.u.keyButtonPointer, but we don't need them for now
                },
            },
        },
        x11.constants.button_press, x11.constants.button_release => shared.event.Event{
            .click = .{
                .meta = .{
                    .app = ctx.apps.active(ctx.connection.control, ctx.atoms) catch null,
                    .time = shared.time.Timestamp.now(ctx.io),
                },
                .detail = .{
                    .action = if (x11_event.u.u.type == x11.constants.button_press) .press else .release,
                    .button = @intCast(x11_event.u.u.detail),
                    .x = @intCast(x11_event.u.keyButtonPointer.rootX),
                    .y = @intCast(x11_event.u.keyButtonPointer.rootY),
                },
            },
        },
        x11.constants.motion_notify => shared.event.Event{
            .motion = .{
                .meta = .{
                    .app = ctx.apps.active(ctx.connection.control, ctx.atoms) catch null,
                    .time = shared.time.Timestamp.now(ctx.io),
                },
                .detail = .{
                    .x = @intCast(x11_event.u.keyButtonPointer.rootX),
                    .y = @intCast(x11_event.u.keyButtonPointer.rootY),
                },
            },
        },
        else => null,
    } orelse return;

    ctx.sink.on_event(ctx.sink.context, event);
}
