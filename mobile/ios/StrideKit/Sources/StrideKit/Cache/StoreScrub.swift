import Foundation
import SQLite3

/// Rewrites a cache store so that the rows it deleted leave no bytes behind.
///
/// SQLite keeps a deleted row's bytes in the database's free pages and in old
/// frames of its write-ahead log until something overwrites them. `run(_:)`
/// opens the store's file through its own connection, checkpoints the log and
/// truncates it, then rebuilds the database with `VACUUM`, which writes only
/// the live rows, and truncates the log again. The cache calls it after any
/// of a review's rows leave the store, from its own actor, so no other
/// writer of the cache races it.
///
/// It is best effort: a store that cannot be opened, as while the phone is
/// locked, is left as it is, and one that another connection holds busy past
/// the timeout is scrubbed only as far as the steps it let through, and `run`
/// answers false. The cache then owes a scrub, in a marker beside the stores
/// that outlives the process, and runs it again at its next store or forget of
/// a review; a scrub that fails never fails the forget.
enum StoreScrub {
    /// How long a step waits for another connection, such as SwiftData's,
    /// to let go of the database.
    static let busyTimeout: Int32 = 500

    static let settings = [
        // VACUUM's copy of the live rows stays in memory, never in a file.
        "PRAGMA temp_store = MEMORY",
        "PRAGMA secure_delete = ON",
    ]

    /// Scrubs the store at `file`, and says whether every step ran, each
    /// checkpoint to the end. A missing file is never created.
    @discardableResult
    static func run(_ file: URL) -> Bool {
        var handle: OpaquePointer?
        defer { sqlite3_close_v2(handle) }
        guard sqlite3_open_v2(file.path(percentEncoded: false), &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            return false
        }

        sqlite3_busy_timeout(handle, busyTimeout)
        // Each step runs even when one before it was stopped short, so a log a
        // reader held still gets the VACUUM, and the VACUUM the last checkpoint.
        var ran = settings.map { execute($0, on: handle) }.allSatisfy { $0 }
        ran = checkpoint(handle) && ran
        ran = execute("VACUUM", on: handle) && ran
        ran = checkpoint(handle) && ran
        return ran
    }

    private static func execute(_ statement: String, on handle: OpaquePointer?) -> Bool {
        sqlite3_exec(handle, statement, nil, nil, nil) == SQLITE_OK
    }

    /// Copies the log into the database and empties it. `PRAGMA
    /// wal_checkpoint` answers OK even when a reader stopped it short, so
    /// this asks through the call that answers busy then.
    private static func checkpoint(_ handle: OpaquePointer?) -> Bool {
        sqlite3_wal_checkpoint_v2(handle, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil) == SQLITE_OK
    }
}
