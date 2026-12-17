pub const Input = @import("./input/root.zig").Input;
pub const InputContract = @import("./input/contract.zig");

pub const Termination = @import("termination/root.zig").Termination;
pub const TerminationContract = @import("./termination/contract.zig");

pub const Paths = @import("./paths/root.zig").Paths;
pub const PathsContract = @import("./paths/contract.zig");

pub const ipc = @import("./ipc/root.zig");
pub const IpcContract = @import("./ipc/contract.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
