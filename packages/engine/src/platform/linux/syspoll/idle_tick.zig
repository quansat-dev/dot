//! Linux timerfd wrapper as an idle-check cadence

const std = @import("std");

pub const IdleTick = struct {
    fd: std.posix.fd_t,

    pub fn init(interval_ns: i96) !IdleTick {
        const spec = try makeItimerspec(interval_ns);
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
    pub fn drain(self: *const IdleTick) void {
        if (self.fd < 0) return;
        var counter: [8]u8 = undefined;
        _ = std.posix.read(self.fd, &counter) catch {};
    }

    pub fn deinit(self: *IdleTick) void {
        if (self.fd >= 0) _ = std.os.linux.close(self.fd);
        self.fd = -1;
    }
};

fn makeItimerspec(interval_ns: i96) !std.os.linux.itimerspec {
    if (interval_ns <= 0) return error.InvalidInterval;

    const seconds = @divFloor(interval_ns, std.time.ns_per_s);
    if (seconds > @as(i96, std.math.maxInt(isize))) return error.IntervalTooLarge;

    const value: std.os.linux.timespec = .{
        .sec = @intCast(seconds),
        .nsec = @intCast(@mod(interval_ns, std.time.ns_per_s)),
    };

    // fire after 500 ms, then every 500 ms
    return .{
        .it_value = value, // first expiry
        .it_interval = value, // repeating interval
    };
}

test "makeItimerspec converts nanoseconds for interval and initial expiry" {
    const default_check_interval_ns: i96 = 500_000_000; // 500 ms
    const spec = try makeItimerspec(default_check_interval_ns);

    try std.testing.expectEqual(@as(isize, 0), spec.it_value.sec);
    try std.testing.expectEqual(@as(isize, default_check_interval_ns), spec.it_value.nsec);
    try std.testing.expectEqual(spec.it_value.sec, spec.it_interval.sec);
    try std.testing.expectEqual(spec.it_value.nsec, spec.it_interval.nsec);
}

test "makeItimerspec handles whole seconds" {
    const spec = try makeItimerspec(1_500_000_000);

    try std.testing.expectEqual(@as(isize, 1), spec.it_value.sec);
    try std.testing.expectEqual(@as(isize, 500_000_000), spec.it_value.nsec);
}

test "makeItimerspec rejects non-positive intervals" {
    try std.testing.expectError(error.InvalidInterval, makeItimerspec(0));
    try std.testing.expectError(error.InvalidInterval, makeItimerspec(-1));
}

test "makeItimerspec rejects intervals greater than i96" {
    try std.testing.expectError(error.IntervalTooLarge, makeItimerspec(std.math.maxInt(i96)));
}

test "IdleTick creates, exposes, and closes a timerfd" {
    const default_check_interval_ns: i96 = 500_000_000; // 500 ms
    var tick = try IdleTick.init(default_check_interval_ns);
    defer tick.deinit();

    try std.testing.expect(tick.fd >= 0);
}
