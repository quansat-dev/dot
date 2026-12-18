const std = @import("std");
const lib = @import("state.zig");
const engine = @import("engine").lib;

test "first activity opens the active window" {
    var state = lib.State.init();
    const time = engine.Timestamp.at(1_000);

    try std.testing.expectEqual(lib.State.Mode.idle, state.mode);
    try std.testing.expectEqual(lib.State.Transition.activate, state.record(time));
    try std.testing.expectEqual(lib.State.Mode.active, state.mode);
    try std.testing.expectEqual(time.awake, state.last_input_time.?.awake);
}

test "later activity keeps the window active and update last input timestamp" {
    const time = engine.Timestamp.at(1_000);
    var state: lib.State = .{
        .mode = .active,
        .first_input_time = time,
        .last_input_time = time,
    };
    const later_time = engine.Timestamp.at(2_000);

    try std.testing.expectEqual(lib.State.Transition.none, state.record(later_time));
    try std.testing.expectEqual(lib.State.Mode.active, state.mode);
    try std.testing.expectEqual(later_time.awake, state.last_input_time.?.awake);
}

test "idle is not reached before timeout" {
    const timeout: u8 = 5;
    const last_input_time = engine.Timestamp.at(10_000);
    var state: lib.State = .{
        .mode = .active,
        .first_input_time = last_input_time,
        .last_input_time = last_input_time,
    };
    const now = engine.Timestamp.at(10_001);
    try std.testing.expectEqual(lib.State.Transition.none, state.tick(now, timeout));
    try std.testing.expectEqual(lib.State.Mode.active, state.mode);
}

test "timeout boundary is inclusive" {
    const timeout: u8 = 5;
    const last_input_time = engine.Timestamp.at(10_000);
    var state: lib.State = .{
        .mode = .active,
        .first_input_time = last_input_time,
        .last_input_time = last_input_time,
    };
    const time = engine.Timestamp.at(15_000);
    try std.testing.expectEqual(lib.State.Transition.deactivate, state.tick(time, timeout));
    try std.testing.expectEqual(lib.State.Mode.idle, state.mode);
}

test "tick is no-op while already idle" {
    const timeout: u8 = 5;
    var state: lib.State = .{
        .mode = .idle,
        .first_input_time = engine.Timestamp.at(1_000),
        .last_input_time = engine.Timestamp.at(1_000),
    };
    const time = engine.Timestamp.at(1_000);
    try std.testing.expectEqual(lib.State.Transition.none, state.tick(time, timeout));
    try std.testing.expectEqual(lib.State.Mode.idle, state.mode);
}

test "reset is idempotent" {
    var state: lib.State = .{
        .mode = .active,
        .first_input_time = engine.Timestamp.at(1_000),
        .last_input_time = engine.Timestamp.at(1_000),
    };
    state.reset();
    state.reset();
    try std.testing.expectEqual(lib.State.Mode.idle, state.mode);
    try std.testing.expectEqual(null, state.first_input_time);
    try std.testing.expectEqual(null, state.last_input_time);
}
