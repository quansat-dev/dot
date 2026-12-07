const std = @import("std");
const zli = @import("zli");

const bo = @import("engine").bo;
const cli = struct {
	pub const engine = @import("engine/root.zig");
	pub const config = @import("config/root.zig");
	pub const version = @import("version.zig");
};

pub fn build(init_options: zli.InitOptions) !*zli.Command {
    const root = try zli.Command.init(init_options, .{
        .name = "dot",
        .description = "(d)igital (o)bservability (t)oolkit",
        .version = bo.version,
        .help_footer = "More info at https://quansat.dev/dot",
    }, showHelp);

    try root.addFlag(.{
        .name = "config",
        .shortcut = "c",
        .description = "Run the program with this config",
        .type = .String,
        .default_value = .{ .String = "~/.config/dot/init.lua" },
        .persistent = true,
    });

    try root.addCommands(&.{
        try cli.engine.register(init_options),
        try cli.config.register(init_options),
        try cli.version.register(init_options),
    });

    return root;
}

fn showHelp(ctx: zli.CommandContext) !void {
    try ctx.command.printHelp();
}
