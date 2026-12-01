pub const InitOptions = @import("backend_contract").InitOptions;
pub const Sink = @import("backend_contract").Sink;

/// Platform-specific mechanism for listening to global keyboard and mouse events;
/// depending on the build setup and current OS, the implementation will differ
pub const Backend = @import("backend").Backend;
