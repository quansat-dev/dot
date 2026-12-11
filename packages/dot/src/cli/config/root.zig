const std = @import("std");
const zli = @import("zli");

pub fn register(init_options: zli.InitOptions) !*zli.Command {
    const command = try zli.Command.init(init_options, .{
        .name = "config",
        .description = "Manages dot configuration",
    }, showHelp);

    return command;
}

fn showHelp(ctx: zli.CommandContext) !void {
    try ctx.command.printHelp();
}
