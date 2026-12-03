const std = @import("std");
const platform = @import("platform");
const shared = @import("shared");

pub const Engine = struct {
    pub const default_idle_timeout_ns: u32 = 3_000_000_000; // 5 seconds
    pub const max_idle_timeout_ns: u32 = 20_000_00_000; // 20 seconds

    pub const InitOptions = struct {
        allocator: std.mem.Allocator,
        io: std.Io,
        /// how often to check for timeout, in nanoseconds
        tick_ns: i96 = platform.syspoll.Timer.default_interval_ns,
        /// how long since the last input to go idle, in nanoseconds
        timeout_ns: i96 = default_idle_timeout_ns,
        /// logger
        logger: *const shared.logger.Logger,
    };

    // ==================
    // logic components
    // ==================
    options: InitOptions,
    backend: platform.backend.Backend,

    // ==================
    // tracking state
    // ==================
    state: shared.state.State,
    aggregation: shared.activity.Activity.Aggregation = .{},
    buckets: [shared.activity.Activity.max_app_buckets + 1]shared.activity.Activity.AppBucket,

    pub fn init(options: InitOptions) !Engine {
        if (options.timeout_ns > max_idle_timeout_ns) return error.EngineTimeoutTooLong;
        return .{
            // init components
            .options = options,
            .backend = try platform.backend.Backend.init(.{
                .allocator = options.allocator,
                .io = options.io,
            }),

            // init data
            .state = shared.state.State.init(),
            .buckets = @splat(.{}),
        };
    }

    pub fn deinit(self: *Engine) void {
        self.flush();
        self.backend.deinit();
    }

    pub fn run(self: *Engine) !void {
        var tick = try platform.syspoll.Timer.init(self.options.tick_ns);
        defer tick.deinit();

        var shutdown = try platform.syspoll.Shutdown.init();
        defer shutdown.deinit();

        try self.backend.listen(.{
            .tick = &tick,
            .shutdown = &shutdown,
            .sink = .{
                .context = @ptrCast(self),
                .on_event = onEvent,
                .on_tick = onTick,
            },
        });
    }

    fn flush(self: *Engine) void {
        if (self.state.first_input_time == null) return;
        var activity = shared.activity.Activity{
            .time = .{
                .from = self.state.first_input_time,
                .to = self.state.last_input_time,
            },
        };

        for (self.buckets[0 .. shared.activity.Activity.max_app_buckets + 1]) |*bucket| {
            if (!bucket.used) continue;
            activity.keys.buckets[@intCast(activity.keys.len)] = bucket.*;
            activity.keys.len += 1;
            bucket.reset();
        }

        self.options.logger.activity(&activity, &self.aggregation) catch {};
        self.state.reset();
        self.aggregation.reset();
    }

    fn upsertBucket(self: *Engine, app: ?*const shared.app.App) *shared.activity.Activity.AppBucket {
        var next_index: ?usize = null;

        if (app) |a| {
            const target_app_id = a.id.slice();
            for (self.buckets[0..shared.activity.Activity.max_app_buckets], 0..) |*bucket, index| {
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

        const other_bucket = &self.buckets[shared.activity.Activity.max_app_buckets];
        other_bucket.used = true;
        return other_bucket;
    }
};

fn onEvent(ctx: ?*anyopaque, event: shared.event.Event) void {
    const engine: *Engine = @ptrCast(@alignCast(ctx.?));
    const meta = event.meta();

    _ = engine.state.record(meta.time);
    const keyboard_event: ?shared.event.Event.KeyboardEvent = event.as(.key);
    if (keyboard_event) |k| {
        const bucket = engine.upsertBucket(if (meta.app) |app| &app else null);
        bucket.record(k.detail.code);
        engine.aggregation.record(k.detail.code);
    }
    engine.options.logger.event(&event) catch {};
}

fn onTick(ctx: ?*anyopaque) void {
    const engine: *Engine = @ptrCast(@alignCast(ctx.?));
    const now = shared.time.Timestamp.now(engine.options.io);
    switch (engine.state.tick(now, engine.options.timeout_ns)) {
        .deactivate => engine.flush(),
        else => {},
    }
    engine.options.logger.tick(&now) catch {};
}
