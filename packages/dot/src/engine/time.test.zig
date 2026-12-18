const std = @import("std");
const lib = @import("time.zig");

test "Timestamp.now reads real and awake clocks" {
    const io = std.testing.io;
    const first = lib.Timestamp.now(io);
    const second = lib.Timestamp.now(io);

    try std.testing.expect(first.awake.raw.toNanoseconds() <= second.awake.raw.toNanoseconds());
    try std.testing.expect(first.real.raw.toMilliseconds() <= second.real.raw.toMilliseconds());
    try std.testing.expect(first.real.raw.toMilliseconds() > 1_000_000_000_000);
}

test ".iso can write correct string" {
    const t = lib.Timestamp.at(0);
    const iso = t.iso();
    try std.testing.expectEqualStrings("1970-01-01T00:00:00.000Z", &iso);
}

// TODO: implement unit test cases for .iso method that fails at print step
