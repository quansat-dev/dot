const std = @import("std");

pub const lib = struct {
    pub const Activity = @import("activity.zig").Activity;
    pub const App = @import("app.zig").App;
    pub const Logger = @import("logger.zig").Logger;
    pub const Event = @import("event/root.zig").Event;
    pub const State = @import("state.zig").State;
    pub const Timestamp = @import("time.zig").Timestamp;

    pub const Input = @import("input/root.zig").Input;
    pub const InputContract = @import("input/contract.zig");

    pub const Termination = @import("termination/root.zig").Termination;
    pub const TerminationContract = @import("termination/contract.zig");

    pub const Paths = @import("paths/root.zig").Paths;
    pub const PathsContract = @import("paths/contract.zig");

    pub const ipc = @import("ipc/root.zig");
    pub const IpcContract = @import("ipc/contract.zig");
};

pub const Logger = lib.Logger;
pub const Engine = @import("engine.zig").Engine;
pub const bo = @import("build_options");

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(lib);
}
