import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// The notes typed on review notifications that were not sent (W3455): where
/// they are kept, whose they are, and when they go.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct KeptReviewNotesTests {
    private let container: TemporaryContainer
    private let file: URL
    private let signIn = SignInIDBox("sign-in-1")

    init() throws {
        container = try TemporaryContainer()
        file = container.url.appending(path: "KeptReviewNotes/notes.json", directoryHint: .notDirectory)
    }

    private func notes() -> KeptReviewNotes {
        KeptReviewNotes(file: file, signInID: signIn.read)
    }

    private static func note(
        _ text: String = "Fix it.",
        taskID: Int = 4812,
        signIn: String = "sign-in-1",
        key: String = "key-1",
        requestedAt: Date = Date(timeIntervalSince1970: 1_795_000_000)
    ) -> KeptReviewNote {
        KeptReviewNote(signIn: signIn, taskID: taskID, requestedAt: requestedAt, text: text, key: key)
    }

    private var isOnDevice: Bool { FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) }

    // MARK: On the device

    @Test("a note is still there when the app starts again, and only until it is taken")
    func survivesARestart() {
        notes().keep(Self.note())

        #expect(notes().take(4812) == Self.note())
        #expect(notes().take(4812) == nil)
        #expect(isOnDevice == false)
    }

    @Test("the notes stay out of backups, also after the folder was written twice")
    func outOfBackups() throws {
        let kept = notes()
        kept.keep(Self.note())
        kept.keep(Self.note("Another", taskID: 4818, key: "key-2"))

        let folder = file.deletingLastPathComponent()
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test("a file that cannot be read yet is never written over, and its notes join once it can")
    func unreadableFile() throws {
        notes().keep(Self.note("Before the restart", taskID: 4818, key: "key-0"))
        let path = file.path(percentEncoded: false)
        // As a protected file is before the first unlock: there, and closed.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        let kept = notes()

        kept.keep(Self.note())
        #expect(kept.holds(key: "key-1"))

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        #expect(kept.holds(key: "key-0"))
        #expect(kept.holds(key: "key-1"))
        // And now both are on the device.
        #expect(notes().holds(key: "key-0"))
        #expect(notes().holds(key: "key-1"))
    }

    @Test("a note typed meanwhile wins over the one an unreadable file held for its task")
    func newerThanTheFile() throws {
        notes().keep(Self.note("Older", key: "key-0"))
        let path = file.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        let kept = notes()
        kept.keep(Self.note("Newer"))

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)

        #expect(kept.take(4812)?.key == "key-1")
        #expect(kept.take(4812) == nil)
    }

    @Test("a file this version cannot read is replaced")
    func brokenFile() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)

        notes().keep(Self.note())

        #expect(notes().holds(key: "key-1"))
    }

    @Test("a note stays in memory when it cannot be written, and is written later")
    func unwritable() throws {
        // Read first, while there is nothing, so that only the write fails: a
        // file where the folder should be refuses every one.
        let kept = notes()
        #expect(kept.holds(key: "key-1") == false)
        let folder = file.deletingLastPathComponent()
        try Data().write(to: folder)

        kept.keep(Self.note())
        #expect(kept.holds(key: "key-1"))

        try FileManager.default.removeItem(at: folder)
        #expect(kept.holds(key: "key-1"))
        #expect(notes().holds(key: "key-1"))
    }

    // MARK: Whose they are

    @Test("another sign-in's notes go from the device too, as soon as it is known", arguments: ["sign-in-2", nil])
    func anotherSignIn(next: String?) {
        notes().keep(Self.note())
        signIn.become(next)

        #expect(notes().take(4812) == nil)

        #expect(isOnDevice == false)
    }

    @Test("a note of another sign-in is never kept")
    func keepsOnlyItsOwn() {
        let kept = notes()

        kept.keep(Self.note(signIn: "sign-in-2"))

        // Before anything else touches the notes, which would drop it too.
        #expect(isOnDevice == false)
        #expect(kept.holds(key: "key-1") == false)
    }

    @Test("while nobody can say whose sign-in it is, a note is kept and not handed out")
    func unreadableSignIn() {
        signIn.refuse(with: AuthStoreError.keychain(-25308))
        let kept = notes()

        kept.keep(Self.note())
        #expect(kept.take(4812) == nil)
        #expect(kept.holds(key: "key-1"))

        signIn.become("sign-in-1")
        #expect(kept.take(4812) == Self.note())
    }

    @Test("a sign-out forgets every note, in memory and on the device, and asks for its notices to go")
    func forget() async {
        let notices = RecordingReplyNotices()
        let kept = KeptReviewNotes(file: file, signInID: signIn.read, notices: notices.notices)
        kept.keep(Self.note())
        kept.keep(Self.note(taskID: 4818, key: "key-2"))

        await kept.forget()

        #expect(kept.take(4812) == nil)
        #expect(kept.take(4818) == nil)
        #expect(isOnDevice == false)
        #expect(notices.signOuts == 1)
    }

    @Test("a sign-out forgets the notes of a file it cannot read")
    func forgetUnreadable() async throws {
        notes().keep(Self.note())
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path(percentEncoded: false))

        await notes().forget()

        #expect(isOnDevice == false)
    }

    // MARK: One for each task

    @Test("a newer note for a task takes the older one's place, and another task's stays")
    func latestForEachTask() {
        let kept = notes()
        kept.keep(Self.note("Older", key: "key-0"))
        kept.keep(Self.note(taskID: 4818, key: "key-2"))

        kept.keep(Self.note())

        #expect(kept.holds(key: "key-0") == false)
        #expect(kept.take(4812)?.key == "key-1")
        #expect(kept.take(4818)?.key == "key-2")
    }

    @Test("putting a note back never replaces a newer one")
    func putBack() {
        let kept = notes()
        kept.putBack(Self.note("Older", key: "key-0"))
        #expect(kept.holds(key: "key-0"))

        kept.keep(Self.note())
        kept.putBack(Self.note("Older", key: "key-0"))

        #expect(kept.holds(key: "key-0") == false)
        #expect(kept.take(4812)?.key == "key-1")
    }

    @Test("an answer removes its own note and says whether it was still the latest")
    func removeByKey() {
        let kept = notes()
        kept.keep(Self.note())

        #expect(kept.remove(key: "key-0") == false)
        #expect(kept.holds(key: "key-1"))
        #expect(kept.remove(key: "key-1"))
        #expect(kept.remove(key: "key-1") == false)
    }

    @Test("a review that went takes its own note with it")
    func removeByTask() {
        let kept = notes()
        kept.keep(Self.note())
        kept.keep(Self.note(taskID: 4818, key: "key-2"))

        kept.remove(taskID: 4812)

        #expect(kept.holds(key: "key-1") == false)
        #expect(kept.holds(taskID: 4812) == false)
        #expect(kept.holds(key: "key-2"))
        #expect(kept.holds(taskID: 4818))
    }

    @Test("a settled submission takes no note back, and the next one or another task's does")
    func settled() {
        let kept = notes()
        kept.keep(Self.note())
        #expect(kept.settle(Self.note()))
        #expect(kept.settle(Self.note()) == false)

        kept.putBack(Self.note())
        kept.putBack(Self.note("Fix it all.", key: "key-3"))
        #expect(kept.take(4812) == nil)

        let next = Self.note(key: "key-4", requestedAt: Date(timeIntervalSince1970: 1_795_000_060))
        kept.putBack(next)
        kept.putBack(Self.note(taskID: 4818, key: "key-5"))
        #expect(kept.take(4812) == next)
        #expect(kept.take(4818)?.key == "key-5")
    }

    @Test("the notice about a note goes when its sheet opens or its review went, and another task's stays", arguments: [true, false])
    func noticeGoes(taken: Bool) async {
        let notices = RecordingReplyNotices()
        let kept = KeptReviewNotes(file: nil, signInID: signIn.read, notices: notices.notices)
        kept.keep(Self.note())
        await notices.notices.post(ReplyNotice(.offline, for: ReplyBench.reply()))
        await notices.notices.post(ReplyNotice(.offline, for: ReplyBench.reply(taskID: 4818)))

        if taken { _ = kept.take(4812) } else { kept.remove(taskID: 4812) }

        #expect(notices.shown == [ReplyNotice.id(taskID: 4818)])
    }

    @Test("the notice stays while its note cannot be handed out, and goes with a review whose note was taken")
    func noticeWaitsWithTheNote() async {
        let notices = RecordingReplyNotices()
        let kept = KeptReviewNotes(file: nil, signInID: signIn.read, notices: notices.notices)
        signIn.refuse(with: AuthStoreError.keychain(-25308))
        kept.keep(Self.note())
        await notices.notices.post(ReplyNotice(.locked, for: ReplyBench.reply()))

        #expect(kept.take(4812) == nil)
        #expect(notices.shown == [ReplyNotice.id(taskID: 4812)])

        signIn.become("sign-in-1")
        #expect(kept.take(4812) != nil)
        await notices.notices.post(ReplyNotice(.offline, for: ReplyBench.reply()))
        kept.remove(taskID: 4812)
        #expect(notices.shown.isEmpty)
    }

    @Test("the notices about another sign-in's notes go with them, and one about a note typed since stays")
    func noticesOfAnotherSignIn() async {
        let notices = RecordingReplyNotices()
        let kept = KeptReviewNotes(file: nil, signInID: signIn.read, notices: notices.notices)
        kept.keep(Self.note())
        kept.keep(Self.note(taskID: 4818, key: "key-2"))
        await notices.notices.post(ReplyNotice(.offline, for: ReplyBench.reply()))
        await notices.notices.post(ReplyNotice(.offline, for: ReplyBench.reply(taskID: 4818)))

        // A new approval key signs in again without a sign-out.
        signIn.become("sign-in-2")
        kept.keep(Self.note(signIn: "sign-in-2", key: "key-3"))

        #expect(notices.shown == [ReplyNotice.id(taskID: 4812)])
        #expect(notices.signOuts == 0)
        #expect(kept.holds(key: "key-3"))
    }

    // MARK: The key

    @Test("the same text for the same submission keeps its key, and anything else needs a new one")
    func key() {
        let note = Self.note()

        #expect(note.key(for: "Fix it.", at: note.requestedAt) == "key-1")
        #expect(note.key(for: "Fix it all.", at: note.requestedAt) == nil)
        #expect(note.key(for: "Fix it.", at: note.requestedAt.addingTimeInterval(1)) == nil)
        #expect(note.key(for: "Fix it.", at: nil) == nil)

        #expect(note.edited(to: "Fix it.", newKey: { "key-2" }).key == "key-1")
        let edited = note.edited(to: "Fix it all.", newKey: { "key-2" })
        #expect(edited.key == "key-2")
        #expect(edited.text == "Fix it all.")
        #expect(edited.requestedAt == note.requestedAt)
    }
}
