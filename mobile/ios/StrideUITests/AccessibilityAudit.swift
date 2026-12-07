import XCTest

extension XCUIApplication {
    /// Whether this run audits. `mix ios.test --audits` and CI's nightly full
    /// suite hand the runner `STRIDE_AUDITS=1`, through `xcodebuild`'s
    /// `TEST_RUNNER_` prefix. Without it `auditAccessibility` and
    /// `auditScrolling` audit nothing, a test that only audits skips, and
    /// every launch helper (`launchSignedIn`, `launchAtSignIn(stub:)`,
    /// `UpdateRequiredUITests.launch(locale:)`) starts the app with its
    /// animations off through `turnAnimationsOffUnlessAuditing()`, which
    /// takes most of the time out of a run of the whole scheme (W3012),
    /// unless a test keeps them for a race only they open
    /// (`launchSignedIn(keepingAnimations:)`, D492).
    static var runsAudits: Bool {
        ProcessInfo.processInfo.environment["STRIDE_AUDITS"] == "1"
    }

    /// Asks the app to launch with its animations off
    /// (`-StrideStubNoAnimations`) unless the run audits: an audit judges
    /// the screen as people see it, animations included. Call it after
    /// setting `launchArguments` and before `launch()` (W3012).
    func turnAnimationsOffUnlessAuditing() {
        guard !Self.runsAudits else { return }

        launchArguments.append("-StrideStubNoAnimations")
    }

    /// Runs every accessibility audit check, with the contrast check on its own
    /// and first. Some checks, Dynamic Type among them, change the text size
    /// and animate it back, which also scrolls a scrolled screen back to its
    /// top. A contrast check in the same call can then read text that is still
    /// moving and report it as failing, as it does on iOS 26 and 27, so it runs
    /// first, on the screen as the test left it. Use this instead of
    /// `performAccessibilityAudit()`; `issueHandler` works as it does there,
    /// returning true to ignore an issue. `skipping` leaves checks out, such
    /// as `.dynamicType` when a long screen at the largest text is audited a
    /// second time, where it resizes every element again and the audit can
    /// run out of time (W2796). It audits nothing unless the run audits
    /// (`runsAudits`).
    @MainActor
    func auditAccessibility(
        skipping skipped: XCUIAccessibilityAuditType = [],
        _ issueHandler: ((XCUIAccessibilityAuditIssue) throws -> Bool)? = nil
    ) throws {
        guard Self.runsAudits else { return }

        try auditAccessibility(skipping: skipped, retryingTimeout: true, issueHandler)
    }

    @MainActor
    private func auditAccessibility(
        skipping skipped: XCUIAccessibilityAuditType,
        retryingTimeout: Bool,
        _ issueHandler: ((XCUIAccessibilityAuditIssue) throws -> Bool)?
    ) throws {
        try audit(.contrast, retryingTimeout: retryingTimeout, issueHandler)
        try audit(.all.subtracting(.contrast).subtracting(skipped), retryingTimeout: retryingTimeout, issueHandler)
    }

    /// Scrolls the scroll view that holds the text `title` down a third of
    /// its height at a time, auditing after each step, until `end` shows
    /// wholly inside it, so every part is audited once wholly inside it and
    /// a contrast issue on text partly past its edges (`isPartlyOutside`)
    /// is ignored at each step (W2811). Each drag is slow and held before
    /// the lift, so it stops within a few points of the same place on every
    /// run (up to 10 on an iPad's form sheet), and a step whose audit runs
    /// out of time moves on (`auditMovingOn`), since the contrast audit
    /// never finishes at some stops (W2814). An audit that
    /// reports an issue on text the scroll view's edge cuts scrolls back to
    /// show that text, so after each audit the scroll view is dragged back
    /// to where the step stopped (`scroll(_:returning:to:)`). It stops when
    /// a step moves `end` less than a point, and after 40 steps, so a screen
    /// that never reaches `end` fails the test rather than running past the
    /// run's time limit; Settings in German at the largest text, 7,500
    /// points long, takes 26 on an iPhone 18 Pro. `skipping` leaves out by
    /// default the checks that resize text or judge text cut by an edge.
    /// Unless the run audits (`runsAudits`) it only steps down, in steps
    /// of 60% of the scroll view, and checks that `end` can be scrolled
    /// wholly into view, with no audit at a stop.
    @MainActor
    func auditScrolling(
        downTo end: XCUIElement,
        inScrollViewTitled title: String,
        skipping skipped: XCUIAccessibilityAuditType = [.dynamicType, .textClipped],
        ignoring ignored: @escaping (XCUIAccessibilityAuditIssue) -> Bool
    ) throws {
        let scrollView = scrollViews.containing(.staticText, identifier: title).firstMatch
        XCTAssertTrue(scrollView.exists, "no scroll view holds \(title)")
        var steps = 0
        while steps < 40, !scrollView.frame.contains(end.frame) {
            steps += 1
            let before = end.frame.minY
            // With no audit at each stop, a step can take 60% of the scroll
            // view, the most a drag may cover, rather than a third.
            drag(scrollView, to: Self.runsAudits ? 0.37 : 0.1)
            guard before - end.frame.minY >= 1 else { break }
            guard Self.runsAudits else { continue }

            let stop = try auditMovingOn(scrollView, end: end, skipping: skipped) { issue in
                ignored(issue) || issue.isPartlyOutside(scrollViewTitled: title)
            }
            scroll(scrollView, returning: end, to: stop)
        }
        XCTAssertTrue(
            scrollView.frame.contains(end.frame),
            "the end of the scroll view that holds \(title) cannot be scrolled wholly into view"
        )
    }

    /// Audits the scroll view where it stopped and returns where that was,
    /// `end`'s top. When the audit runs out of time (code -56), it drags on
    /// a tenth of the scroll view's height and audits there instead, up to
    /// three times, never again at the same place: on the iPad's Settings
    /// sheet (iOS 27.2) the contrast audit ran out of time at about one stop
    /// in thirty, on every try at that stop, and passed in half a second at
    /// stops a few points away. The stops that hang have nothing in common
    /// that the frames show: no text within two points of the screen's or
    /// the sheet's edges, and the same elements cut by the edges as at
    /// stops that pass. A move of a tenth keeps every step within two
    /// thirds of the scroll view of the last, so all of it is still audited
    /// (W2814).
    @MainActor
    private func auditMovingOn(
        _ scrollView: XCUIElement,
        end: XCUIElement,
        skipping skipped: XCUIAccessibilityAuditType,
        _ issueHandler: @escaping (XCUIAccessibilityAuditIssue) throws -> Bool
    ) throws -> CGFloat {
        var moves = 0
        while true {
            let stop = end.frame.minY
            do {
                try auditAccessibility(skipping: skipped, retryingTimeout: false, issueHandler)
                return stop
            } catch let error as NSError where error.isAuditTimeout && moves < 3 {
                moves += 1
                drag(scrollView, to: 0.6)
            }
        }
    }

