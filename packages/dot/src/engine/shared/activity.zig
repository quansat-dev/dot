const std = @import("std");
const shared = @import("engine").lib.shared;

pub const Activity = struct {
    pub const max_app_buckets = 32;

    pub const KeyCounts = std.enums.EnumArray(shared.Event.KeyboardCode, u32);
    pub const AppBucket = struct {
        used: bool = false,
        app: ?shared.App = null,
        counts: KeyCounts = KeyCounts.initFill(0),

        pub fn reset(self: *AppBucket) void {
            self.used = false;
            self.app = null;
            self.counts = KeyCounts.initFill(0);
        }

        pub fn record(self: *AppBucket, code: shared.Event.KeyboardCode) void {
            self.counts.getPtr(code).* +|= 1;
        }
    };

    /// aggregation over events per activity
    pub const Aggregation = struct {
        /// unique number of keys pressed during this window
        keys: std.EnumSet(shared.Event.KeyboardCode) = .empty,
        /// total number of keypress during this window
        pressed: u16 = 0,

        pub fn record(self: *Aggregation, code: shared.Event.KeyboardCode) void {
            self.keys.insert(code);
            self.pressed += 1;
        }

        pub fn reset(self: *Aggregation) void {
            self.keys = .empty;
            self.pressed = 0;
        }
    };

    keys: struct {
        buckets: [max_app_buckets + 1]AppBucket = undefined,
        len: usize = 0,
    } = .{},
    time: struct {
        from: ?shared.Timestamp = null,
        to: ?shared.Timestamp = null,
    },

    pub fn duration(self: *const Activity) u96 {
        const from = self.time.from orelse return 0;
        const to = self.time.to orelse return 0;
        return @intCast(to.real.raw.toSeconds() - from.real.raw.toSeconds());
    }
};

test "AppBucket records counts per code" {
    var bucket = Activity.AppBucket{};

    bucket.record(.KeyA);
    bucket.record(.KeyA);
    bucket.record(.Unidentified);

    try std.testing.expectEqual(@as(u32, 2), bucket.counts.get(.KeyA));
    try std.testing.expectEqual(@as(u32, 1), bucket.counts.get(.Unidentified));
    try std.testing.expectEqual(@as(u32, 0), bucket.counts.get(.KeyB));
}

test "AppBucket reset clears counts" {
    var bucket = Activity.AppBucket{ .used = true };
    bucket.record(.Numpad1);

    bucket.reset();

    try std.testing.expect(!bucket.used);
    try std.testing.expectEqual(@as(u32, 0), bucket.counts.get(.Numpad1));
}

test "KeyCounts covers every code" {
    try std.testing.expectEqual(std.enums.values(shared.Event.KeyboardCode).len, Activity.KeyCounts.len);
}
