const std = @import("std");

/// Timestamp captured per input event.
pub const Timestamp = struct {
    pub const invalid_str = " <Invalid ISOTimestamp> ";

    // FIXME: change to real to better map to Zig .real clock

    /// Unix epoch time for display and persistence
    wall: std.Io.Clock.Timestamp,
    /// Monotonic clock for idle detection and duration calculation
    awake: std.Io.Clock.Timestamp,

    pub fn at(ms: u64) Timestamp {
        return .{
            .wall = .{
                .raw = .fromNanoseconds(ms * 1_000_000),
                .clock = .real,
            },
            .awake = .{
                .raw = .fromNanoseconds(ms * 1_000_000),
                .clock = .awake,
            },
        };
    }

    pub fn now(io: std.Io) Timestamp {
        return .{
            .wall = .now(io, .real),
            .awake = .now(io, .awake),
        };
    }

    /// return wall time as a string slice in ISO 8601 format
    pub fn iso(self: *const Timestamp) [24]u8 {
        var buf: [24]u8 = undefined;
        const ts = self.wall;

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

        const printed = std.mem.print(
            &buf,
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
        ) catch invalid_str;

        var fixed: [24]u8 = @splat(0);
        @memcpy(fixed[0..fixed.len], printed);
        return fixed;
    }
};

test "Timestamp.now reads real and awake clocks" {
    var io_impl = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer io_impl.deinit();

    const io = io_impl.io();
    const first = Timestamp.now(io);
    const second = Timestamp.now(io);

    try std.testing.expect(first.awake.raw.toNanoseconds() <= second.awake.raw.toNanoseconds());
    try std.testing.expect(first.wall.raw.toMilliseconds() <= second.wall.raw.toMilliseconds());
    try std.testing.expect(first.wall.raw.toMilliseconds() > 1_000_000_000_000);
}

test ".iso can write correct string" {
    const t = Timestamp.at(0);
    const iso = t.iso();
    try std.testing.expectEqualStrings("1970-01-01T00:00:00.000Z", &iso);
}

// TODO: implement unit test cases for .iso method that fails at print step
