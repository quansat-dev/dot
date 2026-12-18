//! Placeholder transport adapter for platforms not yet supported.
//!
//! Replace the build selection for those targets with a real backend later.

const std = @import("std");
const contract = @import("../contract.zig");

comptime {
    @compileError("IPC backend is not implemented yet for this OS");
}

