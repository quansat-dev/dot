const std = @import("std");
const platform = @import("platform");
const shared = @import("shared");

/// Debug sink.
///
/// Mouse buttons/motion are temporarily printed only when the active app id
/// changes; this makes app-switch observations visible without a motion flood.
/// Keyboard events are always printed. This filtering is test-only scaffolding.
const Printer = struct {
    last_app_id: shared.app.AppString = shared.app.AppString.init(),
    has_last_app: bool = false,

    pub fn sink(self: *Printer) platform.backend.Sink {
        return .{
            .context = @ptrCast(self),
            .on_event = onEvent,
        };
    }

    fn onEvent(
        ctx: ?*anyopaque,
        event: shared.event.Event,
    ) void {
        const self: *Printer = @ptrCast(@alignCast(ctx.?));

        const app = event.meta().app orelse shared.app.App.init();
        const app_id = app.id.slice();
        const app_name = app.name.slice();
        switch (event) {
            .key => |e| {
                self.rememberApp(app_id);
                std.debug.print(
                    "key {s} code={d} app={s} id={s}\n",
                    .{
                        if (e.detail.action == .press) "press" else "release",
                        e.detail.code,
                        app_name,
                        app_id,
                    },
                );
            },
            .click => |e| {
                if (!self.appChanged(app_id)) return;
                self.rememberApp(app_id);
                std.debug.print(
                    "mouse {s} button={d} x={d} y={d} app={s} id={s}\n",
                    .{
                        if (e.detail.action == .press) "press" else "release",
                        e.detail.button,
                        e.detail.x,
                        e.detail.y,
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
                    .{ e.detail.x, e.detail.y, app_name, app_id },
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

    var shutdown = platform.syspoll.Shutdown.init() catch |err| fatal(err);
    defer shutdown.deinit();

    var printer: Printer = .{};

    var b = platform.backend.Backend.init(.{
        .allocator = allocator,
        .io = io,
        .shutdown = &shutdown,
        .sink = printer.sink(),
    }) catch |err| fatal(err);
    defer b.deinit();

    std.debug.print("dot engine: listening for activities...\n", .{});

    b.listen() catch |err| fatal(err);
}
