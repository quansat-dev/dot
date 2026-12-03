//! mechanisms for polling certain signals / events in the system,
//! for example polling for shutdown signal, or for a timer

pub const Shutdown = @import("./shutdown.zig").Shutdown;
pub const Timer = @import("./timer.zig").Timer;

test {
    @import("std").testing.refAllDecls(@This());
}
