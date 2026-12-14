import os

/// Diagnostics. Read with:
///   log stream --info --predicate 'subsystem == "dev.splitear"'
nonisolated enum Log {
    static let router = Logger(subsystem: "dev.splitear", category: "router")
    static let engine = Logger(subsystem: "dev.splitear", category: "engine")
}
