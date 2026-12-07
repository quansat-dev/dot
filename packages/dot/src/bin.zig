const std = @import("std");
const Io = std.Io;

const cli = @import("cli/root.zig");

pub fn main(init: std.process.Init) !void {
    var wbuf: [1024]u8 = undefined;
    var stdout_writer = Io.File.Writer.init(.stdout(), init.io, &wbuf);
    const stdout = &stdout_writer.interface;
    defer stdout.flush() catch {};

	var ebuf: [1024]u8 = undefined;
	var stderr_writer = Io.File.Writer.init(.stderr(), init.io, &ebuf);
    const stderr = &stderr_writer.interface;
    defer stderr.flush() catch {};

    var rbuf: [1024]u8 = undefined;
    var stdin_reader = Io.File.Reader.init(.stdin(), init.io, &rbuf);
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
