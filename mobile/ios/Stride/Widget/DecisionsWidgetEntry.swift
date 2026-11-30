import Foundation

/// One moment of the widget's timeline: when it was made and what it shows.
struct DecisionsWidgetEntry: Hashable, Sendable {
    let date: Date
    let content: DecisionsWidgetContent
}
