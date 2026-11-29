/// One of the Targets header's tiles: a status and how many targets are in it.
struct TargetStatusCount: Hashable, Sendable {
    let status: TargetStatus
    let count: Int
}
