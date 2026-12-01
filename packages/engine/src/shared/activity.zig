const std = @import("std");

const platform = @import("platform");
const shared = struct {
    pub const app = @import("app.zig");
    pub const time = @import("time.zig");
};

// NOTE: hard-coding limits for simplicity,
// may be we can allow configurable soft limits later, but how?
// Also, consider whether ArrayList is necessary
pub const max_app_buckets = 32;
pub const default_idle_timeout_ns: i96 = 5_000_000_000; // 5 seconds

pub const KeyBucket = struct {
    used: bool = false,
    app: ?shared.app.App = null,
    counts: [256]u32 = @splat(0),

    pub fn reset(self: *KeyBucket, app: ?*const shared.app.App) void {
        self.used = false;
        self.app = app.?.*;
        self.counts = @splat(0);
    }

    pub fn record(self: *KeyBucket, code: u32) void {
        self.counts[@intCast(code)] += 1;
    }
};

pub const Activity = struct {
    keys: struct {
        buckets: [max_app_buckets + 1]KeyBucket = undefined,
        len: usize = 0,
    } = .{},
    time: struct {
        from: ?shared.time.Timestamp = null,
        to: ?shared.time.Timestamp = null,
    },
};
