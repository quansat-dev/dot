const std = @import("std");
const shared = @import("engine").lib.shared;

pub const State = struct {
    /// The current state of the activity tracker
    pub const Mode = enum {
        /// The engine hasn't record any activity for a timeout
        idle,
        /// The engine has recorded some activity within timeout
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
    first_input_time: ?shared.Timestamp,
    last_input_time: ?shared.Timestamp,

    pub fn init() State {
        return .{
            .mode = .idle,
            .first_input_time = null,
            .last_input_time = null,
        };
    }

    /// Record a time an activity takes place in monotonic nanoseconds
    pub fn record(self: *State, time: shared.Timestamp) Transition {
        if (self.first_input_time == null) self.first_input_time = time;
        self.last_input_time = time;

        if (self.mode == .idle) {
            self.mode = .active;
            return .activate;
        }

        return .none;
    }

    /// Check whether the active window has exceeded its idle timeout
    pub fn tick(self: *State, time: shared.Timestamp, timeout_seconds: u8) Transition {
        if (self.mode == .idle) return .none;

        const last = self.last_input_time orelse return .none;
        const ns: u38 = @as(u38, timeout_seconds) * 1_000_000_000;
        if (time.awake.raw.toNanoseconds() - last.awake.raw.toNanoseconds() < ns) return .none;

        self.mode = .idle;
        return .deactivate;
    }

    pub fn reset(self: *State) void {
        self.mode = .idle;
        self.first_input_time = null;
        self.last_input_time = null;
    }
};

test {
    std.testing.refAllDecls(@import("state.test.zig"));
}
