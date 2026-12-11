const std = @import("std");
const zli = @import("zli");

const subcommands = struct {
	pub const run = @import("run.zig");
	pub const stop = @import("stop.zig");
	pub const status = @import("status.zig");
};

pub fn register(init_options: zli.InitOptions) !*zli.Command {
    const command = try zli.Command.init(init_options, .{
        .name = "engine",
        .description = "Manages the dot engine",
    }, showHelp);

    try command.addCommands(&.{
        try subcommands.run.register(init_options),
        try subcommands.stop.register(init_options),
        try subcommands.status.register(init_options),
    });

    return command;
}

fn showHelp(ctx: zli.CommandContext) !void {
    try ctx.command.printHelp();
}
