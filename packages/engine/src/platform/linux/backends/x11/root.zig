//! X11 backend for the Linux OS

const x11_c = @import("x11_c");
const std = @import("std");
const shared = @import("shared");
const syspoll = @import("syspoll");
const contract = @import("backend_contract");

const x11_connection = @import("connection.zig");
const x11_atoms = @import("atoms.zig");
const x11_apps = @import("apps.zig");
const x11_record = @import("record.zig");
const constants = @import("constants.zig");

pub const Backend = struct {
    io: std.Io,
    connection: x11_connection.Connection,
    atoms: x11_atoms.Atoms,
    apps: x11_apps.AppLookup,
    shutdown: ?*syspoll.Shutdown,
    sink: shared.Sink,

    record_state: x11_record.State,

    /// Opens the control and data X11 displays and interns the atoms used by the backend.
    pub fn init(options: contract.BackendInitOptions) !Backend {
        var connection = try x11_connection.open();
        errdefer connection.deinit();

        const atoms = try x11_atoms.intern(connection.control);

        var apps = x11_apps.AppLookup.init(options.allocator);
        errdefer apps.deinit();

        return .{
            .io = options.io,
            .connection = connection,
            .apps = apps,
            .atoms = atoms,
            .shutdown = options.shutdown,
            .sink = options.sink,
            .record_state = undefined,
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
        if (x11_c.XRecordQueryVersion(control, &major, &minor) == 0)
            return error.RecordExtensionUnavailable;

        const range_ptr = x11_c.XRecordAllocRange();
        if (range_ptr == null) return error.OutOfMemory;
        defer x11_c.free(@ptrCast(range_ptr));

        const range: *x11_c.XRecordRange = @ptrCast(&range_ptr[0]);
        range.* = std.mem.zeroes(x11_c.XRecordRange);
        range.device_events.first = constants.key_press;
        range.device_events.last = constants.motion_notify;
        var ranges = [_][*c]x11_c.XRecordRange{range_ptr};

        var clients = [_]x11_c.XRecordClientSpec{@intCast(x11_c.XRecordAllClients)};

        const ctx = x11_c.XRecordCreateContext(control, 0, &clients, 1, &ranges, 1);
        if (ctx == 0) return error.ContextCreationFailed;
        defer _ = x11_c.XRecordFreeContext(control, ctx);

        // The context is created on the control connection but enabled on the data
        // connection. Flush first so the server knows the context before the data
        // connection references it.
        _ = x11_c.XSync(control, 0);

        if (x11_c.XRecordEnableContextAsync(data, ctx, onRecord, @ptrCast(self)) == 0)
            return error.ContextEnableFailed;
        defer _ = x11_c.XRecordDisableContext(control, ctx);

        var fds = [_]std.posix.pollfd{
            .{
                .fd = x11_c.XConnectionNumber(data),
                .events = std.posix.POLL.IN,
                .revents = 0,
            },
            .{
                .fd = if (self.shutdown) |s| s.fd else -1,
                .events = std.posix.POLL.IN,
                .revents = 0,
            },
        };
        const count: usize = if (self.shutdown != null) 2 else 1;

        while (true) {
            fds[0].revents = 0;
            if (count == 2) fds[1].revents = 0;

            _ = try std.posix.poll(fds[0..count], -1);

            // Drain X data before honouring shutdown, so final input is not lost.
            if (fds[0].revents != 0) {
                while (x11_c.XPending(data) > 0) x11_c.XRecordProcessReplies(data);
            }

            if (count == 2 and fds[1].revents != 0) {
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
fn onRecord(closure: x11_c.XPointer, raw: [*c]x11_c.XRecordInterceptData) callconv(.c) void {
    if (raw == null) return;
    defer x11_c.XRecordFreeData(raw);

    const ctx: *Backend = @ptrCast(@alignCast(closure));
    const data: *x11_c.XRecordInterceptData = @ptrCast(&raw[0]);
    if (data.category != constants.record_from_server) return;

    const byte_len: usize = @intCast(data.data_len * 4);
    if (byte_len != @sizeOf(x11_c.xEvent)) return;
    const bytes = data.data[0..byte_len];
    const x11_event: *const x11_c.xEvent = @ptrCast(@alignCast(bytes.ptr));

    const event = switch (x11_event.u.u.type) {
        constants.key_press, constants.key_release => shared.event.Event{
            .key = .{
                .meta = .{
                    .app = ctx.apps.active(ctx.connection.control, ctx.atoms) catch null,
                    .time = shared.time.Timestamp.now(ctx.io),
                },
                .detail = .{
                    .action = if (x11_event.u.u.type == constants.key_press) .press else .release,
                    .code = @intCast(x11_event.u.u.detail),
                    // there is more data via .u.u.keyButtonPointer, but we don't need them for now
                },
            },
        },
        constants.button_press, constants.button_release => shared.event.Event{
            .click = .{
                .meta = .{
                    .app = ctx.apps.active(ctx.connection.control, ctx.atoms) catch null,
                    .time = shared.time.Timestamp.now(ctx.io),
                },
                .detail = .{
                    .action = if (x11_event.u.u.type == constants.button_press) .press else .release,
                    .button = @intCast(x11_event.u.u.detail),
                    .x = @intCast(x11_event.u.keyButtonPointer.rootX),
                    .y = @intCast(x11_event.u.keyButtonPointer.rootY),
                },
            },
        },
        constants.motion_notify => shared.event.Event{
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
