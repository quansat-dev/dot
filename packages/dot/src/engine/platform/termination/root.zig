const builtin = @import("builtin");

pub const Termination = switch (builtin.os.tag) {
    .linux,
    .macos,
    .freebsd,
    .netbsd,
    .openbsd,
    .dragonfly,
    .illumos,
    => @import("posix.zig").Termination,
    else => @import("unsupported.zig").Termination,
};

test {
    @import("std").testing.refAllDecls(@This());
}
