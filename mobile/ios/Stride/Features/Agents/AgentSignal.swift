import Foundation
import StrideKit

/// The signal light of a task an agent holds, from calm to the one that
/// needs someone first, so the worst of an agent's tasks is the greatest.
/// The server judges it; the app only ages it, between two answers.
enum AgentSignal: Comparable, CaseIterable, Sendable {
    case active
    case quiet
    case silent
    case failed
    case waitingForYou

    /// Nil for a task the server sent no signal for, and for a signal this
    /// build does not know: both show the 1.0 pill.
    init?(_ task: Components.Schemas.MeAgentHeldTask) {
        switch task.signal?.value1 {
        case .active: self = .active
        case .quiet: self = .quiet
        case .silent: self = .silent
        case .failed: self = .failed
        case .waitingForYou: self = .waitingForYou
        case nil: return nil
        }
    }

    /// The light at `moment`, by the server's clock, of a task that last
    /// signalled at `lastSignalAt`: Active turns Quiet, and Quiet Silent,
    /// once the limits have passed. Ageing only makes a light worse; a
    /// failure and a wait do not age, and a signal from after `moment`
    /// counts as now. Without limits or a last signal it stays as sent.
    func aged(
        since lastSignalAt: Date?,
        limits: Components.Schemas.MeAgentSignalMinutes?,
        at moment: Date
    ) -> AgentSignal {
        guard self < .silent, let lastSignalAt, let limits else { return self }

        let silence = moment.timeIntervalSince(lastSignalAt)
        if silence > limits.silentAfter { return .silent }
        return silence > limits.quietAfter ? .quiet : self
    }

    /// The word beside the shape, the web's own.
    var label: LocalizedStringResource {
        switch self {
        case .active: .agentSignalActive
        case .quiet: .agentSignalQuiet
        case .silent: .agentSignalSilent
        case .failed: .agentSignalFailed
        case .waitingForYou: .agentSignalWaiting
        }
    }

    var tone: StatusTone {
        switch self {
        case .active: .done
        case .quiet: .doing
        case .silent: .muted
        case .failed: .blocked
        case .waitingForYou: .ready
        }
    }

    var shape: SignalShape {
        switch self {
        case .active: .disc
        case .quiet: .halfDisc
        case .silent: .ring
        case .failed: .cross
        case .waitingForYou: .diamond
        }
    }
}

extension Components.Schemas.MeAgentSignalMinutes {
    /// Seconds without a signal after which an agent is Quiet.
    var quietAfter: TimeInterval { TimeInterval(quiet * 60) }
    /// Seconds without a signal after which an agent is Silent.
    var silentAfter: TimeInterval { TimeInterval(silent * 60) }
}
