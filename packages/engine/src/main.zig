const std = @import("std");
const model = @import("model");
const api = @import("backend_api");
const backend = @import("backend");
const shutdown_mod = @import("shutdown");

/// Debug sink.
///
/// Mouse buttons/motion are temporarily printed only when the active app id
/// changes; this makes app-switch observations visible without a motion flood.
/// Keyboard events are always printed. This filtering is test-only scaffolding.
const Printer = struct {
    last_app_id: model.Name = .{},
    has_last_app: bool = false,

    pub fn sink(self: *Printer) api.Sink {
        return .{
            .context = @ptrCast(self),
            .on_event = onEvent,
        };
    }

    fn onEvent(
        ctx: ?*anyopaque,
        observed: model.ObservedEvent,
    ) void {
        const self: *Printer = @ptrCast(@alignCast(ctx.?));

        var app = observed.app;
        const app_ptr: ?*const model.AppInfo = if (app) |*a| a else null;

        const app_name = model.displayName(app_ptr);
        const app_id = model.displayId(app_ptr);

        switch (observed.event) {
            .key => |e| {
                self.rememberApp(app_id);
                std.debug.print(
                    "key {s} code={d} state={d} time={d} app={s} id={s}\n",
                    .{
                        if (e.action == .press) "press" else "release",
                        e.code,
                        e.state,
                        e.time,
                        app_name,
                        app_id,
                    },
                );
            },
            .button => |e| {
                if (!self.appChanged(app_id)) return;
                self.rememberApp(app_id);
                std.debug.print(
                    "mouse {s} button={d} x={d} y={d} app={s} id={s}\n",
                    .{
                        if (e.action == .press) "press" else "release",
                        e.button,
                        e.x,
                        e.y,
                        app_name,
                        app_id,
                    },
                );
            },
            .motion => |e| {
                if (!self.appChanged(app_id)) return;
                self.rememberApp(app_id);
                std.debug.print(
                    "mouse move x={d} y={d} app={s} id={s}\n",
                    .{ e.x, e.y, app_name, app_id },
                );
            },
        }
    }

    fn appChanged(self: *const Printer, app_id: []const u8) bool {
        if (!self.has_last_app) return true;
        return !std.mem.eql(u8, self.last_app_id.slice(), app_id);
    }

    fn rememberApp(self: *Printer, app_id: []const u8) void {
        self.last_app_id.set(app_id);
        self.has_last_app = true;
    }
};

fn fatal(err: anyerror) noreturn {
    std.debug.print("dot engine: {s}\n", .{@errorName(err)});
    std.process.exit(1);
}

pub fn main() void {
    const allocator = std.heap.page_allocator;

    var io_impl = std.Io.Threaded.init(allocator, .{});
    defer io_impl.deinit();
    const io = io_impl.io();

    var shutdown = shutdown_mod.Shutdown.init() catch |err| fatal(err);
    defer shutdown.deinit();

    var printer: Printer = .{};
    const sink = printer.sink();

    var b = backend.Backend.init(.{
        .allocator = allocator,
        .io = io,
        .shutdown_fd = shutdown.fd(),
    }) catch |err| fatal(err);
    defer b.deinit();

    std.debug.print("dot engine: listening for activities...\n", .{});

    b.listen(sink) catch |err| fatal(err);
}
