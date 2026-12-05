/// A load left waiting on a held request while its screen is drawn. It is
/// cancelled when the screen goes, which ends the request.
final class HeldLoad: Sendable {
    private let task: Task<Void, Never>

    init(_ task: Task<Void, Never>) {
        self.task = task
    }

    deinit {
        task.cancel()
    }
}
