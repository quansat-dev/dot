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

test {
    std.testing.refAllDecls(@import("activity.test.zig"));
}
