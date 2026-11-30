const std = @import("std");

/// The current state of the activity tracker
pub const Mode = enum {
    /// The tracker hasn't record any activity for a timeout_ns
    idle,
    /// The tracker has recorded some activity within timeout_ns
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

pub const State = struct {
    mode: Mode,
    last_input_ns: ?i96,

    pub fn init() State {
        return .{
            .mode = .idle,
            .last_input_ns = null,
        };
    }

    /// Record a time an activity takes place in monotonic nanoseconds
    pub fn record(self: *State, ns: i96) Transition {
        self.last_input_ns = ns;

        if (self.mode == .idle) {
            self.mode = .active;
            return .activate;
        }

        return .none;
    }

    /// Check whether the active window has exceeded its idle timeout
    pub fn tick(self: *State, ns: i96, timeout_ns: i96) Transition {
        if (self.mode != .active) return .none;

        const last = self.last_input_ns orelse return .none;
        if (ns - last < timeout_ns) return .none;

        self.mode = .idle;
        return .deactivate;
    }

    pub fn forceIdle(self: *State) void {
        self.mode = .idle;
        self.last_input_ns = null;
    }
};

test "first activity opens the active window" {
    var state = State.init();
    const ns = 1_000;

    try std.testing.expectEqual(Mode.idle, state.mode);
    try std.testing.expectEqual(Transition.activate, state.record(ns));
    try std.testing.expectEqual(Mode.active, state.mode);
    try std.testing.expectEqual(@as(i96, ns), state.last_input_ns);
}

test "later activity keeps the window active and update last input timestamp" {
    const ns = 1_000;
    var state: State = .{
        .mode = .active,
        .last_input_ns = ns,
    };

    try std.testing.expectEqual(Transition.none, state.record(ns * 2));
    try std.testing.expectEqual(Mode.active, state.mode);
    try std.testing.expectEqual(@as(i96, ns * 2), state.last_input_ns.?);
}

test "idle is not reached before timeout" {
    const timeout_ns: i96 = 3_000_000_000;
    const last_input_ns: i96 = 10_000_000_000;
    var state: State = .{
        .mode = .active,
        .last_input_ns = last_input_ns,
    };
    try std.testing.expectEqual(Transition.none, state.tick(last_input_ns + timeout_ns - 1, timeout_ns));
    try std.testing.expectEqual(Mode.active, state.mode);
}

test "timeout boundary is inclusive" {
    const timeout_ns: i96 = 3_000_000_000;
    const last_input_ns: i96 = 10_000_000_000;
    var state: State = .{
        .mode = .active,
        .last_input_ns = last_input_ns,
    };
    try std.testing.expectEqual(Transition.deactivate, state.tick(last_input_ns + timeout_ns, timeout_ns));
    try std.testing.expectEqual(Mode.idle, state.mode);
}

test "tick is no-op while already idle" {
    const timeout_ns: i96 = 3_000_000_000;
    const last_input_ns: i96 = 10_000_000_000;
    var state: State = .{
        .mode = .active,
        .last_input_ns = last_input_ns,
    };
    try std.testing.expectEqual(Transition.none, state.tick(last_input_ns + 1, timeout_ns));
    try std.testing.expectEqual(Mode.active, state.mode);
}

test "forceIdle is idempotent" {
    var state: State = .{
        .mode = .active,
        .last_input_ns = 10_000_000_000,
    };
    state.forceIdle();
    state.forceIdle();
    try std.testing.expectEqual(Mode.idle, state.mode);
}
