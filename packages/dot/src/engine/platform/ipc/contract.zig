//! Shared types and semantic error sets for the IPC transport.
//!
//! Backends map platform-specific failures onto these errors so the control
//! plane can stay portable.

const std = @import("std");

/// A transport address.
///
/// On POSIX this is a Unix-domain socket filesystem path; on Windows it is a
/// named-pipe name. The interpretation depends on the target build, so the
/// control layer treats the bytes as opaque. Listeners copy the address before
/// returning, so it does not need to outlive them.
pub const Address = []const u8;

pub const BindError = error{
    UnsupportedOS,
    PathTooLong,
    AddressInUse,
    AddressNotSocket,
    InsecureDirectory,
    PermissionDenied,
    AccessDenied,
    FileNotFound,
    NotDir,
    SymLinkLoop,
    ReadOnlyFileSystem,
    ProcessFdQuotaExceeded,
    SystemFdQuotaExceeded,
    SystemResources,
    Unexpected,
} || std.Io.Cancelable;

pub const ConnectError = error{
    UnsupportedOS,
    PathTooLong,
    ConnectionRefused,
    FileNotFound,
    NotDir,
    SymLinkLoop,
    ReadOnlyFileSystem,
    PermissionDenied,
    AccessDenied,
    ProcessFdQuotaExceeded,
    SystemFdQuotaExceeded,
    SystemResources,
    WouldBlock,
    NetworkDown,
    Unexpected,
} || std.Io.Cancelable;

pub const AcceptError = error{
    /// The listener was closed or interrupted while waiting for a connection.
    Closed,
    UnsupportedOS,
    ProcessFdQuotaExceeded,
    SystemFdQuotaExceeded,
    SystemResources,
    NetworkDown,
    ConnectionAborted,
    BlockedByFirewall,
    ProtocolFailure,
    Unexpected,
} || std.Io.Cancelable;

pub const ReadError = error{
    UnsupportedOS,
    EndOfStream,
    Timeout,
    TimeoutUnsupported,
    ConnectionReset,
    SystemResources,
    AccessDenied,
    NetworkDown,
    Unexpected,
} || std.Io.Cancelable;

pub const WriteError = error{
    UnsupportedOS,
    Timeout,
    TimeoutUnsupported,
    BrokenPipe,
    ConnectionReset,
    SystemResources,
    Unexpected,
} || std.Io.Cancelable;
