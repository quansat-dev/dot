//! Receives events from backend, update state, aggregate on timeout

const std = @import("std");

const platform = @import("platform");
const shared = struct {
    pub const app = @import("app.zig");
    pub const event = @import("event.zig");
    pub const time = @import("time.zig");
    pub const state = @import("state.zig");
    pub const activity = @import("activity.zig");
    pub const reporter = @import("reporter.zig");
};

pub const TrackerInitOptions = struct {
    io: std.Io,
    idle_timeout_ns: i96 = shared.activity.default_idle_timeout_ns,
    buckets: [shared.activity.max_app_buckets + 1]shared.activity.KeyBucket = @splat(.{}),
    state: shared.state.State = shared.state.State.init(),
    reporter: *const shared.reporter.Reporter,
};

pub const Tracker = struct {
    io: std.Io,
    buckets: [shared.activity.max_app_buckets + 1]shared.activity.KeyBucket,
    idle_timeout_ns: i96,
    state: shared.state.State,
    reporter: *const shared.reporter.Reporter,

    pub fn init(options: TrackerInitOptions) Tracker {
        return .{
            .io = options.io,
            .buckets = options.buckets,
            .idle_timeout_ns = options.idle_timeout_ns,
            .state = options.state,
            .reporter = options.reporter,
        };
    }

    pub fn sink(self: *Tracker) platform.backend.Sink {
        return .{
            .context = @ptrCast(self),
            .on_event = onEvent,
            .on_tick = onTick,
        };
    }

    pub fn upsertBucket(self: *Tracker, app: ?*const shared.app.App) *shared.activity.KeyBucket {
        var next_index: ?usize = null;

        if (app) |a| {
            const target_app_id = a.id.slice();
            for (self.buckets[0..shared.activity.max_app_buckets], 0..) |*bucket, index| {
                if (!bucket.used) {
                    next_index = index;
                    break;
                }
                const bucket_app_id = bucket.app.?.id.slice();
                if (std.mem.eql(u8, bucket_app_id, target_app_id)) {
                    return bucket;
                }
            }

            if (next_index) |index| {
                const bucket = &self.buckets[index];
                bucket.used = true;
                bucket.app = a.*;
                return bucket;
            }
        }

        const other_bucket = &self.buckets[shared.activity.max_app_buckets];
        other_bucket.used = true;
        return other_bucket;
    }

    pub fn flush(self: *Tracker) void {
        var activity = shared.activity.Activity{
            .time = .{
                .from = self.state.first_input_time,
                .to = self.state.last_input_time,
            },
        };

        for (self.buckets[0 .. shared.activity.max_app_buckets + 1]) |*bucket| {
            if (!bucket.used) continue;
            activity.keys.buckets[@intCast(activity.keys.len)] = bucket.*;
            activity.keys.len += 1;
            bucket.reset();
        }

        self.state.reset();
        self.reporter.on_activity(self.reporter.context, activity);
    }
};

fn onEvent(ctx: ?*anyopaque, event: shared.event.Event) void {
    const self: *Tracker = @ptrCast(@alignCast(ctx.?));
    const meta = event.meta();

    _ = self.state.record(meta.time);
    const keyboard_event: ?shared.event.KeyboardEvent = event.as(.key);
    if (keyboard_event) |k| {
        const code = k.detail.code;
        if (code >= 256) {
            // TODO: log?
            return;
        }
        const bucket = self.upsertBucket(if (meta.app) |app| &app else null);
        bucket.record(code);
    }
    self.reporter.on_event(self.reporter.context, event);
}

fn onTick(ctx: ?*anyopaque) void {
    const self: *Tracker = @ptrCast(@alignCast(ctx.?));
    const now = shared.time.Timestamp.now(self.io);
    switch (self.state.tick(now, self.idle_timeout_ns)) {
        .deactivate => self.flush(),
        else => {},
    }
}
