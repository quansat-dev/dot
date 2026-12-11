const std = @import("std");
const zli = @import("zli");

const lib = struct {
    pub const platform = @import("engine").lib.platform;
};

const cli = @import("cli/root.zig");

pub fn initPaths(ctx: *const zli.CommandContext) !lib.platform.Paths {
    const environ = ctx.environ_map orelse return error.MissingEnviron;

    var config_dir: ?[]const u8 = ctx.flag("config", []const u8);
    if (config_dir.?.len == 0) {
        config_dir = null;
    }
    var runtime_dir: ?[]const u8 = ctx.flag("runtime", []const u8);
    if (runtime_dir.?.len == 0) {
        runtime_dir = null;
    }
    var state_dir: ?[]const u8 = ctx.flag("state", []const u8);
    if (state_dir.?.len == 0) {
        state_dir = null;
    }
    return lib.platform.Paths.resolve(
        ctx.allocator,
        environ,
        .{
            .config_dir = config_dir,
            .state_dir = state_dir,
            .runtime_dir = runtime_dir,
        },
    );
}

pub fn main(init: std.process.Init) !void {
    var wbuf: [1024]u8 = undefined;
    var stdout_writer = std.Io.File.Writer.init(.stdout(), init.io, &wbuf);
    const stdout = &stdout_writer.interface;
    defer stdout.flush() catch {};

    var ebuf: [1024]u8 = undefined;
    var stderr_writer = std.Io.File.Writer.init(.stderr(), init.io, &ebuf);
    const stderr = &stderr_writer.interface;
    defer stderr.flush() catch {};

    var rbuf: [1024]u8 = undefined;
    var stdin_reader = std.Io.File.Reader.init(.stdin(), init.io, &rbuf);
    const stdin = &stdin_reader.interface;

    const root = try cli.build(.{
        .allocator = init.gpa,
        .environ_map = init.environ_map,
        .io = init.io,
        .writer = stdout,
        .error_writer = stderr,
        .reader = stdin,
    });

    var argsIter = init.minimal.args.iterate();

    root.runAndExit(&argsIter, .{});
}

test {
    std.testing.refAllDecls(@import("cli/root.zig"));
}
