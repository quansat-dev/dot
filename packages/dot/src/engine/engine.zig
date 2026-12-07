const std = @import("std");
const platform = @import("engine").lib.platform;
const shared = @import("engine").lib.shared;

pub const Engine = struct {
    pub const defeault_timeout: u8 = 3;
    pub const max_timeout: u8 = 20;

    pub const default_tick: u12 = 1000;
    pub const min_tick: u12 = 200;
    pub const max_tick: u12 = 1000;

    pub const InitOptions = struct {
        allocator: std.mem.Allocator,
        io: std.Io,
        /// how often to check for timeout, in milliseconds
        tick: u12 = default_tick,
        /// how long since the last input to go idle, in seconds
        timeout: u8 = defeault_timeout,
        /// logger
        logger: *const shared.Logger,
    };

    // ==================
    // logic components
    // ==================
    options: InitOptions,
    input: platform.Input,

    // ==================
    // tracking state
    // ==================
    state: shared.State,
    aggregation: shared.Activity.Aggregation = .{},
    buckets: [shared.Activity.max_app_buckets + 1]shared.Activity.AppBucket,

    pub fn init(options: InitOptions) !Engine {
        if (max_timeout < options.timeout) return error.EngineTimeoutTooLong;
        if (options.tick < min_tick) return error.EngineTickTooShort;
        if (max_tick < options.tick) return error.EngineTickTooLong;

        return .{
            // init components
            .options = options,
            .input = try platform.Input.init(.{
                .allocator = options.allocator,
                .io = options.io,
				.logger = options.logger,
            }),

            // init data
            .state = shared.State.init(),
            .buckets = @splat(.{}),
        };
    }

    pub fn deinit(self: *Engine) void {
        self.flush();
        self.input.deinit();
    }

    pub fn run(self: *Engine) !void {
        var queue = try shared.Event.Queue.init(.{
            .allocator = self.options.allocator,
            .io = self.options.io,
        });
        defer queue.deinit();

        const termination = try platform.Termination.init(.{
            .allocator = self.options.allocator,
            .notifier = .{
                .context = @ptrCast(&queue),
                .handle = awakenQueue,
            },
        });
        defer termination.deinit();

        const tick_interval: std.Io.Clock.Duration = .{
            .raw = .fromMilliseconds(self.options.tick),
            .clock = .awake,
        };
        var next_tick = std.Io.Clock.Timestamp.now(self.options.io, .awake).addDuration(tick_interval);

        try self.input.start(.{
            .listener = .{
                .context = @ptrCast(&queue),
                .handle = enqueueEvent,
            },
        });
        errdefer self.input.stop();

        while (!termination.triggered()) {
            while (queue.pop()) |event| self.handleEvent(event);
            if (termination.triggered()) break;

            const now = shared.Timestamp.now(self.options.io);
            if (now.awake.compare(.gte, next_tick)) {
                self.handleTick(now);
                next_tick = std.Io.Clock.Timestamp.now(self.options.io, .awake)
                    .addDuration(tick_interval);
                continue;
            }

            const remaining = next_tick.durationFromNow(self.options.io);
            try queue.wait(.{ .duration = remaining });
        }

        self.input.stop();
        while (queue.pop()) |event| self.handleEvent(event);
        self.flush();
    }

    fn flush(self: *Engine) void {
        if (self.state.first_input_time == null) return;
        var activity = shared.Activity{
            .time = .{
                .from = self.state.first_input_time,
                .to = self.state.last_input_time,
            },
        };

        for (self.buckets[0 .. shared.Activity.max_app_buckets + 1]) |*bucket| {
            if (!bucket.used) continue;
            activity.keys.buckets[@intCast(activity.keys.len)] = bucket.*;
            activity.keys.len += 1;
            bucket.reset();
        }

        self.options.logger.activity(&activity, &self.aggregation) catch {};
        self.state.reset();
        self.aggregation.reset();
    }

    fn upsertBucket(self: *Engine, app: ?*const shared.App) *shared.Activity.AppBucket {
        var next_index: ?usize = null;

        if (app) |a| {
            const target_app_id = a.id.slice();
            for (self.buckets[0..shared.Activity.max_app_buckets], 0..) |*bucket, index| {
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

        const other_bucket = &self.buckets[shared.Activity.max_app_buckets];
        other_bucket.used = true;
        return other_bucket;
    }

    fn handleEvent(self: *Engine, event: shared.Event) void {
        const meta = event.meta();
        _ = self.state.record(meta.time);
        const keyboard_event: ?shared.Event.KeyboardEvent = event.as(.key);
        if (keyboard_event) |k| {
            const bucket = self.upsertBucket(if (meta.app) |app| &app else null);
            bucket.record(k.detail.code);
            self.aggregation.record(k.detail.code);
        }
        self.options.logger.event(&event) catch {};
    }

    fn handleTick(self: *Engine, now: shared.Timestamp) void {
        switch (self.state.tick(now, self.options.timeout)) {
            .deactivate => self.flush(),
            else => {},
        }
        self.options.logger.tick(&now) catch {};
    }
};

fn enqueueEvent(ctx: ?*anyopaque, event: shared.Event) void {
    const queue: *shared.Event.Queue = @ptrCast(@alignCast(ctx.?));
    queue.push(event);
}

fn awakenQueue(ctx: ?*anyopaque) void {
    const queue: *shared.Event.Queue = @ptrCast(@alignCast(ctx.?));
    queue.awaken();
}
