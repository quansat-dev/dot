const std = @import("std");
const lib = @import("keymap_table.zig");

test "fromXkbName returns Unidentified for out-of-range name" {
    try std.testing.expectEqual(lib.Code.Unidentified, lib.fromXkbName("NOPE"));
}

test "fromMediaKeysym returns Unidentified for out-of-range name" {
    try std.testing.expectEqual(lib.Code.Unidentified, lib.fromMediaKeysym(0x0061));
}

test "fromX11Keycode returns Unidentified for out-of-range name" {
    try std.testing.expectEqual(lib.Code.Unidentified, lib.fromX11Keycode(0x00));
}
