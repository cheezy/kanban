import Foundation

/// Keeps the notes typed on review notifications that were not sent, one for
/// each task, the latest (design section 6.13). Each waits here until its
/// review's Request changes sheet takes it, the review is decided or the person
/// signs out.
///
/// The notes are one file in the app's own Application Support, left out of
/// backups and unreadable until the device is first unlocked after a restart.
/// When the file cannot be read or written, they stay in memory for as long as
/// the app runs.
///
/// A note belongs to the sign-in it was typed under: whenever that can be
/// checked, the notes of any other are removed.
@MainActor
final class KeptReviewNotes {
    /// The file the app keeps them in.
    static var fileInApplicationSupport: URL {
        .applicationSupportDirectory.appending(path: "KeptReviewNotes/notes.json", directoryHint: .notDirectory)
    }

    /// Nil keeps the notes in memory only, for tests, previews and the stub
    /// sign-in.
    private let file: URL?
    /// The sign-in the device has now, nil when it is signed out. It throws
    /// while the Keychain refuses a read.
    private let signInID: @MainActor () throws -> String?
    /// The notices that say a note was kept, which go when it is not any more.
    /// Nil where nothing shows notices, as in previews and the stub sign-in.
    private let notices: ReplyNotices?

    private var notes: [KeptReviewNote] = []
    /// The submissions the server answered a note for while the app ran: sent,
    /// decided, submitted again or gone. A note for one has nowhere to go.
    private var settled: Set<Submission> = []
    /// The file was read, or there is none. Until then it is never written, so
    /// a file the device will not open yet is not replaced.
    private var isLoaded = false
    /// The file holds the notes as they are.
    private var isWritten = true

    init(
        file: URL?,
        signInID: @escaping @MainActor () throws -> String?,
        notices: ReplyNotices? = nil
    ) {
        self.file = file
        self.signInID = signInID
        self.notices = notices
    }

    /// Keeps `note` in place of any other for its task.
    func keep(_ note: KeptReviewNote) {
        change { notes in
            notes.removeAll { $0.taskID == note.taskID }
            notes.append(note)
        }
    }

    /// Keeps `note` again after its sheet closed unsent, unless a newer one for
    /// its task came meanwhile, or the server answered for its submission: the
    /// sheet can take a note that is still on its way from the notification.
    func putBack(_ note: KeptReviewNote) {
        guard settled.contains(Submission(of: note)) == false else { return }

        change { notes in
            guard notes.contains(where: { $0.taskID == note.taskID }) == false else { return }

            notes.append(note)
        }
    }

    /// Hands over the note kept for `taskID` to its Request changes sheet, and
    /// keeps it no longer. The notice about it goes too: the person is where it
    /// would take them. Nil, with the note still kept, while nobody can say
    /// whose sign-in this is.
    func take(_ taskID: Int) -> KeptReviewNote? {
        do {
            _ = try signInID()
        } catch {
            return nil
        }

        notices?.withdraw(taskID)
        var taken: KeptReviewNote?
        change { notes in
            taken = notes.first { $0.taskID == taskID }
            notes.removeAll { $0.taskID == taskID }
        }
        return taken
    }

    /// Whether the note sent with `key` is still the one kept for its task.
    func holds(key: String) -> Bool {
        change { _ in }
        return notes.contains { $0.key == key }
    }

    /// Whether any note is kept for `taskID`.
    func holds(taskID: Int) -> Bool {
        change { _ in }
        return notes.contains { $0.taskID == taskID }
    }

    /// Removes `note` once the server answered for its submission, which takes
    /// no note again. Returns whether it was still the one kept for its task.
    func settle(_ note: KeptReviewNote) -> Bool {
        settled.insert(Submission(of: note))
        return remove(key: note.key)
    }

    /// Removes the note sent with `key`, and no newer one for its task. Returns
    /// whether it was still kept.
    @discardableResult
    func remove(key: String) -> Bool {
        let isKept = holds(key: key)
        if isKept { change { notes in notes.removeAll { $0.key == key } } }
        return isKept
    }

    /// Removes the note for a review that no longer waits on the person, and the
    /// notice about it.
    func remove(taskID: Int) {
        change { notes in notes.removeAll { $0.taskID == taskID } }
        notices?.withdraw(taskID)
    }

    /// Forgets every note, in memory and on the device, and the notices about
    /// them, when the person signs out.
    func forget() async {
        notes = []
        isLoaded = true
        isWritten = false
        settled = []
        write()
        await notices?.withdrawAll()
    }

    /// One submission of one task.
    private struct Submission: Hashable {
        let taskID: Int
        let requestedAt: Date

        init(of note: KeptReviewNote) {
            taskID = note.taskID
            requestedAt = note.requestedAt
        }
    }

    /// Makes one change to the notes: reads the file first, drops what belongs
    /// to another sign-in before and after, with its notice, and writes the
    /// file when it differs from them.
    private func change(_ edit: (inout [KeptReviewNote]) -> Void) {
        // Thrown by the Keychain before the first unlock: nobody can say whose
        // the notes are yet, so they wait.
        let signIn = Result { try signInID() }
        load()
        let before = notes
        let dropped = dropOthers(than: signIn)
        edit(&notes)
        _ = dropOthers(than: signIn)
        if notes != before { isWritten = false }
        if isLoaded, isWritten == false { write() }

        for taskID in dropped where notes.contains(where: { $0.taskID == taskID }) == false {
            notices?.withdraw(taskID)
        }
    }

    /// Returns the tasks whose notes it dropped.
    private func dropOthers(than signIn: Result<String?, any Error>) -> [Int] {
        guard case .success(let current) = signIn else { return [] }

        let dropped = notes.filter { $0.signIn != current }.map(\.taskID)
        notes.removeAll { $0.signIn != current }
        return dropped
    }

    /// Reads the file the first time it can be read. What was kept meanwhile is
    /// newer than what it holds.
    private func load() {
        guard isLoaded == false else { return }
        guard let file else {
            isLoaded = true
            return
        }

        do {
            let stored = try JSONDecoder().decode([KeptReviewNote].self, from: Data(contentsOf: file))
            isLoaded = true
            notes = stored.filter { note in notes.contains { $0.taskID == note.taskID } == false } + notes
        } catch CocoaError.fileReadNoSuchFile {
            isLoaded = true
        } catch is DecodingError {
            // Nothing this version can read, and nothing the person could open.
            isLoaded = true
        } catch {
            // Still locked: the notes wait in memory, and the file as it is.
        }
    }

    /// A write that fails leaves the notes in memory, and the next change tries
    /// again.
    private func write() {
        guard let file else { return }

        do {
            guard notes.isEmpty == false else {
                if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
                    try FileManager.default.removeItem(at: file)
                }
                isWritten = true
                return
            }

            var folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try JSONEncoder().encode(notes).write(
                to: file,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            isWritten = true
        } catch {
            // Only the copy on the device is missing.
        }
    }
}
