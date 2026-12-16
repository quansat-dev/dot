const std = @import("std");
const lib = @import("activity.zig");
const shared = @import("engine").lib.shared;

test "AppBucket records counts per code" {
    var bucket = lib.Activity.AppBucket{};

    bucket.record(.KeyA);
    bucket.record(.KeyA);
    bucket.record(.Unidentified);

    try std.testing.expectEqual(@as(u32, 2), bucket.counts.get(.KeyA));
    try std.testing.expectEqual(@as(u32, 1), bucket.counts.get(.Unidentified));
    try std.testing.expectEqual(@as(u32, 0), bucket.counts.get(.KeyB));
}

test "AppBucket reset clears counts" {
    var bucket = lib.Activity.AppBucket{ .used = true };
    bucket.record(.Numpad1);

    bucket.reset();

    try std.testing.expect(!bucket.used);
    try std.testing.expectEqual(@as(u32, 0), bucket.counts.get(.Numpad1));
}

test "KeyCounts covers every code" {
    try std.testing.expectEqual(std.enums.values(shared.Event.KeyboardCode).len, lib.Activity.KeyCounts.len);
}
