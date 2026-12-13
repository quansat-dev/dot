const std = @import("std");

/// Fixed application directory name under the platform roots.
pub const app_name = "dot";

/// Fixed artifact file names inside the state/runtime directories.
pub const log_file = "engine.log";
pub const lock_file = "engine.lock";
pub const identity_file = "engine.json";
pub const socket_file = "engine.sock";

/// Explicit overrides; takes precedence over environment variables and must be absolute.
/// These dirpath should point to the final dirpath, e.g. on POSIX, the default state directory is
/// `$XDG_STATE_HOME/dot`; an override could be `/custom/state/dot` (notice the last "dot" segment)
pub const Options = struct {
    config_dir: ?[]const u8 = null,
    state_dir: ?[]const u8 = null,
    runtime_dir: ?[]const u8 = null,
};

/// Fully resolved directories, including the fixed `dot` component.
/// Non-null slices are owned by the caller; runtime may alias state when no runtime root is resolved;
/// free state first, then free runtime **only if** it does not alias.
pub const Roots = struct {
    /// configuration artifacts
    config: []const u8,
    /// `<state_root>/dot`: persistent artifacts such as the log.
    state: []const u8,
    /// `<runtime_root>/dot`: ephemeral artifacts such as the lock and socket.
    runtime: []const u8,
};

pub const ResolveError = error{
    /// The target OS is not supported yet.
    UnsupportedOS,
    /// `HOME` was needed but missing or not absolute.
    HomeNotFound,
    /// An XDG_* dir env,  `DOT_*` override, or root option was relative.
    PathNotAbsolute,
    /// The composed Unix socket path exceeds the platform limit.
    SocketPathTooLong,
} || std.mem.Allocator.Error;

pub const EnsureError = error{
    /// The target OS is not supported yet.
    UnsupportedOS,
    /// An existing path is not a directory.
    NotADirectory,
    /// An existing path is a symbolic link.
    SymlinkNotAllowed,
    /// An existing directory exposes group or other permissions.
    InsecureDirectory,
} || std.Io.Dir.CreateDirPathError;
