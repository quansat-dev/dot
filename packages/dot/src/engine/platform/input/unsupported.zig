//! Placeholder input backend for not-yet-supported platforms
//! Replace the build selection for those targets with the real implementation later.

const std = @import("std");
const contract = @import("engine").lib.platform.InputContract;

comptime {
    @compileError("Input backend is not implemented yet for this OS / display protocol");
}

pub const Input = struct {
    pub const InitOptions = contract.InitOptions;
    pub const StartOptions = contract.StartOptions;
    pub const Listener = contract.Listener;

    pub fn init(_: InitOptions) !Input {
        return error.UnsupportedInputBackend;
    }

    pub fn deinit(_: *Input) void {}

    pub fn start(_: *Input, _: StartOptions) !void {
        return error.UnsupportedInputBackend;
    }

    pub fn stop(_: *Input) void {}
};
