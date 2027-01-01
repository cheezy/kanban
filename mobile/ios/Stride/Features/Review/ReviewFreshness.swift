/// Whether the review shown was read since the last connection. It may be an
/// old one after the connection was lost, after nobody followed the
/// connection for a while, after the app was in the background, or after the
/// server said it changed, and then nothing may decide it until a request
/// that set out later has answered.
struct ReviewFreshness: Equatable {
    /// The first request whose answer counts as the review read again; nil
    /// while the review shown is a fresh one.
    private var needed: Int?
    /// The copy is from before a lost connection, so the screen keeps
    /// showing it as the offline copy until it is read again.
    private(set) var showsAsOffline = false

    /// The review shown may be an old one.
    var isStale: Bool { needed != nil }

    /// Doubts the review shown. Only a request numbered after `requests`, the
    /// ones set out so far, clears it. A copy already shown as offline stays so.
    mutating func expire(after requests: Int, showsAsOffline: Bool = false) {
        needed = requests + 1
        self.showsAsOffline = self.showsAsOffline || showsAsOffline
    }

    /// Whether the review must be asked for and no request that would clear
    /// it has set out yet, of the `requests` so far.
    func needsRequest(after requests: Int) -> Bool {
        guard let needed else { return false }

        return requests < needed
    }

    /// The server answered `request`. One that set out before the doubt
    /// began says nothing about it.
    mutating func answered(_ request: Int) {
        guard let needed, request >= needed else { return }

        clear()
    }

    /// Nothing is left to read again: the review was decided here, or went.
    mutating func clear() {
        needed = nil
        showsAsOffline = false
    }
}
