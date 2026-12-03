//! Linux timerfd wrapper as an idle-check cadence

const std = @import("std");

pub const Timer = struct {
    pub const min_interval: u12 = 200;
    pub const max_interval: u12 = 1000;
    pub const default_interval: u12 = 1000;

    fd: std.posix.fd_t,

    pub fn init(interval_ms: u12) !Timer {
        if (interval_ms < min_interval) return error.TimerIntervalTooShort;
        if (max_interval < interval_ms) return error.TimerIntervalTooLong;
        const spec = try makeItimerspec(interval_ms);
        const rc = std.os.linux.timerfd_create(
            .MONOTONIC,
            .{ .CLOEXEC = true, .NONBLOCK = true },
        );
        if (std.posix.errno(rc) != .SUCCESS) return error.TimerfdCreateFailed;

        const timer_fd: std.posix.fd_t = @intCast(rc);
        errdefer _ = std.os.linux.close(timer_fd);

        const set_rc = std.os.linux.timerfd_settime(timer_fd, .{}, &spec, null);
        if (std.posix.errno(set_rc) != .SUCCESS) return error.TimerfdSetFailed;

        return .{ .fd = timer_fd };
    }

    /// Consumes the timerfd counter so poll can wake again.
    pub fn drain(self: *const Timer) void {
        if (self.fd < 0) return;
        var counter: [8]u8 = undefined;
        _ = std.posix.read(self.fd, &counter) catch {};
    }

    pub fn deinit(self: *Timer) void {
        if (self.fd >= 0) _ = std.os.linux.close(self.fd);
        self.fd = -1;
    }
};

fn makeItimerspec(interval_ms: u12) !std.os.linux.itimerspec {
	const ns: u32 = @as(u32, interval_ms) * 1_000_000;
    const seconds = @divFloor(ns, std.time.ns_per_s);

    const value: std.os.linux.timespec = .{
        .sec = @intCast(seconds),
        .nsec = @intCast(@mod(ns, std.time.ns_per_s)),
    };

    // fire after 500 ms, then every 500 ms
    return .{
        .it_value = value, // first expiry
        .it_interval = value, // repeating interval
    };
}

test "makeItimerspec converts nanoseconds for interval and initial expiry" {
    const spec = try makeItimerspec(Timer.default_interval);

    try std.testing.expectEqual(@as(isize, 1), spec.it_value.sec);
    try std.testing.expectEqual(@as(isize, 0), spec.it_value.nsec);
    try std.testing.expectEqual(spec.it_value.sec, spec.it_interval.sec);
    try std.testing.expectEqual(spec.it_value.nsec, spec.it_interval.nsec);
}

test "makeItimerspec handles whole seconds" {
    const spec = try makeItimerspec(1500);

    try std.testing.expectEqual(@as(isize, 1), spec.it_value.sec);
    try std.testing.expectEqual(@as(isize, 500_000_000), spec.it_value.nsec);
}

test "Timer creates, exposes, and closes a timerfd" {
    var tick = try Timer.init(Timer.default_interval);
    defer tick.deinit();

    try std.testing.expect(tick.fd >= 0);
}
