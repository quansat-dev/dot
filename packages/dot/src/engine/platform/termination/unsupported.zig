//! Placeholder termination adapter backend for not-yet-supported platforms
//! Replace the build selection for those targets with the real implementation later.

const std = @import("std");
const contract = @import("engine").lib.platform.TerminationContract;

comptime {
    @compileError("Termination backend is not implemented yet for this OS");
}

pub const Termination = struct {
    pub const InitOptions = contract.InitOptions;

    pub fn init(_: InitOptions) !*Termination {
        return error.UnsupportedOS;
    }

    pub fn deinit(_: *Termination) void {}

    pub fn triggered(_: *const Termination) bool {
        return false;
    }
};
