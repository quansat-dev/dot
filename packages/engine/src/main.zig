const std = @import("std");
const model = @import("model");
const api = @import("backend_api");
const backend = @import("backend");
const shutdown_mod = @import("shutdown");

const Printer = struct {
    pub fn onEvent(
        _: ?*anyopaque,
        observed: model.ObservedEvent,
    ) void {
        var app = observed.app;
        const app_ptr: ?*const model.AppInfo = if (app) |*a| a else null;

        const app_name = model.displayName(app_ptr);
        const app_id = model.displayId(app_ptr);

        switch (observed.event) {
            .key => |e| std.debug.print(
                "key {s} code={d} state={d} time={d} app={s} id={s}\n",
                .{
                    if (e.action == .press) "press" else "release",
                    e.code,
                    e.state,
                    e.time,
                    app_name,
                    app_id,
                },
            ),
            .button => |e| std.debug.print(
                "mouse {s} button={d} x={d} y={d} app={s} id={s}\n",
                .{
                    if (e.action == .press) "press" else "release",
                    e.button,
                    e.x,
                    e.y,
                    app_name,
                    app_id,
                },
            ),
            .motion => |e| std.debug.print(
                "mouse move x={d} y={d} app={s} id={s}\n",
                .{ e.x, e.y, app_name, app_id },
            ),
        }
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

    var b = backend.init(.{
        .allocator = allocator,
        .io = io,
        .shutdown_fd = shutdown.fd(),
    }) catch |err| fatal(err);
    defer b.deinit();

    const sink: api.Sink = .{ .on_event = Printer.onEvent };

    std.debug.print("dot engine: listening for keyboard + mouse events...\n", .{});

    b.listen(sink) catch |err| fatal(err);
}
