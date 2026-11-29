import Foundation

/// What the New task sheet's Board row shows beside its label.
enum CaptureBoardValue: Equatable, Sendable {
    /// The chosen board's name, shown as the server sent it.
    case board(String)
    /// The boards are still on their way.
    case loading
    /// No board is chosen, and a message below the form says why.
    case none
}

/// Why the New task sheet has no boards to offer.
enum CaptureLoadProblem: Equatable, Sendable {
    /// Offline, with no boards saved on the device.
    case nothingSaved
    /// Online, but the server could not be reached.
    case unreachable

    var text: LocalizedStringResource {
        switch self {
        case .nothingSaved: .nowOfflineNothing
        case .unreachable: .signInNetworkError
        }
    }
}
