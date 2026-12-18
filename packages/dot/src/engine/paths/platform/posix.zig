//! POSIX path resolution
//!
//! Follows the XDG Base Directory specification with two escapes: `DOT_STATE_DIR` & `DOT_RUNTIME_DIR`;
//! Overrides must be absolute. Unset runtime directory falls back to state directory.

const std = @import("std");
const contract = @import("../contract.zig");

// ====================================
// CONTRACT-COMPLIANT INTERFACE
// ====================================
pub fn validateSocketPath(path: []const u8) contract.ValidateSocketPathError!void {
    _ = std.Io.net.UnixAddress.init(path) catch |err| switch (err) {
        error.NameTooLong => return error.SocketPathTooLong,
    };
}

pub fn resolve(
    allocator: std.mem.Allocator,
    environ: *const std.process.Environ.Map,
    options: contract.Options,
) contract.ResolveRootsError!contract.Roots {
    const config_dir = try resolveConfigDir(allocator, environ, options.config_dir);
    errdefer allocator.free(config_dir);

    const state_dir = try resolveStateDir(allocator, environ, options.state_dir);
    errdefer allocator.free(state_dir);

    const runtime_dir = (try resolveRuntimeDir(allocator, environ, options.runtime_dir)) orelse state_dir;

    return .{ .config = config_dir, .state = state_dir, .runtime = runtime_dir };
}

/// Creates directories if not yet and verify that it is private, non-symlink.
/// Existing directories are not chmod-ed, unsafe ones are rejected
pub fn ensure(io: std.Io, path: []const u8) contract.EnsureError!void {
    const created = std.Io.Dir.createDirPathStatus(.cwd(), io, path, dirPermissions()) catch |err| switch (err) {
        // Path exists but not a directory
        error.NotDir => .existed,
        else => |e| return e,
    };

    if (created == .existed) {
        const stat = try std.Io.Dir.statFile(.cwd(), io, path, .{ .follow_symlinks = false });
        switch (stat.kind) {
            .directory => {},
            .sym_link => return error.SymlinkNotAllowed,
            else => return error.NotADirectory,
        }

        if (stat.permissions.toMode() & 0o077 != 0) return error.InsecureDirectory;
    }
}

pub fn dirPermissions() std.Io.File.Permissions {
    return std.Io.File.Permissions.fromMode(0o700);
}

pub fn filePermissions() std.Io.File.Permissions {
    return std.Io.File.Permissions.fromMode(0o600);
}

// ====================================
// PATH RESOLUTION
// ====================================
fn resolveConfigDir(
    allocator: std.mem.Allocator,
    environ: *const std.process.Environ.Map,
    override: ?[]const u8,
) contract.ResolveRootsError![]const u8 {
    if (override) |dir| {
        if (!std.fs.path.isAbsolute(dir)) return error.PathNotAbsolute;
        return try allocator.dupe(u8, dir);
    }
    if (try envAsAbsolutePath(environ, "DOT_CONFIG_DIR")) |dir| {
        return try allocator.dupe(u8, dir);
    }
    if (try envAsAbsolutePath(environ, "HOME")) |home| {
        return try std.fs.path.join(allocator, &.{ home, ".config", contract.app_name });
    }

    return error.HomeNotFound;
}

fn resolveStateDir(
    allocator: std.mem.Allocator,
    environ: *const std.process.Environ.Map,
    override: ?[]const u8,
) contract.ResolveRootsError![]const u8 {
    if (override) |dir| {
        if (!std.fs.path.isAbsolute(dir)) return error.PathNotAbsolute;
        return try allocator.dupe(u8, dir);
    }
    if (try envAsAbsolutePath(environ, "DOT_STATE_DIR")) |dir| {
        return try allocator.dupe(u8, dir);
    }
    if (try envAsAbsolutePath(environ, "XDG_STATE_HOME")) |xdg_dir| {
        return try std.fs.path.join(allocator, &.{ xdg_dir, contract.app_name });
    }
    if (try envAsAbsolutePath(environ, "HOME")) |home| {
        return try std.fs.path.join(allocator, &.{ home, ".local", "state", contract.app_name });
    }

    return error.HomeNotFound;
}

fn resolveRuntimeDir(
    allocator: std.mem.Allocator,
    environ: *const std.process.Environ.Map,
    override: ?[]const u8,
) contract.ResolveRootsError!?[]const u8 {
    if (override) |dir| {
        if (!std.fs.path.isAbsolute(dir)) return error.PathNotAbsolute;
        return try allocator.dupe(u8, dir);
    }
    if (try envAsAbsolutePath(environ, "DOT_RUNTIME_DIR")) |dir| {
        return try allocator.dupe(u8, dir);
    }
    if (try envAsAbsolutePath(environ, "XDG_RUNTIME_DIR")) |xdg_dir| {
        return try std.fs.path.join(allocator, &.{ xdg_dir, contract.app_name });
    }
    return null;
}

// ====================================
// UTILITIES
// ====================================
/// get value of a non-empty environment variable by key, if set
fn env(environ: *const std.process.Environ.Map, key: []const u8) ?[]const u8 {
    const value = environ.get(key) orelse return null;
    return if (value.len == 0) null else value;
}

fn envAsAbsolutePath(environ: *const std.process.Environ.Map, key: []const u8) error{PathNotAbsolute}!?[]const u8 {
    const value = env(environ, key);
    if (value) |v| {
        if (!std.fs.path.isAbsolute(v)) return error.PathNotAbsolute;
        return v;
    }
    return null;
}

test {
    std.testing.refAllDecls(@import("posix.test.zig"));
}
