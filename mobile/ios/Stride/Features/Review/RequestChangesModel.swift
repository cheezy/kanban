import Foundation
import Observation

/// The Request changes sheet (design section 6.7): the notes for the agent,
/// typed or dictated, with a chip for each failed verdict that adds its note,
/// sent once. Offline it waits, and says it needs a connection.
@MainActor
@Observable
final class RequestChangesModel: Identifiable {
    let id = UUID()
    /// The task's identifier and title, for the sheet's heading.
    let identifier: String
    let title: String
    /// Who gets the notes, for the footnote; nil when the review names no agent.
    let agentName: String?
    let findings: [ReviewFinding]
    /// The note typed on the review's notification that this sheet opened with,
    /// which was not sent from there; nil when the person starts a new one.
    let reply: KeptReviewNote?
    var text: String
    private(set) var isSending = false
    /// Why the last send did not go through, shown in the sheet.
    private(set) var problem: RequestChangesProblem?

    @ObservationIgnored private let offline: @MainActor () -> Bool
    @ObservationIgnored private let reading: @MainActor () -> Bool
    @ObservationIgnored private let submit: @MainActor (String) async -> RequestChangesProblem?
    @ObservationIgnored private let follow: @MainActor () async -> Void

    init(
        identifier: String,
        title: String,
        agentName: String?,
        findings: [ReviewFinding],
        reply: KeptReviewNote? = nil,
        isOffline: @escaping @MainActor () -> Bool,
        isReadingAgain: @escaping @MainActor () -> Bool = { false },
        follow: @escaping @MainActor () async -> Void = {},
        send: @escaping @MainActor (String) async -> RequestChangesProblem?
    ) {
        self.identifier = identifier
        self.title = title
        self.agentName = agentName
        self.findings = findings
        self.reply = reply
        text = reply?.text ?? ""
        offline = isOffline
        reading = isReadingAgain
        self.follow = follow
        submit = send
    }

    /// The sheet for the review shown.
    convenience init(
        content: ReviewContent,
        reply: KeptReviewNote? = nil,
        isOffline: @escaping @MainActor () -> Bool,
        isReadingAgain: @escaping @MainActor () -> Bool = { false },
        follow: @escaping @MainActor () async -> Void = {},
        send: @escaping @MainActor (String) async -> RequestChangesProblem?
    ) {
        self.init(
            identifier: content.identifier,
            title: content.title,
            agentName: content.agent?.name,
            findings: content.findings,
            reply: reply,
            isOffline: isOffline,
            isReadingAgain: isReadingAgain,
            follow: follow,
            send: send
        )
    }

    /// Follows the connection while the sheet shows, until the caller stops,
    /// so `isOffline` stays current after a route took the review's screen,
    /// which followed it, away and left the sheet sending (W2974 review).
    func followConnection() async {
        await follow()
    }

    var isOffline: Bool { offline() }

    /// The notes hold something visible (`RequestChangesNote`).
    var hasText: Bool { note.hasText }

    var isTooLong: Bool { note.isTooLong }

    /// The reply this sheet opened with, as the person left it, when the sheet
    /// closes for another screen before it was sent; nil once the text was
    /// cleared, and for notes that did not come from a notification.
    var unsentReply: KeptReviewNote? { hasText ? reply?.edited(to: notes) : nil }

    /// Send needs some visible text, no more than the limit, and a connection,
    /// and waits while the notes are on their way or the review, which may
    /// have changed, is read again.
    var canSend: Bool { hasText && !isTooLong && !isSending && !isOffline && !reading() }

    /// A finding's chip adds its note once.
    func canAdd(_ finding: ReviewFinding) -> Bool {
        !isSending && !text.contains(finding.note)
    }

    /// Adds a finding's note to the end of the text, after a blank line when
    /// there is text already.
    func add(_ finding: ReviewFinding) {
        guard canAdd(finding) else { return }

        let written = text.replacing(/\s+$/, with: "")
        text = written.isEmpty ? finding.note : written + "\n\n" + finding.note
    }

    /// "Claude gets this note. The task stays in Review until the changes are
    /// picked up." (decision 10).
    var footnote: LocalizedStringResource {
        agentName.map { .reviewChangesFootnote(agent: $0) } ?? .reviewChangesFootnoteNoAgent
    }

    /// Sends the notes. The review that opened the sheet closes it, through
    /// the shell's presenter, when they went through or when the review was
    /// decided or resubmitted elsewhere or left the person's queue, even
    /// after a route took the review's screen away.
    func send() async {
        guard canSend else { return }

        isSending = true
        defer { isSending = false }
        problem = nil
        problem = await submit(notes)
    }

    /// The text without the blank space around it, which is what is sent.
    var notes: String { note.text }

    private var note: RequestChangesNote { RequestChangesNote(text) }
}