    /// Drags `scrollView` until `end` is back at `stop` or above it. The
    /// audit scrolls back to show the text of an issue it reports where the
    /// scroll view's edge cuts it: on Capture's sheet in German at the
    /// largest text, every audit put the sheet back at its top to show the
    /// Board label (iPhone 18 Pro, iOS 27.2), so the steps never got past
    /// the first (W2814). The last drag is only as long as what is left, and
    /// a drag that moves `end` less than a point ends it.
    @MainActor
    private func scroll(_ scrollView: XCUIElement, returning end: XCUIElement, to stop: CGFloat) {
        var drags = 0
        while drags < 40, end.frame.minY - stop >= 1 {
            drags += 1
            let before = end.frame.minY
            drag(scrollView, to: max(0.37, 0.7 - (before - stop) / scrollView.frame.height))
            guard before - end.frame.minY >= 1 else { return }
        }
    }

    /// Drags `scrollView` up from 70% of its height to `end`, near its
    /// leading edge, clear of the switches and fields, slowly and held
    /// before the lift, so it stops where the drag ends rather than coasting
    /// on as a flick does (W2814).
    @MainActor
    private func drag(_ scrollView: XCUIElement, to end: CGFloat) {
        scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.7)).press(
            forDuration: 0.05,
            thenDragTo: scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: end)),
            withVelocity: .slow,
            thenHoldForDuration: 0.6
        )
    }

    /// One audit, run a second time when `retryingTimeout` and the first ran
    /// out of time (code -56), which reports nothing about the screen. A long
    /// screen at the largest text sometimes overran on one call or another
    /// (W2796); an issue the audit finds still fails at once. A stepped audit
    /// passes false and moves on instead, since there the same stop runs out
    /// of time on every try (`auditMovingOn`, W2814). Each issue not ignored is
    /// also printed with its element, since the failure itself names only
    /// the kind of issue, so a failing run says what failed without a
    /// second run to find it (W2800).
    @MainActor
    private func audit(
        _ types: XCUIAccessibilityAuditType,
        retryingTimeout: Bool,
        _ issueHandler: ((XCUIAccessibilityAuditIssue) throws -> Bool)?
    ) throws {
        let reporting: (XCUIAccessibilityAuditIssue) throws -> Bool = { issue in
            let ignored = try issueHandler?(issue) ?? false
            if !ignored { print(Self.describe(issue)) }
            return ignored
        }
        do {
            try performAccessibilityAudit(for: types, reporting)
        } catch let error as NSError where retryingTimeout && error.isAuditTimeout {
            try performAccessibilityAudit(for: types, reporting)
        }
    }

    /// One line naming an issue's element: its identifier, type, frame and
    /// label, and the tab bar's frame, to tell text near the bar from text
    /// under it (W2803). The label is the app's own text or fixture text,
    /// never a token.
    @MainActor
    private static func describe(_ issue: XCUIAccessibilityAuditIssue) -> String {
        guard let element = issue.element, element.exists else {
            return "AUDIT-ISSUE: \(issue.compactDescription) | no element"
        }
        let identifier = element.identifier.isEmpty ? "-" : element.identifier
        let tabBar = XCUIApplication().tabBars.firstMatch
        let bar = tabBar.exists ? "\(tabBar.frame)" : "none"
        return "AUDIT-ISSUE: \(issue.compactDescription) | id=\(identifier) | type=\(element.elementType.rawValue) "
            + "| frame=\(element.frame) | label=\(element.label) | tabBar=\(bar)"
    }
}

extension XCUIAccessibilityAuditIssue {
    /// A contrast issue on an element scrolled under the tab bar (or, on
    /// iOS 26, within `tabBarEdgeReach` above it), under the
    /// navigation bar, under a pinned bottom bar or past the screen's top or
    /// bottom edge (`isCutByScreenEdge`), where iOS fades the content on
    /// purpose: the element reaches under either bar or off the screen, or
    /// it is a Now card that cannot be hit because the bars cover it. The same
    /// element passes once it is scrolled into view. A review heading faded
    /// under the navigation bar failed this way at the largest text (W2796).
    @MainActor
    var isUnderBarsContrast: Bool {
        guard auditType == .contrast, let element, element.exists else { return false }

        let app = XCUIApplication()
        let frame = element.frame
        let tabBar = app.tabBars.firstMatch
        if isCutByScreenEdge || (tabBar.exists && frame.maxY > tabBar.frame.minY - Self.tabBarEdgeReach) { return true }
        // A review's files heading half under the review's pinned buttons
        // failed in dark (W2797). The bar's own buttons are still audited:
        // they are told apart by being inside the bar, not by their place,
        // since a heading half under it has its middle inside the bar too.
        if Self.pinnedBars.contains(where: { Self.isBehind(bar: $0, element: element, in: app) }) { return true }
        // Content reaching under a navigation bar, or scrolled wholly under
        // it, as a review's files heading was on an iPad at the largest text
        // (W2796); the bar's own title and buttons are its descendants and
        // are still audited.
        let bars = app.navigationBars.allElementsBoundByIndex
        // Scrolled past the topmost bar to under the status bar above it,
        // on screen and wholly in that strip: the Goal screen's first row,
        // W2763 at y 36 above a bar from y 62, failed on the iOS 27.2 iPhone
        // 18 Pro after a scroll to its end (W2809).
        if let barTop = bars.map(\.frame.minY).min(), barTop > 0, frame.minY >= 0, frame.maxY <= barTop {
            return true
        }
        let underNavigationBar = bars.contains { bar in
            guard bar.frame.intersects(frame) else { return false }
            guard bar.frame.contains(frame) else { return true }

            let sameLabel = NSPredicate(format: "label == %@", element.label)
            return !bar.descendants(matching: .any).matching(sameLabel).firstMatch.exists
        }
        if underNavigationBar { return true }
        guard !element.isHittable else { return false }

        return Self.lazyLists.contains { id in
            let list = app.otherElements[id]
            return list.exists && list.frame.intersects(frame)
        }
    }

