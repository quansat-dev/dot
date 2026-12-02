const std = @import("std");
const zli = @import("zli");

const lib = struct {
    pub const engine = @import("engine");
};

pub fn register(init_options: zli.InitOptions) !*zli.Command {
    const command = try zli.Command.init(init_options, .{
        .name = "run",
        .description = "Run the dot engine",
    }, run);

    try command.addFlag(.{
        .name = "replace",
        .shortcut = "r",
        .description = "If a dot engine is already running, replace with this new one",
        .type = .Bool,
        .default_value = .{ .Bool = false },
    });

    return command;
}

fn run(ctx: zli.CommandContext) !void {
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

    var logger = lib.engine.logger.DebugLogger.init();

    var engine = try lib.engine.Engine.init(.{
        .allocator = allocator,
        .io = ctx.io,
        .logger = logger.logger(),
    });
    defer engine.deinit();

    try engine.run();
}
