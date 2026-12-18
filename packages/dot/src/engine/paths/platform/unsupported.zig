//! Placeholder path adapter for platforms not yet supported.
//!
//! Replace the build selection for those targets with a real backend later.

const std = @import("std");
const contract = @import("../contract.zig");

comptime {
    @compileError("Paths resolution backend is not implemented yet for this OS");
}

pub fn validateSocketPath(_: []const u8) contract.ValidateSocketPathError!void {
    return error.UnsupportedOS;
}

pub fn resolve(
    _: std.mem.Allocator,
    _: *const std.process.Environ.Map,
    _: contract.Options,
) contract.ResolveRootsError!contract.Roots {
    return error.UnsupportedOS;
}

pub fn ensure(_: std.Io, _: []const u8) contract.EnsureError!void {
    return error.UnsupportedOS;
}

pub fn dirPermissions() std.Io.File.Permissions {
    return .default_dir;
}

pub fn filePermissions() std.Io.File.Permissions {
    return .default_file;
}
