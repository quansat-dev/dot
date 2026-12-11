const std = @import("std");
const zli = @import("zli");

const lib = struct {
    pub const cli = @import("cli");
    pub const platform = @import("engine").lib.platform;
};

pub fn register(init_options: zli.InitOptions) !*zli.Command {
    const command = try zli.Command.init(init_options, .{
        .name = "paths",
        .description = "Resolves path to relevant",
    }, showHelp);

    try command.addPositionalArg(.{
        .name = "specs",
        .description = "One or more of { config, runtime, state }",
        .variadic = true,
        .required = false,
        .passthrough = false,
    });

    return command;
}

const Kind = enum { config, runtime, state };

fn showHelp(ctx: zli.CommandContext) !void {
    const args = ctx.positional_args[0..];

    if (args.len == 0) {
        try ctx.command.printHelp();
        return;
    }

    var paths = try lib.cli.initPaths(&ctx);
    defer paths.deinit();

    for (ctx.positional_args) |arg| {
        const kind = std.meta.stringToEnum(Kind, arg) orelse return error.InvalidPathSpec;
        const value = switch (kind) {
            .config => paths.config_dir,
            .runtime => paths.runtime_dir,
            .state => paths.state_dir,
        };

        try ctx.writer.print("{s}\n", .{value});
    }

    try ctx.writer.flush();
}