    /// A contrast issue on an element the window's top or bottom edge cuts,
    /// where it is half drawn and faded under the status bar or the home
    /// indicator. The iPhone Duo's outer display has no tab bar along its
    /// bottom to cover the end of a screen (W2972): at 466 by 678 points the
    /// audit failed a Now card's Reply button, the Goals list's "1 wartet
    /// auf Sie", the read-only task's "Older comments are on the web" and the
    /// offline Settings sheet's last switch, each with its top a few points
    /// above the bottom edge and the rest below it, and the Request changes
    /// sheet's German largest text a review pill of the screen behind the
    /// sheet, all but its last ten points above the top edge. Text that ends
    /// in the strip the home indicator is drawn over counts too: the offline
    /// Settings sheet's "A target you own is at risk or missed its date"
    /// ended a point above the Duo's bottom edge with the indicator across
    /// its last line. Each is audited wholly on the screen once scrolled to,
    /// by the same test or another. The strip is excused only in a window
    /// the size of the Duo's outer display, the one window with no tab bar
    /// over it that the evidence comes from: on every other phone a tab bar
    /// or a pinned bar covers the strip, and text ending there is audited.
    @MainActor
    var isCutByScreenEdge: Bool {
        guard auditType == .contrast, let element, element.exists else { return false }

        let frame = element.frame
        let window = XCUIApplication().windows.firstMatch.frame
        let reach = window.size == Self.duoOuterDisplay ? Self.homeIndicatorReach : 0
        return frame.minY < window.minY || frame.maxY > window.maxY - reach
    }

    /// The height of the strip along a phone's bottom edge that the home
    /// indicator is drawn over, the bottom safe-area inset of a Face ID
    /// iPhone.
    static let homeIndicatorReach: CGFloat = 34

    /// The iPhone Duo's outer display in points, which does not turn: the
    /// only window whose home indicator strip `isCutByScreenEdge` excuses.
    static let duoOuterDisplay = CGSize(width: 466, height: 678)

