//! Report activity to stdout / stderr

const std = @import("std");
const shared = struct {
    pub const app = @import("app.zig");
    pub const activity = @import("activity.zig");
    pub const event = @import("event.zig");
    pub const key = @import("key.zig");
};

pub const Reporter = struct {
    context: ?*anyopaque = null,
    on_event: *const fn (ctx: ?*anyopaque, event: shared.event.Event) void,
    on_activity: *const fn (ctx: ?*anyopaque, event: shared.activity.Activity) void,
};

pub const DebugReporter = struct {
    last_app_id: shared.app.AppString = shared.app.AppString.init(),
    has_last_app: bool = false,

    pub fn init() DebugReporter {
        return .{};
    }

    // TODO: move to some other interface, i don't quite like writing &reporter.reporter()
    pub fn reporter(self: *DebugReporter) Reporter {
        return .{
            .context = @ptrCast(self),
            .on_activity = onActivity,
            .on_event = onEvent,
        };
    }

    fn onEvent(ctx: ?*anyopaque, event: shared.event.Event) void {
        const self: *DebugReporter = @ptrCast(@alignCast(ctx.?));
        const app = event.meta().app orelse shared.app.App.init();
        const app_id = app.id.slice();
        const app_name = app.name.slice();
        switch (event) {
            .key => |e| {
                std.debug.print(
                    "key code={s} app={s} id={s}\n",
                    .{
                        e.detail.code.name(),
                        app_name,
                        app_id,
                    },
                );
            },
            inline else => |e| {
                if (!self.appChanged(app_id)) return;
                self.rememberApp(app_id);
                std.debug.print(
                    "mouse x={d} y={d} app={s} id={s}\n",
                    .{ e.detail.x, e.detail.y, app_name, app_id },
                );
            },
        }
    }

    pub fn appChanged(self: *const DebugReporter, app_id: []const u8) bool {
        if (!self.has_last_app) return true;
        return !std.mem.eql(u8, self.last_app_id.slice(), app_id);
    }

    pub fn rememberApp(self: *DebugReporter, app_id: []const u8) void {
        self.last_app_id.set(app_id);
        self.has_last_app = true;
    }

    fn onActivity(_: ?*anyopaque, activity: shared.activity.Activity) void {
        var from_buf: [32]u8 = undefined;
        const from = formatISOTimestamp(&from_buf, activity.time.from.?.wall) catch "Invalid Timestamp";
        var to_buf: [32]u8 = undefined;
        const to = formatISOTimestamp(&to_buf, activity.time.to.?.wall) catch "Invalid Timestamp";

        std.debug.print("aggregated activity across {d} apps ({s} - {s})\n", .{
            activity.keys.len,
            from,
            to,
        });
        for (activity.keys.buckets[0..activity.keys.len]) |*bucket| {
            const name = if (bucket.app) |app| app.name.slice() else shared.app.unknown_app_string;
            std.debug.print("  - App \"{s}\":\n", .{name});
            for (std.enums.values(shared.key.Code)) |code| {
                const count = bucket.counts.getPtrConst(code).*;
                if (count == 0) continue;
                std.debug.print("    - Code \"{s}\" pressed {d} times\n", .{ code.name(), count });
            }
        }
    }
};

pub fn formatISOTimestamp(buf: []u8, timestamp: ?std.Io.Clock.Timestamp) ![]const u8 {
    const ts = timestamp orelse return error.MissingTimestamp;

    if (ts.clock != .real) return error.UnsupportedClock;

    const total_ns = ts.raw.toNanoseconds();
    const total_secs = @divFloor(total_ns, std.time.ns_per_s);
    const rem_ns: u64 = @intCast(@mod(total_ns, std.time.ns_per_s));
    const ms: u64 = rem_ns / std.time.ns_per_ms;

    const epoch_secs = std.time.epoch.EpochSeconds{
        .secs = @intCast(@max(0, total_secs)),
    };
    const year_day = epoch_secs.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const day_secs = epoch_secs.getDaySeconds();

    return std.fmt.bufPrint(
        buf,
        "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}Z",
        .{
            year_day.year,
            month_day.month.numeric(),
            month_day.day_index + 1,
            day_secs.getHoursIntoDay(),
            day_secs.getMinutesIntoHour(),
            day_secs.getSecondsIntoMinute(),
            ms,
        },
    );
}
