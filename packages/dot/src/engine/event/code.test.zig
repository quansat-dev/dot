const std = @import("std");
const lib = @import("code.zig");

test "fromName returns null for unknown key name" {
    try std.testing.expectEqual(null, lib.KeyboardCode.fromName("NotAKey"));
}

test "unidentified is the zero value" {
    try std.testing.expectEqual(@as(u16, 0), @backingInt(lib.KeyboardCode.Unidentified));
}
