const std = @import("std");

const shared = struct {
    pub const app = @import("app.zig");
    pub const key = @import("key.zig");
    pub const time = @import("time.zig");
};

// NOTE: hard-coding limits for simplicity,
// may be we can allow configurable soft limits later, but how?
// Also, consider whether ArrayList is necessary
pub const max_app_buckets = 32;
pub const default_idle_timeout_ns: u32 = 3_000_000_000; // 5 seconds
pub const max_idle_timeout_ns: u32 = 20_000_00_000; // 20 seconds

pub const KeyCounts = std.enums.EnumArray(shared.key.Code, u32);

pub const KeyBucket = struct {
    used: bool = false,
    app: ?shared.app.App = null,
    counts: KeyCounts = KeyCounts.initFill(0),

    pub fn reset(self: *KeyBucket) void {
        self.used = false;
        self.app = null;
        self.counts = KeyCounts.initFill(0);
    }

    pub fn record(self: *KeyBucket, code: shared.key.Code) void {
        self.counts.getPtr(code).* +|= 1;
    }
};

pub const Activity = struct {
    /// aggregation over events per activity
    pub const Aggregation = struct {
        /// unique number of keys pressed during this window
        keys: std.EnumSet(shared.key.Code) = .empty,
        /// total number of keypress during this window
        pressed: u16 = 0,

        pub fn record(self: *Aggregation, code: shared.key.Code) void {
            self.keys.insert(code);
            self.pressed += 1;
        }

        pub fn reset(self: *Aggregation) void {
            self.keys = .empty;
            self.pressed = 0;
        }
    };

    keys: struct {
        buckets: [max_app_buckets + 1]KeyBucket = undefined,
        len: usize = 0,
    } = .{},
    time: struct {
        from: ?shared.time.Timestamp = null,
        to: ?shared.time.Timestamp = null,
    },

    pub fn duration(self: *const Activity) u96 {
        const from = self.time.from orelse return 0;
        const to = self.time.to orelse return 0;
        return @intCast(to.wall.raw.toSeconds() - from.wall.raw.toSeconds());
    }
};

test "KeyBucket records counts per code" {
    var bucket = KeyBucket{};

    bucket.record(.KeyA);
    bucket.record(.KeyA);
    bucket.record(.Unidentified);

    try std.testing.expectEqual(@as(u32, 2), bucket.counts.get(.KeyA));
    try std.testing.expectEqual(@as(u32, 1), bucket.counts.get(.Unidentified));
    try std.testing.expectEqual(@as(u32, 0), bucket.counts.get(.KeyB));
}

test "KeyBucket reset clears counts" {
    var bucket = KeyBucket{ .used = true };
    bucket.record(.Numpad1);

    bucket.reset();

    try std.testing.expect(!bucket.used);
    try std.testing.expectEqual(@as(u32, 0), bucket.counts.get(.Numpad1));
}

test "KeyCounts covers every code" {
    try std.testing.expectEqual(std.enums.values(shared.key.Code).len, KeyCounts.len);
}
