const std = @import("std");

/// A transport address.
///
/// On POSIX this is a Unix-domain socket filesystem path;
/// on Windows it is a named-pipe name.
/// control layer treats the bytes as opaque.
/// Listeners copy the address before returning, so it does not need to outlive them.
pub const Address = []const u8;
