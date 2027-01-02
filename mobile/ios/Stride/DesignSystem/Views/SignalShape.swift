import SwiftUI

/// The mark a signal light draws before its word, one shape per state, so
/// the colour is never the only sign. The paths are the design's, drawn in a
/// square of ten units (the Agents 1.1 board, W3438); fill them even-odd, so
/// the inner shape is a hole.
enum SignalShape: Shape {
    case diamond
    case cross
    case ring
    case halfDisc
    case disc

    nonisolated func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 10
        let transform = CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale)

        return units.applying(transform)
    }

    private nonisolated var units: Path {
        switch self {
        case .diamond:
            Self.polygon([(5, 0.3), (9.7, 5), (5, 9.7), (0.3, 5)])
        case .cross:
            Self.polygon([
                (1.9, 0.8), (5, 3.9), (8.1, 0.8), (9.2, 1.9), (6.1, 5), (9.2, 8.1),
                (8.1, 9.2), (5, 6.1), (1.9, 9.2), (0.8, 8.1), (3.9, 5), (0.8, 1.9),
            ])
        case .ring:
            Path { path in
                path.addPath(Self.round)
                path.addEllipse(in: CGRect(x: 2.2, y: 2.2, width: 5.6, height: 5.6))
            }
        case .halfDisc:
            Path { path in
                path.addPath(Self.round)
                // The right half is the hole: down the curve, back up the middle.
                path.move(to: CGPoint(x: 5, y: 2.2))
                path.addArc(
                    center: CGPoint(x: 5, y: 5),
                    radius: 2.8,
                    startAngle: .degrees(-90),
                    endAngle: .degrees(90),
                    clockwise: false
                )
                path.closeSubpath()
            }
        case .disc:
            Self.round
        }
    }

    private nonisolated static var round: Path {
        Path(ellipseIn: CGRect(x: 0.8, y: 0.8, width: 8.4, height: 8.4))
    }

    private nonisolated static func polygon(_ points: [(x: Double, y: Double)]) -> Path {
        Path { path in
            path.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
            path.closeSubpath()
        }
    }
}
