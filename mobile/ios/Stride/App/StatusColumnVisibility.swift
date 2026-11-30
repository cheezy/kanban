import SwiftUI

/// Which columns the iPad's Agents tab shows, between the window's shape
/// (`ShellLayout.statusColumns(for:)`) and what the split view reports.
///
/// Once the split view is set up it reports the columns it started with and
/// shows them. When the window changed shape while it was being set up, as
/// when an iPad turns as the app opens, that report is out of date and comes
/// after the new shape was applied, so the sidebar stayed hidden lying down.
/// The split view then shows what it reported, whatever the binding holds,
/// so the report is taken and the window's shape is applied again in the
/// next update (`needsShape`, `applyShape()`). Only a first report of the
/// columns it started with counts as out of date, so where an iOS sends no
/// such report the person's first tap of the sidebar button still stands,
/// as every later report does until the iPad turns again.
struct StatusColumnVisibility: Equatable {
    private var shown: NavigationSplitViewVisibility
    private var shape: NavigationSplitViewVisibility
    private let started: NavigationSplitViewVisibility
    private var setUp = false

    /// Whether the split view's first report was the columns it started
    /// with after the window changed shape, which `applyShape()` then shows.
    private(set) var needsShape = false

    init(shape: NavigationSplitViewVisibility) {
        shown = shape
        self.shape = shape
        started = shape
    }

    /// The columns shown. The split view binds to it and writes what it
    /// shows through it.
    var columns: NavigationSplitViewVisibility {
        get { shown }
        set {
            if !setUp { needsShape = newValue == started && newValue != shape }
            setUp = true
            shown = newValue
        }
    }

    /// The window took a new shape: show the columns it asks for.
    mutating func windowTook(_ newShape: NavigationSplitViewVisibility) {
        shape = newShape
        shown = newShape
    }

    /// Shows the window's shape again after an out-of-date first report.
    mutating func applyShape() {
        needsShape = false
        shown = shape
    }
}
