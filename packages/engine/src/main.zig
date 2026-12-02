const std = @import("std");
const platform = @import("platform");
const shared = @import("shared");

fn fatal(err: anyerror) noreturn {
    std.debug.print("dot engine: {s}\n", .{@errorName(err)});
    std.process.exit(1);
}

pub fn main() void {
	// FIXME: keep debug allocator for testing purposes
	// remove once ready for publication
    var debug_allocator = std.heap.DebugAllocator(.{}){};
    defer {
        const check = debug_allocator.deinit();
        if (check == .leak) {
            std.log.err("Memory leak detected!", .{});
        }
    }
    const allocator = debug_allocator.allocator();
    // const allocator = std.heap.page_allocator;

    var io_impl = std.Io.Threaded.init(allocator, .{});
    defer io_impl.deinit();
    const io = io_impl.io();

    var tick = platform.syspoll.Timer.init(platform.syspoll.Timer.default_interval_ns) catch |err| fatal(err);
    defer tick.deinit();

    var shutdown = platform.syspoll.Shutdown.init() catch |err| fatal(err);
    defer shutdown.deinit();

    var reporter = shared.reporter.DebugReporter.init();
    var tracker = shared.tracker.Tracker.init(.{
        .io = io,
        .reporter = &reporter.reporter(),
    });
    defer tracker.flush();

    var b = platform.backend.Backend.init(.{
        .allocator = allocator,
        .io = io,
        .tick = &tick,
        .shutdown = &shutdown,
        .sink = tracker.sink(),
    }) catch |err| fatal(err);
    defer b.deinit();

    std.debug.print("dot engine: listening for activities...\n", .{});

    b.listen() catch |err| fatal(err);
}
