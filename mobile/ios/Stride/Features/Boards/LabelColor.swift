import Foundation

/// A label's colour family, by the API's name for it, with the ink and soft
/// tokens its chip is drawn in. A colour the app does not know yet is drawn
/// grey, so a new one on the web never hides a label.
enum LabelColor: String, CaseIterable, Sendable {
    case gray
    case red
    case orange
    case yellow
    case green
    case teal
    case blue
    case purple
    case pink

    init(apiName: String) {
        self = LabelColor(rawValue: apiName) ?? .gray
    }

    var ink: ColorToken {
        switch self {
        case .gray: .labelGray
        case .red: .labelRed
        case .orange: .labelOrange
        case .yellow: .labelYellow
        case .green: .labelGreen
        case .teal: .labelTeal
        case .blue: .labelBlue
        case .purple: .labelPurple
        case .pink: .labelPink
        }
    }

    var soft: ColorToken {
        switch self {
        case .gray: .labelGraySoft
        case .red: .labelRedSoft
        case .orange: .labelOrangeSoft
        case .yellow: .labelYellowSoft
        case .green: .labelGreenSoft
        case .teal: .labelTealSoft
        case .blue: .labelBlueSoft
        case .purple: .labelPurpleSoft
        case .pink: .labelPinkSoft
        }
    }
}
