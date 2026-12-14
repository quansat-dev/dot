const std = @import("std");

/// Fixed application directory name under the platform roots.
pub const app_name = "dot";

/// Fixed artifact file names inside the state/runtime directories.
pub const log_file = "engine.log";
pub const lock_file = "engine.lock";
pub const identity_file = "engine.json";
pub const socket_file = "engine.sock";

/// Explicit overrides; they take precedence over environment variables and must be absolute.
/// These paths should point to the final directory path, e.g. on POSIX, the default state
/// directory is `$XDG_STATE_HOME/dot`; an override could be `/custom/state/dot` (notice the
/// last "dot" segment).
pub const Options = struct {
    config_dir: ?[]const u8 = null,
    state_dir: ?[]const u8 = null,
    runtime_dir: ?[]const u8 = null,
};

/// Fully resolved directories.
///
/// Default resolution appends the fixed `dot` component (see `app_name`) to the
/// platform root; explicit overrides (see `Options`) are used as-is.
///
/// Slices are allocated with the allocator supplied to the backend `resolve`.
/// `Paths.resolve` supplies its arena, so callers should release the result via
/// `Paths.deinit` instead of freeing individual slices. Direct backend callers
/// must free `config` and `state`, then `runtime` only when it does not alias
/// `state` (runtime aliases state when no runtime directory is resolved).
pub const Roots = struct {
    /// Configuration directory.
    config: []const u8,
    /// Persistent state directory (default `<state_root>/dot`; overrides as-is).
    state: []const u8,
    /// Ephemeral runtime directory (default `<runtime_root>/dot`; overrides as-is).
    /// Holds the lock, identity and socket; equals `state` when no runtime dir is available.
    runtime: []const u8,
};

/// Errors from resolving the configuration/state/runtime directories.
pub const ResolveRootsError = error{
    /// The target OS is not supported yet.
    UnsupportedOS,
    /// `HOME` was needed but missing.
    HomeNotFound,
    /// XDG_*, DOT_*, HOME env, or an override was relative.
    PathNotAbsolute,
} || std.mem.Allocator.Error;

/// Errors from validating the composed Unix-socket path.
pub const ValidateSocketPathError = error{
    /// The target OS is not supported yet.
    UnsupportedOS,
    /// The composed Unix socket path exceeds the platform limit.
    SocketPathTooLong,
};

/// Errors surfaced by `Paths.resolve`.
pub const ResolveError = ResolveRootsError || ValidateSocketPathError;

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
