/// The reviews either side of one in the queue, for J and K. The queue's
/// ends stop: J on the last review and K on the first do nothing, as the
/// menu shows by greying them, where Next after a decision goes round.
struct ReviewNeighbours: Equatable, Sendable {
    let previous: Int?
    let next: Int?

    /// `taskID`'s neighbours in `queue`, the task ids in the queue's order.
    /// A review no longer in the queue, as one just decided, has the
    /// queue's first review after it and none before.
    init(of taskID: Int, in queue: [Int]) {
        guard let index = queue.firstIndex(of: taskID) else {
            previous = nil
            next = queue.first
            return
        }

        previous = index > queue.startIndex ? queue[index - 1] : nil
        next = index + 1 < queue.endIndex ? queue[index + 1] : nil
    }

    /// The review J (`.next`) or K (`.previous`) moves to, if any.
    func target(_ shortcut: ReviewShortcut) -> Int? {
        switch shortcut {
        case .next: next
        case .previous: previous
        case .nextFile, .approve, .requestChanges: nil
        }
    }
}