    /// A contrast issue on a sheet's content scrolled past the sheet's edge.
    /// On an iPad a form sheet is shorter than the screen, and at the largest
    /// text the Request changes sheet's chip scrolled below it, where the
    /// audit judged it against the dimmed screen behind the sheet (W2800),
    /// as the notifications prompt's title did in German (W2811).
    /// Only on an iPad, and only an element of the sheet's own scroll view
    /// that the sheet does not wholly show is ignored; the test scrolls the
    /// sheet on to its last line and audits each part there, so no row past
    /// the edge goes unaudited.
    @MainActor
    var isPastSheetEdge: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }

        return Self.sheetTitles.contains { isPartlyOutside(scrollViewTitled: $0) }
    }

    /// A contrast issue on an element of the scroll view that holds the text
    /// `title`, where the scroll view does not wholly show it: scrolled past
    /// its top or bottom edge. Ignore it only in an audit that steps through
    /// the scroll view so each part is audited once wholly inside it, as
    /// `auditScrolling` does, where the iPhone's audit failed a
    /// sample card half past the prompt's top edge (W2811).
    @MainActor
    func isPartlyOutside(scrollViewTitled title: String) -> Bool {
        guard auditType == .contrast, let element, element.exists else { return false }

        let scrollView = XCUIApplication().scrollViews.containing(.staticText, identifier: title).firstMatch
        guard scrollView.exists, !scrollView.frame.contains(element.frame) else { return false }

        let sameLabel = NSPredicate(format: "label == %@", element.label)
        return scrollView.descendants(matching: .any).matching(sameLabel).firstMatch.exists
    }

    /// A contrast issue on the notifications prompt's content scrolled behind
    /// its pinned Turn on and Not now. On an iPad the form sheet is shorter
    /// than the screen, so the choices scroll under the answers, and the audit
    /// failed the quiet-hours label half behind them once the failed-save
    /// notice made the bar taller (W2811). Only the bar is checked, not the
    /// tab bar's reach that `isUnderBarsContrast` adds: on an iPhone the
    /// prompt's own buttons sit over the shell's tab bar, and they must still
    /// be audited.
    @MainActor
    var isUnderNotifyAnswers: Bool {
        guard auditType == .contrast, let element, element.exists else { return false }

        return Self.isBehind(bar: "notify-answers", element: element, in: XCUIApplication())
    }

    /// Whether `element` reaches behind the pinned bar `id` without being in
    /// it. Behind it, not below it: the review's buttons under a notice pinned
    /// above them are still audited. The bar's own buttons are told apart by
    /// being inside the bar, not by their place, since a heading half under it
    /// has its middle inside the bar too (W2797).
    @MainActor
    private static func isBehind(bar id: String, element: XCUIElement, in app: XCUIApplication) -> Bool {
        let bar = app.descendants(matching: .any)[id].firstMatch
        guard bar.exists else { return false }

        // A toast's shadow reaches above it over the content, which the
        // audit read as faded: "1 minor" just above the Approved toast
        // failed on the iOS 27.2 iPhone 18 Pro, on main too (W2801).
        let top = bar.frame.minY - (shadowedBars.contains(id) ? toastShadowReach : 0)
        let frame = element.frame
        guard frame.maxY > top, frame.minY < bar.frame.maxY else { return false }

        let sameLabel = NSPredicate(format: "label == %@", element.label)
        return !bar.descendants(matching: .any).matching(sameLabel).firstMatch.exists
    }

    /// The titles that name a form sheet's scroll view for `isPastSheetEdge`:
    /// the Request changes sheet's and the notifications prompt's, whose
    /// title ran past an iPad's form sheet at the largest German text (W2811).
    private static let sheetTitles = ["sheet-title", "notify-title"]

    /// On an iPad a form sheet leaves the screen behind it dimmed and out of
    /// VoiceOver's reach, and the audit reports that text as "potentially
    /// inaccessible text" with no element (W2790). Only that issue is
    /// ignored, and only on an iPad.
    @MainActor
    var isBehindFormSheet: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && auditType == .elementDetection && element == nil
    }

    /// A system dialog's glass shows the screen behind it blurred, out of
    /// VoiceOver's reach while the dialog shows. In dark, on the iPhone 18
    /// Pro, the audit took the blurred Settings rows behind the sign-out
    /// question for text with no accessibility element ("potentially
    /// inaccessible text", no element), though it passed the same question
    /// in light (W2819). Only for an audit made while a system dialog shows.
    @MainActor
    var isBehindSystemDialog: Bool {
        auditType == .elementDetection && element == nil
    }

    /// On an iPad at the largest text, scrolled to the end of a long Backlog,
    /// the card cut off at the top edge has left the lazy list, so its
    /// half-drawn text has no element, and the audit reports "potentially
    /// inaccessible text" with no element; from the top of the screen the
    /// same audit passes (W2804). Only that issue is ignored, and only on an
    /// iPad, where the phones never reported it.
    @MainActor
    var isLazyRowPastTopEdgeOnIPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && auditType == .elementDetection && element == nil
    }

    /// The bars of buttons pinned over the bottom of a scrolled screen, and
    /// the review's problem notice, Approved toast or Changes requested toast
    /// pinned above its bar, which on a phone covers the review text scrolled
    /// behind it (W2799, W2800), and the Boards promote bar (W2804).
    private static let pinnedBars = [
        "review-bottom-bar", "review-problem-notice", "review-approved-toast", "review-changes-toast", "diff-bottom-bar",
        "board-promote-bar",
    ]

    /// The pinned toasts drawn with a shadow, and how far above them it
    /// reaches: `DecisionToast`'s shadow radius, 12 points.
    private static let shadowedBars: Set<String> = ["review-approved-toast", "review-changes-toast"]
    private static let toastShadowReach: CGFloat = 12

    /// How far above the tab bar the iOS 26 audit misjudges text: it failed a
    /// Boards card's black-on-white title 28 points above the glass tab bar on
    /// the iOS 26.4 iPhone 17, on every run, while every iOS 27.2 device passed
    /// it and `SharedViewAccessibilityTests` holds ink on surface to 4.5:1
    /// (W2803). iOS 27 and the releases before 26 audit text right down to
    /// the bar.
    static var tabBarEdgeReach: CGFloat {
        guard #available(iOS 26, *) else { return 0 }
        guard #unavailable(iOS 27) else { return 0 }
        return 44
    }

    /// The lazy lists of cards: the Now cards, the Review queue's rows and
    /// the Boards column's cards.
    private static let lazyLists = ["now-cards", "review-rows", "board-cards"]

    /// A contrast issue on a segment's count, in the Now filter, the
    /// Boards column chips, the Agents switch or the Goals filter, which share
    /// `CountSegmentBar`. The count is
    /// `ink-3` on `surface-sunken`, which reaches 5:1, but on an iPad the
    /// audit judges the thin 11-point mono digit from a 7-by-16-point crop
    /// and fails it even in `ink-2`, about 9:1. Only a number inside a
    /// `now-filter`, `board-column`, `agents-side` or `goals-filter` segment is
    /// ignored, so
    /// the segment's label is still audited.
    @MainActor
    var isOnSegmentCount: Bool {
        guard auditType == .contrast, let element, element.exists else { return false }
        let label = element.label
        guard !label.isEmpty, label.allSatisfy(\.isNumber) else { return false }

        let frame = element.frame
        let segments = NSPredicate(format: "identifier IN %@", ["now-filter", "board-column", "agents-side", "goals-filter"])
        return XCUIApplication().buttons.matching(segments).allElementsBoundByIndex
            .contains { $0.frame.contains(frame) }
    }

    /// A contrast issue on the value in an after_goal attempt row. The value
    /// is `ink` on `surface`, which `SharedViewAccessibilityTests` holds to
    /// 4.5:1 in both themes, but on an iPad the audit judges a lone mono
    /// digit such as the exit code "1" from a tight crop and fails it, as it
    /// does the Now filter counts (W2794). Only an element inside an
    /// `attempt-row` is ignored.
    @MainActor
    var isOnAttemptRowValue: Bool {
        guard auditType == .contrast, let element, element.exists else { return false }

        let frame = element.frame
        return XCUIApplication().descendants(matching: .any).matching(identifier: "attempt-row").allElementsBoundByIndex
            .contains { $0.frame.contains(frame) }
    }

    /// A contrast issue on an iPad sidebar row's title (a tab's, a board's or
    /// Settings') or its Now count. A board's row is a button whose only text
    /// is the board's name, which merges into it, so the audit names the row
    /// itself (`sidebar-board`); the others keep their title's identifier. The titles are `ink` on the sidebar, or
    /// `stride-orange-ink` on `stride-orange-soft` when selected, and the
    /// count is `ink` on `surface`; `SharedViewAccessibilityTests` holds the
    /// token pairs to 4.5:1 in both themes. The audit still fails one title
    /// or another from run to run, on iOS 27 upright and on its side and on
    /// iOS 26 in dark, so only these texts are ignored, and the rest of the
    /// sidebar, its avatar too, is still audited.
    @MainActor
    var isOnSidebarRow: Bool {
        guard auditType == .contrast, let element, element.exists else { return false }

        return ["sidebar-tab-title", "sidebar-count", "sidebar-board", "sidebar-settings-title"]
            .contains(element.identifier)
    }

    /// A contrast issue on a decision card's identifier or age: 12-point mono
    /// `ink-3` on `surface`, which `SharedViewAccessibilityTests` holds to
    /// 4.5:1 in both themes. On an iPad the audit fails one short identifier,
    /// such as "D21", from run to run, as it does the filter counts. The
    /// card's other text is still audited.
    @MainActor
    var isOnCardMonoText: Bool {
        guard auditType == .contrast, let element, element.exists else { return false }

        return ["card-identifier", "card-age"].contains(element.identifier)
    }

    /// A contrast issue on the file screen's "flagged" pill: semibold
    /// footnote `st-blocked` on `st-blocked-soft`, which
    /// `SharedViewAccessibilityTests` holds to 4.5:1 in both themes (about
    /// 7:1 in dark). The audit failed it in dark on the iOS 27.2 iPad and
    /// on both iOS 26.4 simulators while the iOS 27.2 iPhone passed it
    /// (W2797). Only the pill is ignored; the rest of the header is still
    /// audited.
    @MainActor
    var isOnFlaggedPill: Bool {
        guard auditType == .contrast, let element, element.exists else { return false }

        return element.identifier == "diff-flagged"
    }

    /// A contrast issue on a line of a diff on an iPad. Each line is one
    /// element, and the audit judged a context line from a crop of its
    /// lone mono line number, "1" in `ink-3` on `surface`, on the iOS 27.2
    /// and 26.4 iPads in light and dark, as it does the Now filter counts
    /// (W2797). `SharedViewAccessibilityTests` holds every line number,
    /// text and highlight ink to 4.5:1 on each line's background in both
    /// themes, and the iPhones still audit the lines. Only on an iPad and
    /// only on a `diff-line`; the notes between the lines are still audited.
    @MainActor
    var isOnDiffLineOnIPad: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        guard auditType == .contrast, let element, element.exists else { return false }
        if element.identifier == "diff-line" { return true }

        let frame = element.frame
        return XCUIApplication().descendants(matching: .any).matching(identifier: "diff-line")
            .allElementsBoundByIndex.contains { $0.frame.contains(frame) }
    }

    /// A contrast issue on the file header's added and removed counts,
    /// "+3 −1", on an iPad: at the largest text below the accessibility
    /// sizes, in dark, the iOS 27.2 iPad (A16)'s audit failed a crop of the
    /// lone "−1", `st-blocked` on `bg`, which measures 8:1 there, and
    /// passed the same header at the default text (2026-12-04, W2819).
    /// `SharedViewAccessibilityTests` holds both counts' inks to 4.5:1 on
    /// `bg` in both themes, and the iPhones still audit them. The counts
    /// are one element whose two texts the audit still reaches, so the
    /// issue's element is the counts or lies inside them.
    @MainActor
    var isOnDiffCountsOnIPad: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        guard auditType == .contrast, let element, element.exists else { return false }
        if element.identifier == "diff-counts" { return true }

        let counts = XCUIApplication().descendants(matching: .any)["diff-counts"].firstMatch
        return counts.exists && counts.frame.contains(element.frame)
    }

    /// A contrast issue on a review file row's added or removed count,
    /// "+120 −4", on an iPad: at the default text, in light, the iOS 27.2
    /// iPad (A16)'s audit failed a crop of the lone "−4", `st-blocked` on
    /// `surface`, which the tokens give 7.8:1 there, in two `ReviewUITests`
    /// tests of one run, after passing the same rows in earlier runs
    /// (2026-12-04, W2819). `SharedViewAccessibilityTests` holds both
    /// counts' inks to 4.5:1 on `surface` in both themes, and the iPhones
    /// still audit them. The row is one element, and the issue's element
    /// is an unnamed node the run recorded no label for, so it is told by
    /// its place alone: inside a file row, in the row's trailing half, and
    /// no wider than a count; the row's path and flag, on its leading
    /// side, are still audited.
    @MainActor
    var isOnReviewFileCountOnIPad: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        guard auditType == .contrast, let element, element.exists else { return false }

        let frame = element.frame
        guard frame.width <= 80 else { return false }

        return XCUIApplication().descendants(matching: .any)
            .matching(NSPredicate(format: "identifier IN %@", ["review-file", "review-file-flagged"]))
            .allElementsBoundByIndex
            .contains { $0.frame.contains(frame) && frame.minX >= $0.frame.midX }
    }

    /// A contrast issue on the file's place, "1 of 14", in the iPad review
    /// workspace's file beside the spec: short mono text in `ink-3` on `bg`,
    /// which `SharedViewAccessibilityTests` holds to 4.5:1. The audit failed
    /// it in dark mode on the iOS 27.2 iPad, though its element screenshot
    /// measures 8.76:1, (173, 174, 177) on (12, 13, 15) (W2817). Only on an
    /// iPad, only `diff-position`, and only inside `review-workspace-diff`;
    /// the file screen's own `diff-position` is still audited.
    @MainActor
    var isOnWorkspaceFilePosition: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        guard auditType == .contrast, let element, element.exists, element.identifier == "diff-position" else {
            return false
        }

        let diff = XCUIApplication().descendants(matching: .any)["review-workspace-diff"].firstMatch
        return diff.exists && diff.frame.contains(element.frame)
    }

    /// A Dynamic Type issue on the iPad sidebar's Settings row, the last of
    /// the sidebar's lazy list: the audit's larger text pushes it out of the
    /// list, which lets go of it, as `isOnLazyCard` says of the cards. Lying
    /// down its avatar's "AE" sat at y 634.75 of an 820-point window on the
    /// iOS 27.2 iPad (A16) (W2817). Upright, since the rows stack their icon
    /// above their title at the accessibility sizes (D491), the same iPad's
    /// `--audits` run failed it in `ShellUITests`' tests of each tab and of
    /// the sidebar's rows, its "AE" at y 642 of the 1180-point window at the
    /// default size (W2974). Only on an iPad, whose runs proved it, only
    /// Dynamic Type and only inside `sidebar-settings`; the row's other
    /// checks still run, and the largest-text German test, with no larger
    /// text to push it out, audits its Dynamic Type too.
    @MainActor
    var isOnSidebarSettingsPushedOut: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        guard auditType == .dynamicType, let element, element.exists else { return false }

        let row = XCUIApplication().descendants(matching: .any)["sidebar-settings"].firstMatch
        return row.exists && row.frame.contains(element.frame)
    }

    /// The iPad review workspace's known issues, which every suite that
    /// opens a review on an iPad meets, since the workspace shows the file
    /// beside the spec and, lying down, the queue and the sidebar beside it:
    /// the file's place and lines, the queue rows after the first and the
    /// sidebar's Settings row (W2817). Each is scoped to the iPad, and the
    /// queue's to an iPad lying down, where the runs met them; a phone gets
    /// none of them.
    @MainActor
    var isKnownOnReviewWorkspace: Bool {
        isOnWorkspaceFilePosition || isOnDiffLineOnIPad || isOnLazyCardLyingDown || isOnSidebarSettingsPushedOut
    }

    /// `isOnAttemptRowValue`, on an iPad only, where the runs met it, as
    /// `NowUITests` and `AccessibilityAuditUITests` ignore it (W2794, W2819).
    @MainActor
    var isOnAttemptRowValueOnIPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && isOnAttemptRowValue
    }

    /// The known issues of a tab's card list, which the Boards tab and the
    /// Now tab share: the content under the bars, a segment's count, a
    /// card's short mono identifier and the iPad sidebar's rows (W2819
    /// review, W3029).
    @MainActor
    var isKnownOnCardLists: Bool {
        isUnderBarsContrast || isOnSegmentCount || isOnCardMonoText || isOnSidebarRow
    }

    /// The Boards tab's known issues, which `BoardsUITests` and
    /// `PromoteUITests` ignore: the card lists', and the Boards initials,
    /// label chips and goal card's done of total on an iPad (W2819 review,
    /// W3033).
    @MainActor
    var isKnownOnBoardsTab: Bool {
        isKnownOnCardLists || isOnBoardsSmallTextOnIPad
    }

    /// The Now tab's known issues, which `NowUITests` ignores: the card
    /// lists', and the iPad sidebar's Settings row the audit's larger text
    /// pushes out of the sidebar's lazy list (`isOnSidebarSettingsPushedOut`,
    /// W2819, W3029).
    @MainActor
    var isKnownOnNowTab: Bool {
        isKnownOnCardLists || isOnSidebarSettingsPushedOut
    }

    /// The tabs' known issues, which `ShellUITests` and
    /// `LocalisationUITests` ignore: the Boards tab's, which hold the
    /// other tabs' too, and the Agents tab's small status text on iOS 26
    /// (W2819).
    @MainActor
    var isKnownOnTabs: Bool {
        isKnownOnBoardsTab || isOnStatusTextMisjudgedOnIOS26
    }

    /// A sheet's known issues, which `SettingsUITests`,
    /// `RequestChangesUITests`, `AccessibilityAuditUITests`,
    /// `LocalisationUITests` and `StatusColumnsUITests` (through
    /// `isKnownOnTaskSheet`) ignore: the shell dimmed behind an iPad's form
    /// sheet, text past that sheet's edge, and text the screen's edge cuts
    /// (W2972, W2819).
    @MainActor
    var isKnownOnSheet: Bool {
        isKnownOnFormSheet || isCutByScreenEdge
    }

    /// An iPad form sheet's known issues, which `CaptureUITests` and
    /// `ShellUITests` ignore for the New task and Settings sheets they
    /// open: the shell dimmed behind the sheet and text past its edge
    /// (W2790, W2811, W3029).
    @MainActor
    var isKnownOnFormSheet: Bool {
        isBehindFormSheet || isPastSheetEdge
    }

    /// A Now card's View attempt sheet's known issues at the default text,
    /// which `NowUITests` and `AccessibilityAuditUITests` ignore: the shell
    /// dimmed behind an iPad's form sheet and the attempt rows' values on an
    /// iPad (W2794, W2819, W3029).
    @MainActor
    var isKnownOnAttemptSheet: Bool {
        isBehindFormSheet || isOnAttemptRowValueOnIPad
    }

    /// The notifications prompt's known issues, which `NotifyUITests`
    /// ignores: a form sheet's, and text scrolled behind the prompt's
    /// pinned Turn on and Not now (`isUnderNotifyAnswers`, W2804, W3029).
    @MainActor
    var isKnownOnNotifyPrompt: Bool {
        isKnownOnFormSheet || isUnderNotifyAnswers
    }

    /// The read-only task's known issues, which `TaskUITests`,
    /// `AccessibilityAuditUITests` and `StatusColumnsUITests` (the iPad's
    /// task sheet, through `isKnownOnTaskSheet`) ignore: the content under
    /// the bars, the short mono identifier and the iPad's sidebar rows
    /// (W2819, W3029).
    @MainActor
    var isKnownOnTaskScreen: Bool {
        isUnderBarsContrast || isOnCardMonoText || isOnSidebarRow
    }

    /// The iPad's task sheet over the goal at the largest text, which
    /// `StatusColumnsUITests` ignores: a sheet's known issues, the read-only
    /// task's, and a contrast issue on the task's text partly past the
    /// sheet's edge. The sheet's title and Close stand above its scroll
    /// view, so `isPastSheetEdge`, which finds a sheet's scroll view by its
    /// title, misses it: at the largest German text, in dark, the iPad
    /// (A16)'s audit failed the second acceptance criterion, cut by the
    /// sheet's bottom edge at about y 920 of the 1180-point window and judged
    /// against the goal's dimmed "FERTIG" heading behind it, #545655 on
    /// #050806, about 2.6:1 (W3029). The test steps through the sheet with
    /// `auditScrolling`, so every part is audited once wholly inside it.
    /// Only an iPad shows the task as a sheet, so only an iPad's issue past
    /// its edge is excused.
    @MainActor
    var isKnownOnTaskSheet: Bool {
        isKnownOnSheet || isKnownOnTaskScreen || isPastTaskSheetEdgeOnIPad
    }

    /// `isKnownOnTaskSheet`'s text of the task partly past the iPad's
    /// task sheet's edge.
    @MainActor
    private var isPastTaskSheetEdgeOnIPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && isPartlyOutside(scrollViewTitled: "task-name")
    }

    /// The Goal screen's known issues, which `GoalUITests` and
    /// `AccessibilityAuditUITests` ignore: the content under the bars, the
    /// iPad's sidebar rows, the list's Goals count beside the goal and the
    /// identifier line iOS 26 misjudges (W2819).
    @MainActor
    var isKnownOnGoalScreen: Bool {
        isKnownOnAgentsTab
    }

    /// The review screen's known issues where no bar is pinned over its
    /// content, as at the largest text: the content under the bars, a
    /// card's short mono text, the iPad's sidebar rows, the acceptance
    /// tile's mono count, a file row's count on an iPad, the elements iOS
    /// 26 misjudges and the iPad review workspace's (W2817). `ReviewUITests`
    /// and `ReviewWorkspaceUITests` ignore them (W2819 review).
    @MainActor
    var isKnownOnReviewScreenWithoutBar: Bool {
        isUnderBarsContrast || isOnCardMonoText || isOnSidebarRow || isOnCriteriaTile
            || isOnReviewFileCountOnIPad || isOnReviewContrastMisjudgedOnIOS26 || isKnownOnReviewWorkspace
    }

    /// The same, and text under the review's pinned bottom bar, which
    /// `ReviewUITests`, `LargeChangeUITests` and `RequestChangesUITests`
    /// ignore (W2819 review).
    @MainActor
    var isKnownOnReviewScreen: Bool {
        isKnownOnReviewScreenWithoutBar || isUnderReviewBottomBar
    }

    /// The known issues on the Agents tab's screens, which `AgentsUITests`,
    /// `TargetUITests` and `StatusColumnsUITests` ignore and the Goal screen
    /// shares: the content under the bars, the iPad's sidebar rows, a
    /// segment's count and the status text iOS 26 misjudges (W2819 review).
    @MainActor
    var isKnownOnAgentsTab: Bool {
        isKnownOnGoalsList || isOnStatusTextMisjudgedOnIOS26
    }

    /// The Goals list's known issues, which `GoalsUITests` ignores and the
    /// Agents tab's screens share: the content under the bars, a filter's
    /// count and the iPad's sidebar rows (W2803, W3029).
    @MainActor
    var isKnownOnGoalsList: Bool {
        isUnderBarsContrast || isOnSegmentCount || isOnSidebarRow
    }

    /// The file screen's known issues, which `DiffUITests` ignores: the
    /// content under the bars, the iPad's sidebar rows, the title that is
    /// the file's name, the flagged pill, on an iPad a line of the code and
    /// the header's counts, and the bar iOS 26 misjudges (W2799, W2819,
    /// W3029).
    @MainActor
    var isKnownOnFileScreen: Bool {
        isUnderBarsContrast || isOnSidebarRow || isFileNameTitle || isOnFlaggedPill
            || isOnDiffLineOnIPad || isOnDiffCountsOnIPad || isOnReviewContrastMisjudgedOnIOS26
    }

    /// The review's spec beside its file in the iPad workspace, which
    /// `ReviewWorkspaceUITests` ignores: the review screen's known issues
    /// with no bar pinned, and the file screen's title and flagged pill
    /// (W2817, W3029).
    @MainActor
    var isKnownOnSpecAndFile: Bool {
        isKnownOnReviewScreenWithoutBar || isFileNameTitle || isOnFlaggedPill
    }

    /// A Dynamic Type issue on a lazy list's later rows (`isOnLazyCard`) on
    /// an iPad lying down, where the review workspace shows its queue beside
    /// the spec and the audit's larger text pushes the last rows out of the
    /// queue's lazy list (W2817). Upright, and on a phone, they are audited.
    @MainActor
    var isOnLazyCardLyingDown: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }

        let window = XCUIApplication().windows.firstMatch.frame
        return window.width > window.height && isOnLazyCard
    }

    /// A contrast issue on the review screen's acceptance tile, whose
    /// criteria count, such as "2/2", is 12-point mono `st-done` on
    /// `st-done-soft`. `SharedViewAccessibilityTests` holds every verdict's
    /// ink on its fill to 4.5:1 in both themes, but on an iPad the audit
    /// judges the short count from a tight crop and fails it, as it does the
    /// Now filter counts (W2796). The other verdict tiles are still audited.
    @MainActor
    var isOnCriteriaTile: Bool {
        guard auditType == .contrast, let element, element.exists else { return false }

        let frame = element.frame
        return XCUIApplication().descendants(matching: .any).matching(identifier: "review-criteria-tile")
            .allElementsBoundByIndex.contains { $0.frame.contains(frame) }
    }

    /// A clipped-text or Dynamic Type issue on text in a review section that
    /// reaches under the review screen's bottom bar, which covers the end of
    /// the scrolled content on purpose, as the tab bar does. The audit grows
    /// the text, which pushes the rest of that section under the bar, and
    /// reports the text's frame at the normal size, so the section's frame is
    /// what is checked: "Tests and checks" sat above the bar and was still
    /// reported "may be clipped at larger Dynamic Type sizes". The last
    /// section above the bar counts too when the next one starts under it.
    /// Sections higher up, and the bar's own buttons, are still audited,
    /// and `ReviewUITests`' largest-text test audits the whole screen
    /// without this filter (W2796).
    @MainActor
    var isUnderReviewBottomBar: Bool {
        guard auditType == .textClipped || auditType == .dynamicType, let element, element.exists else { return false }

        let app = XCUIApplication()
        let bar = app.descendants(matching: .any)["review-bottom-bar"].firstMatch
        guard bar.exists else { return false }

        let frame = element.frame
        // The bar's own buttons sit inside it, so they are audited.
        if bar.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) { return false }
        let barTop = bar.frame.minY
        if frame.maxY > barTop { return true }
        return Self.reviewSections.indices.contains { index in
            let section = app.descendants(matching: .any)[Self.reviewSections[index]].firstMatch
            guard section.exists, section.frame.contains(frame) else { return false }
            if section.frame.maxY > barTop { return true }

            // The last section above the bar, which the audit's larger text
            // pushes under it: the next section already starts under the
            // bar. "Tests and checks" ended just above the bar on the iOS
            // 27.2 iPhone 18 Pro and failed there, on main too (W2801).
            guard index + 1 < Self.reviewSections.count else { return false }
            let next = app.descendants(matching: .any)[Self.reviewSections[index + 1]].firstMatch
            return next.exists && next.frame.minY >= barTop
        }
    }

    /// A contrast issue that the iOS 26 audit reports on the review screen's
    /// bar buttons, its header's agent and details line, its "Flagged
    /// first" line or a section's heading, or on the file screen's bar
    /// buttons. Their pairs (`ink` on `surface` and back for the
    /// buttons, each agent family's ink on its fill, `ink-2` on `surface`
    /// and on `bg`, `ink-3` on `surface` for a heading)
    /// are held to 4.5:1 in both themes by `SharedViewAccessibilityTests`,
    /// and iOS 27 passes them. iOS 26.4 failed them on every run, on a fresh
    /// launch too, once judging the Approve button from a crop of its lower
    /// edge (W2796). It failed the file screen's "Back to verdicts" on the
    /// iPhone and "What the agent says it did" just above the tab bar at the
    /// largest text in dark, on every run (W2797). Only on iOS 26 and only
    /// inside these elements; the rest of the screen is still audited.
    @MainActor
    var isOnReviewContrastMisjudgedOnIOS26: Bool {
        guard #available(iOS 26, *) else { return false }
        guard #unavailable(iOS 27) else { return false }
        guard auditType == .contrast, let element, element.exists else { return false }
        if element.identifier == "card-section-heading" { return true }

        let frame = element.frame
        return ["review-bottom-bar", "diff-bottom-bar", "review-details", "review-flagged-first"].contains { id in
            let container = XCUIApplication().descendants(matching: .any)[id].firstMatch
            return container.exists && container.frame.contains(frame)
        }
    }

    /// A contrast issue that the iOS 26 audit reports on the status screens'
    /// small text: the Goal screen's 12-point mono identifier line ("G88 ·
    /// Mobile"), its "Part of" line and a group's "2 archived" (all `ink-3`
    /// on `bg`), its agents' avatar initials ("CL", each family's ink on its
    /// fill), a goal card's mono identifier ("G88", `ink-3` on `surface`), an
    /// Agents section's and the Target screen's upper-case headings ("GOALS ·
    /// 1 OPEN", "GOALS", `ink-3` on `bg`), the Target screen's status pill
    /// ("At-risk") and a Targets tile's count ("1"), each status's ink on its
    /// soft colour. `SharedViewAccessibilityTests` holds each pair to 4.5:1
    /// in both themes, and the iOS 27.2 devices pass them. CI's iOS 26.5
    /// failed the identifier line on the iPhone 17 and the iPad and the
    /// Agents heading and the tile on the iPad, and this Mac's iOS 26.4 iPad
    /// failed the others, judging each from a tight crop, as it does the
    /// cards' mono identifiers. Only on iOS 26 and only these elements; the
    /// rest of each screen is still audited.
    @MainActor
    var isOnStatusTextMisjudgedOnIOS26: Bool {
        guard #available(iOS 26, *) else { return false }
        guard #unavailable(iOS 27) else { return false }
        guard auditType == .contrast, let element, element.exists else { return false }
        let misjudged = [
            "goal-identifier", "goal-part-of", "goal-archived", "agent-avatar-initials", "goal-card-identifier",
            "agents-section-heading", "target-goals-heading", "target-status",
        ]
        if misjudged.contains(element.identifier) { return true }

        let frame = element.frame
        return XCUIApplication().descendants(matching: .any).matching(identifier: "targets-tile")
            .allElementsBoundByIndex.contains { $0.frame.contains(frame) }
    }

    /// A clipped-text issue that the iOS 17 and 18 audit reports on a Now
    /// filter's label, which is in Geist, a variable font, at the medium
    /// weight. At the largest text in German it failed "Prüfungen" though the
    /// whole word showed with room to spare, and it still failed it with the
    /// segments' label and count stacked, with no line limit and no scale
    /// factor, and with the weight passed in the font; at the regular weight
    /// it passed, and iOS 26 and 27 pass it at the medium weight on the
    /// iPhones and the iPad (W2797). The iOS 27.2 iPhone Duo's outer display
    /// failed it too, with "Prüfungen 1" whole on its line of the stacked
    /// bar in the run's screenshot (W2972), so from iOS 26 it applies only in
    /// a window the outer display's size: an audit excuse stays scoped to the
    /// devices whose runs proved it. Only that issue and only that label; its
    /// count and the rest of the screen are still audited.
    @MainActor
    var isNowFilterLabelClipped: Bool {
        guard auditType == .textClipped, let element, element.exists else { return false }
        if #available(iOS 26, *), XCUIApplication().windows.firstMatch.frame.size != Self.duoOuterDisplay {
            return false
        }

        return element.identifier == "now-filter-label"
    }

    /// A contrast issue on an iPad on the Boards header's initials badge or
    /// a card's label chip. The badge is 12-point bold mono `st-done` on
    /// `st-done-soft` (6:1 in light, 9:1 in dark) and a chip is its colour's
    /// ink on its soft fill (at least 6.1:1 in both themes), which
    /// `SharedViewAccessibilityTests` holds to 4.5:1. The iOS 26.4 iPad's
    /// audit still failed the badge's "MO" from its 14-by-16-point crop and,
    /// in German at the largest text, the "billing" chip, while the iOS 27.2
    /// iPad and both iPhones passed them, as it misjudges the filter counts
    /// (W2803). A goal card's done of total (`board-goal-fraction`) is
    /// 12-point mono `stride-violet-ink` on `stride-violet-soft` (8.7:1 in
    /// light, 9:1 in dark); the iOS 27.2 iPad's audit failed its "2/7" in
    /// dark from a 21-by-16-point crop in three tests while the iPhone 18
    /// Pro passed it (W3033). Only on an iPad and only these three; the
    /// header's name and status, the goal's identifier and title and the
    /// card's other text are still audited.
    @MainActor
    var isOnBoardsSmallTextOnIPad: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        guard auditType == .contrast, let element, element.exists else { return false }

        return ["board-initials", "board-card-label", "board-goal-fraction"].contains(element.identifier)
    }

    /// A clipped-text issue on a Boards column chip's label, which is in the
    /// same medium-weight Geist as the Now filter's. At the largest text in
    /// German the iOS 27.2 iPad's audit failed "Überprüfung" as text that
    /// "may be clipped at larger Dynamic Type sizes", though the whole word
    /// showed at its full width. It still failed it with the label free to
    /// wrap, with the count stacked under it, with more vertical padding and
    /// at the regular weight (W2803). Only that issue and only that label;
    /// its count, its Dynamic Type check and the rest of the screen are
    /// still audited.
    @MainActor
    var isBoardColumnLabelClipped: Bool {
        guard auditType == .textClipped, let element, element.exists else { return false }

        return element.identifier == "board-column-label"
    }

    /// A clipped-text issue on a Goals filter's label, in the same
    /// medium-weight Geist. At the largest text in German the iPhone 18 Pro's
    /// audit failed "Keine Zielvorgabe" (311 by 50 points) as text that may
    /// clip, though the run's screenshot shows the whole label and its count
    /// on one line of the stacked bar, and it failed it the same with the
    /// label shrinking to fit and free to wrap (W2810). Only that issue and
    /// only that label; its count, its Dynamic Type check and the rest of the
    /// screen are still audited.
    @MainActor
    var isGoalsFilterLabelClipped: Bool {
        guard auditType == .textClipped, let element, element.exists else { return false }

        return element.identifier == "goals-filter-label"
    }

    /// A clipped-text issue on one of Sign in's three points
    /// (`sign-in-point`). Each one grows to its full height, so nothing in
    /// it can be cut off, yet the audit measures text a little wider than
    /// SwiftUI draws it and reports a point whose line fills the column as
    /// clipped. Every other issue, and clipped text anywhere else, still
    /// fails. Only `SignInUITests`' largest-text German test passes it:
    /// the default-text audits of Sign in pass without it (W3029).
    @MainActor
    var isOnSignInPoint: Bool {
        guard auditType == .textClipped, let element else { return false }

        return element.identifier == "sign-in-point"
    }

    /// A description issue on the file screen's title, which is the file's
    /// name as the server sends it, such as "greeting.ex". The audit calls a
    /// name with an extension "not human-readable" at the largest text, but
    /// it is the name the reviewer looks for, and the header's path under it
    /// is read as the name in its folder (W2797). Only the navigation bar's
    /// title is ignored, and only when `diff-path`'s reading names it.
    @MainActor
    var isFileNameTitle: Bool {
        guard auditType == .sufficientElementDescription, let element, element.exists else { return false }

        let app = XCUIApplication()
        let path = app.staticTexts["diff-path"].firstMatch
        guard path.exists, !element.label.isEmpty, path.label.contains(element.label) else { return false }

        return app.navigationBars.allElementsBoundByIndex.contains { $0.frame.contains(element.frame) }
    }

    /// The review screen's section cards.
    private static let reviewSections = ["review-summary", "review-verdicts", "review-checks", "review-files"]

    /// A Dynamic Type issue on a Now card or a Review queue row after the
    /// first. The audit makes the
    /// text larger, which pushes those cards out of the screen, and the lazy
    /// list then lets go of them, so the audit cannot find their text at the
    /// larger size. The same cards pass in an eager stack, and
    /// `ShellUITests`' largest-text German test audits them without this
    /// filter, since the audit has no larger size to try there. The first
    /// card stays on the screen, so it is still audited in full.
    @MainActor
    var isOnLazyCard: Bool {
        guard auditType == .dynamicType, let element, element.exists else { return false }

        let frame = element.frame
        return Self.lazyLists.contains { id in
            let list = XCUIApplication().otherElements[id]
            let first = list.children(matching: .any).firstMatch
            guard list.exists, first.exists else { return false }

            return list.frame.contains(frame) && frame.minY >= first.frame.maxY
        }
    }
}

extension NSError {
    /// Whether an accessibility audit ran out of time (code -56), which
    /// reports nothing about the screen.
    var isAuditTimeout: Bool {
        domain == "com.apple.xcode.xctest.accessibilityAudit" && code == -56
    }
}
