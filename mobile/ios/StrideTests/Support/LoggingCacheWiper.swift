import os
import StrideKit

/// Writes each wipe into a log the test shares with other recorders, so it
/// can tell what happened first.
struct LoggingCacheWiper: CacheWiping {
    let log: OSAllocatedUnfairLock<[String]>

    func wipe() throws(CacheError) {
        log.withLock { $0.append("wipe") }
    }
}
