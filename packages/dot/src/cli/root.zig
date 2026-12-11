const std = @import("std");
const zli = @import("zli");

const bo = @import("engine").bo;
const subcommands = struct {
    pub const engine = @import("engine/root.zig");
    pub const config = @import("config/root.zig");
    pub const version = @import("version.zig");
    pub const paths = @import("paths.zig");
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
        .description = "Executes with this config directory",
        .type = .String,
        .default_value = .{ .String = "" },
        .persistent = true,
    });

    try root.addFlag(.{
        .name = "runtime",
        .description = "Executes with this runtime directory (e.g. lock or socket)",
        .type = .String,
        .default_value = .{ .String = "" },
        .persistent = true,
    });

    try root.addFlag(.{
        .name = "state",
        .description = "Executes with this state directory (e.g. log)",
        .type = .String,
        .default_value = .{ .String = "" },
        .persistent = true,
    });

    try root.addCommands(&.{
        try subcommands.engine.register(init_options),
        try subcommands.config.register(init_options),
        try subcommands.version.register(init_options),
        try subcommands.paths.register(init_options),
    });

    return root;
}

fn showHelp(ctx: zli.CommandContext) !void {
    try ctx.command.printHelp();
}
