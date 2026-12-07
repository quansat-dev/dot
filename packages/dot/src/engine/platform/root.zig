pub const Input = @import("./input/root.zig").Input;
pub const InputContract = @import("./input/contract.zig");

pub const Termination = @import("termination/root.zig").Termination;
pub const TerminationContract = @import("./termination/contract.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
