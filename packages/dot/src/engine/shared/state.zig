const std = @import("std");

const shared = struct {
    pub const time = @import("time.zig");
};

pub const State = struct {
    /// The current state of the activity tracker
    pub const Mode = enum {
        /// The engine hasn't record any activity for a timeout_ns
        idle,
        /// The engine has recorded some activity within timeout_ns
        active,
    };

    pub const Transition = enum {
        /// State stays the same
        none,
        /// State goes from recent to idle
        activate,
        /// State goes from idle to recent
        deactivate,
    };

    mode: Mode,
    first_input_time: ?shared.time.Timestamp,
    last_input_time: ?shared.time.Timestamp,

    pub fn init() State {
        return .{
            .mode = .idle,
            .first_input_time = null,
            .last_input_time = null,
        };
    }

    /// Record a time an activity takes place in monotonic nanoseconds
    pub fn record(self: *State, time: shared.time.Timestamp) Transition {
        if (self.first_input_time == null) self.first_input_time = time;
        self.last_input_time = time;

        if (self.mode == .idle) {
            self.mode = .active;
            return .activate;
        }

        return .none;
    }

    /// Check whether the active window has exceeded its idle timeout
    pub fn tick(self: *State, time: shared.time.Timestamp, timeout_ns: i96) Transition {
        if (self.mode == .idle) return .none;

        const last = self.last_input_time orelse return .none;
        if (time.awake.raw.toNanoseconds() - last.awake.raw.toNanoseconds() < timeout_ns) return .none;

        self.mode = .idle;
        return .deactivate;
    }

    pub fn reset(self: *State) void {
        self.mode = .idle;
        self.first_input_time = null;
        self.last_input_time = null;
    }
};

test "first activity opens the active window" {
    var state = State.init();
    const time = shared.time.Timestamp.at(1_000);

    try std.testing.expectEqual(State.Mode.idle, state.mode);
    try std.testing.expectEqual(State.Transition.activate, state.record(time));
    try std.testing.expectEqual(State.Mode.active, state.mode);
    try std.testing.expectEqual(time.awake, state.last_input_time.?.awake);
}

test "later activity keeps the window active and update last input timestamp" {
    const time = shared.time.Timestamp.at(1_000);
    var state: State = .{
        .mode = .active,
        .first_input_time = time,
        .last_input_time = time,
    };
    const later_time = shared.time.Timestamp.at(2_000);

    try std.testing.expectEqual(State.Transition.none, state.record(later_time));
    try std.testing.expectEqual(State.Mode.active, state.mode);
    try std.testing.expectEqual(later_time.awake, state.last_input_time.?.awake);
}

test "idle is not reached before timeout" {
    const timeout_ns: i96 = 5_000_000_000;
    const last_input_time = shared.time.Timestamp.at(10_000_000_000);
    var state: State = .{
        .mode = .active,
        .first_input_time = last_input_time,
        .last_input_time = last_input_time,
    };
    const now = shared.time.Timestamp.at(10_000_000_001);
    try std.testing.expectEqual(State.Transition.none, state.tick(now, timeout_ns));
    try std.testing.expectEqual(State.Mode.active, state.mode);
}

test "timeout boundary is inclusive" {
    const timeout_ns: i96 = 5_000_000_000;
    const last_input_time = shared.time.Timestamp.at(10_000_000_000);
    var state: State = .{
        .mode = .active,
        .first_input_time = last_input_time,
        .last_input_time = last_input_time,
    };
    const time = shared.time.Timestamp.at(15_000_000_000);
    try std.testing.expectEqual(State.Transition.deactivate, state.tick(time, timeout_ns));
    try std.testing.expectEqual(State.Mode.idle, state.mode);
}

test "tick is no-op while already idle" {
    const timeout_ns: i96 = 5_000_000_000;
    var state: State = .{
        .mode = .idle,
        .first_input_time = shared.time.Timestamp.at(1_000_000_000),
        .last_input_time = shared.time.Timestamp.at(1_000_000_000),
    };
    const time = shared.time.Timestamp.at(1_000_000_000);
    try std.testing.expectEqual(State.Transition.none, state.tick(time, timeout_ns));
    try std.testing.expectEqual(State.Mode.idle, state.mode);
}

test "reset is idempotent" {
    var state: State = .{
        .mode = .active,
        .first_input_time = shared.time.Timestamp.at(1_000_000_000),
        .last_input_time = shared.time.Timestamp.at(1_000_000_000),
    };
    state.reset();
    state.reset();
    try std.testing.expectEqual(State.Mode.idle, state.mode);
    try std.testing.expectEqual(null, state.first_input_time);
    try std.testing.expectEqual(null, state.last_input_time);
}
