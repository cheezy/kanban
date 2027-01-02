import SwiftUI
import Testing

@testable import Stride
@testable import StrideKit

/// The suite CI runs on both devices for image tests.
@MainActor
@Suite(.serialized)
struct SnapshotTests {
    private static let storeURL = URL(string: "https://apps.apple.com/app/stride")!

    /// A device that is signed in and whose plan includes the app, so the root
    /// view shows what lies past the Sign in screen.
    private static func signedIn() -> SignInModel {
        SignInModel(services: nil, unlock: .faceID, phase: .signedIn(.unlocked))
    }

    /// A device signed in while the server has not said whether its plan
    /// includes the app, so the root view shows only the background. Unlike
    /// `.starting`, the phase stays put with no store to read.
    private static func checking() -> SignInModel {
        SignInModel(services: nil, unlock: .faceID, phase: .signedIn(.checking))
    }

    private static func root(_ update: AppUpdateState, _ signIn: SignInModel) -> RootView {
        RootView(update: update, signIn: signIn, router: AppRouter(api: nil))
    }

    private static func signInScreen(_ phase: SignInPhase = .signedOut(nil)) -> SignInView {
        SignInView(model: SignInModel(services: nil, unlock: .faceID, phase: phase))
    }

    @Test("the root view follows the light and dark appearance")
    func rootViewFollowsAppearance() throws {
        let view = Self.root(AppUpdateState(), Self.checking())
        let light = try Drawing(of: view, in: .light)
        let dark = try Drawing(of: view, in: .dark)

        #expect(light.darkest > 200)
        #expect(dark.lightest < 60)
    }

    /// Pins which way up `Drawing` draws. Without its flip the rows ran from
    /// the bottom of the window up, and a test that read the first drawn row
    /// as the top line still passed when the bottom line behaved the same
    /// (W2797).
    @Test("Drawing's rows run from the top of the window down")
    func drawingRunsTopDown() throws {
        let band = VStack(spacing: 0) {
            Color.white.frame(height: 10)
            Color.black.frame(height: 20)
            Color.white
        }
        .ignoresSafeArea()
        let drawing = try Drawing(of: band, width: 100, height: 200)

        #expect((9...11).contains(drawing.firstDrawnRow))
        #expect((28...30).contains(drawing.lastDrawnRow))
    }

    @Test("the root view shows the update screen when an update is required")
    func rootViewShowsUpdateScreen() throws {
        let required = try Drawing(of: Self.root(AppUpdateState(storeURL: Self.storeURL), Self.signedIn()))
        let screen = try Drawing(of: UpdateRequiredView(storeURL: Self.storeURL))
        let accepted = try Drawing(of: Self.root(AppUpdateState(), Self.checking()))

        #expect(required.pixels == screen.pixels)
        #expect(required.drawnRows > 50)
        #expect(accepted.drawnRows == 0)
    }

    @Test("once signed in, the root view shows the shell in light and dark")
    func rootViewShowsShell() throws {
        let view = Self.root(AppUpdateState(), Self.signedIn())
        let light = try Drawing(of: view, in: .light)
        let dark = try Drawing(of: view, in: .dark)
        let waiting = try Drawing(of: Self.root(AppUpdateState(), Self.checking()), in: .light)

        #expect(light.drawnRows > 50)
        #expect(light.pixels != waiting.pixels)
        #expect(light.darkest < 80)
        #expect(dark.lightest > 180)
        #expect(light.corner.allSatisfy { $0 > 200 })
        #expect(dark.corner.allSatisfy { $0 < 60 })
    }

    @Test("the update screen's text stands out in light and dark")
    func updateScreenAppearance() throws {
        let light = try Drawing(of: UpdateRequiredView(storeURL: Self.storeURL), in: .light)
        let dark = try Drawing(of: UpdateRequiredView(storeURL: Self.storeURL), in: .dark)

        #expect(light.corner == [255, 255, 255])
        #expect(light.darkest < 60)
        #expect(dark.corner == [0, 0, 0])
        #expect(dark.lightest > 200)
    }

    @Test("the update screen grows with the text size")
    func updateScreenTextSize() throws {
        let view = UpdateRequiredView(storeURL: Self.storeURL)
        let normal = try Drawing(of: view)
        let largest = try Drawing(of: view, textSize: .accessibilityExtraExtraExtraLarge)

        #expect(largest.drawnRows > normal.drawnRows * 2)
    }

    @Test("the update screen keeps a readable width on an iPad, and a wider one for large text")
    func updateScreenWidth() throws {
        let view = UpdateRequiredView(storeURL: Self.storeURL)
        let normal = try Drawing(of: view, width: 820, height: 1180)
        let largest = try Drawing(
            of: view, textSize: .accessibilityExtraExtraExtraLarge, width: 820, height: 1180
        )

        // The text and the link, without the 16 points of padding at each side.
        #expect((200...368).contains(normal.drawnWidth))
        #expect(largest.drawnWidth == 608)
    }

    @Test("the root view shows the Sign in screen until the device is signed in")
    func rootViewShowsSignIn() throws {
        let signedOut = SignInModel(services: nil, unlock: .faceID, phase: .signedOut(nil))
        let root = try Drawing(of: Self.root(AppUpdateState(), signedOut))
        let screen = try Drawing(of: Self.signInScreen())

        #expect(root.pixels == screen.pixels)
        #expect(root.drawnRows > 300)
    }

    @Test("the root view shows the update screen before the Sign in screen")
    func rootViewPutsUpdateFirst() throws {
        let signedOut = SignInModel(services: nil, unlock: .faceID, phase: .signedOut(nil))
        let root = try Drawing(of: Self.root(AppUpdateState(storeURL: Self.storeURL), signedOut))
        let screen = try Drawing(of: UpdateRequiredView(storeURL: Self.storeURL))

        #expect(root.pixels == screen.pixels)
    }

    @Test("the Sign in screen's text stands out in light and dark")
    func signInAppearance() throws {
        let light = try Drawing(of: Self.signInScreen(), in: .light)
        let dark = try Drawing(of: Self.signInScreen(), in: .dark)

        #expect(light.corner == [255, 255, 255])
        #expect(light.darkest < 60)
        #expect(dark.corner == [0, 0, 0])
        #expect(dark.lightest > 200)
    }

    @Test("the locked panel takes the place of the Sign in button")
    func lockedPanelReplacesButton() throws {
        let signedOut = try Drawing(of: Self.signInScreen())
        let locked = try Drawing(of: Self.signInScreen(.locked))
        let failed = try Drawing(of: Self.signInScreen(.signedOut(.network)))

        #expect(locked.pixels != signedOut.pixels)
        #expect(failed.pixels != signedOut.pixels)
    }

    @Test("the Sign in screen scrolls at the largest text size")
    func signInTextSize() throws {
        let normal = try Drawing(of: Self.signInScreen())
        let largest = try Drawing(of: Self.signInScreen(), textSize: .accessibilityExtraExtraExtraLarge)

        #expect(largest.drawnRows > normal.drawnRows)
    }

    @Test("the Sign in screen keeps a readable width on an iPad, and a wider one for large text")
    func signInWidth() throws {
        let normal = try Drawing(of: Self.signInScreen(), width: 1180, height: 820)
        let largest = try Drawing(
            of: Self.signInScreen(), textSize: .accessibilityExtraExtraExtraLarge, width: 1180, height: 820
        )

        // The column is 480 or 640 points wide, less 28 points of padding at each
        // side; the button's smoothed edges reach one point further on each.
        #expect(normal.drawnWidth >= 300)
        #expect(normal.drawnWidth <= 426, "drawn width \(normal.drawnWidth)")
        #expect(largest.drawnWidth > normal.drawnWidth)
        #expect(largest.drawnWidth <= 586, "drawn width \(largest.drawnWidth)")
    }

    /// A part of a screen, such as a review screen's tile or a Settings
    /// row, in a phone's column, at the top left of the drawing.
    private static func reviewPart(_ view: some View, textSize: UIContentSizeCategory, height: Int = 1600) throws -> Drawing {
        let column = view
            .padding(16)
            .frame(width: 390)
            .frame(maxHeight: .infinity, alignment: .top)
            // From the bitmap's top row, so a point such as (20, 30) is on
            // the part on every device, whatever its status bar's height.
            .ignoresSafeArea()

        return try Drawing(of: column, textSize: textSize, width: 390, height: height)
    }

    @Test("a verdict tile puts its name under its mark at the accessibility sizes")
    func verdictTileStacks() throws {
        let tile = ReviewVerdictTile(
            tile: ReviewTile(verdict: Verdict(section: .patterns, state: .failed), note: nil, criteria: nil)
        )
        let normal = try Self.reviewPart(tile, textSize: .large)
        let largest = try Self.reviewPart(tile, textSize: .accessibilityExtraExtraExtraLarge)

        // A point on the fill in the tile's left padding. Beside each other,
        // the cross and the name make one band of ink; at the largest text,
        // where a name beside them broke mid-word, they make two.
        #expect(normal.inkBands(x: 20, y: 30) == 1)
        #expect(largest.inkBands(x: 20, y: 40) == 2)
    }

    @Test("a file row gives a long path its own line at the accessibility sizes")
    func fileRowStacks() throws {
        let path = "mobile/ios/StrideTests/SignInViewModelTests.swift"
        let json = #"{"index": 0, "path": "\#(path)", "additions": 120, "deletions": 4, "truncated": false, "flagged": true}"#
        let file = try JSONDecoder().decode(Components.Schemas.ReviewFile.self, from: Data(json.utf8))
        let row = ReviewFileRowView(file: ReviewFileRow(file))
        let alone = Text(verbatim: path)
            .textStyle(.code)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        let largest = try Self.reviewPart(row, textSize: .accessibilityExtraExtraExtraLarge)
        let pathAlone = try Self.reviewPart(alone, textSize: .accessibilityExtraExtraExtraLarge)

        // With the flag above and the counts below, the row draws under
        // twice the path's rows of ink (237 to 132 on iOS 27); squeezed
        // between them, the path broke every few characters and the row
        // drew over three times as many (454).
        #expect(
            largest.drawnRows * 2 < pathAlone.drawnRows * 5,
            "row \(largest.drawnRows), path \(pathAlone.drawnRows)"
        )
    }

    @Test("a file row in a narrow spec column puts its path under a whole flag")
    func narrowFileRowStacks() throws {
        let path = "mobile/ios/Stride/Features/Review/ReviewFilesSection.swift"
        let json = #"{"index": 0, "path": "\#(path)", "additions": 120, "deletions": 4, "truncated": false, "flagged": true}"#
        let file = try JSONDecoder().decode(Components.Schemas.ReviewFile.self, from: Data(json.utf8))
        // About the iPhone Duo's inner display's spec column beside the queue
        // (256 points less the card's padding), at the default text size.
        let row = ReviewFileRowView(file: ReviewFileRow(file), stacks: true)
            .frame(width: 230, alignment: .leading)
        let pill = StatusPill(.reviewFlagged, tone: .blocked)
        let drawing = try Self.reviewPart(row, textSize: .large)
        let pillAlone = try Self.reviewPart(pill, textSize: .large)
        let fill = Self.rgb(of: .stBlockedSoft, in: .light)
        let isFill: ([UInt8]) -> Bool = { pixel in zip(pixel, fill).allSatisfy { abs(Int($0) - Int($1)) <= 6 } }

        // The flag is one pill as tall as one drawn alone, where squeezed
        // beside the path it broke into "flagge" and "d" (D490). Its own
        // letters leave a few rows with too little fill, so the gaps they
        // make are joined, as for a line of text.
        let pillRows = drawing.rows(where: isFill, atLeast: 20)
        let pillBands = Self.bands(pillRows)
        let alone = pillAlone.rows(where: isFill, atLeast: 20).count
        #expect(pillBands.count == 1, "pill bands \(pillBands)")
        #expect(abs(pillRows.count - alone) <= 2, "pill \(pillRows.count) rows, alone \(alone)")

        // The path's ink, the row's only near-black, starts under the pill.
        let lastPillRow = try #require(pillRows.last, "no pill drawn")
        let firstPathRow = try #require(drawing.rows(where: Self.isInk).first, "no path drawn")
        #expect(lastPillRow < firstPathRow, "the pill runs to row \(lastPillRow), the path starts at \(firstPathRow)")
    }

    // MARK: Now

    @Test("a View attempt row puts its value under its name at the accessibility sizes")
    func attemptRowStacks() throws {
        let row = HookAttemptRow(name: .nowAttemptExitCode, value: "1")
            .padding(16)
            .frame(width: 600)
            .frame(maxHeight: .infinity, alignment: .top)
        let normal = try Drawing(of: row, width: 600, height: 1200)
        let largest = try Drawing(of: row, textSize: .accessibilityExtraExtraExtraLarge, width: 600, height: 1200)

        // Side by side, the name and the value span the row less its padding;
        // stacked, the row is only as wide as its name.
        #expect(normal.drawnWidth > 500, "drawn width \(normal.drawnWidth)")
        #expect(largest.drawnWidth < 400, "drawn width \(largest.drawnWidth)")
    }

    @Test("offline, the Ready card says it needs a connection, as the other cards' buttons do")
    func readyCardOffline() async throws {
        let cards = try await DecisionFixtures.cards()
        let ready = try #require(cards.first { $0.kind == .readyEmpty })
        let online = try Self.reviewPart(ReadyEmptyCardView(card: ready, open: {}, isOffline: false), textSize: .large)
        let offline = try Self.reviewPart(ReadyEmptyCardView(card: ready, open: {}, isOffline: true), textSize: .large)

        // The footnote's line adds about 20 rows; a disabled row alone adds one.
        #expect(offline.drawnRows > online.drawnRows + 10, "offline \(offline.drawnRows), online \(online.drawnRows)")
    }

    @Test("the reply sheet's Cancel waits while the reply is on its way")
    func replyCancelWaitsWhileSending() async throws {
        let comment = Operations.CommentOnMyTask.id
        let gate = DispatchSemaphore(value: 0)
        let api = FixtureAPI(answering: { operation in
            if operation == comment { gate.wait() }
            return nil
        }).client
        let reply = ReplyModel(
            cardID: "released-9001", taskID: 9001, identifier: "W100", title: "Drop the old column",
            api: api, isOffline: { false }
        )
        reply.text = "Done."
        let idle = try Drawing(of: ReplySheet(reply: reply, send: {}))

        let sending = Task { await reply.send() }
        do {
            defer { gate.signal() }
            await waitUntil { reply.isSending }
            let waiting = try Drawing(of: ReplySheet(reply: reply, send: {}))

            // Cancel is the sheet's top line, so it starts at the first drawn
            // row. Disabled, its ink is lighter.
            try #require(idle.firstDrawnRow >= 0)
            let cancel = idle.firstDrawnRow..<idle.firstDrawnRow + 17
            #expect(
                Int(waiting.darkest(in: cancel)) > Int(idle.darkest(in: cancel)) + 40,
                "Cancel darkest \(idle.darkest(in: cancel)) idle, \(waiting.darkest(in: cancel)) sending"
            )
        }
        _ = await sending.value
    }

    /// With one file there is nothing to page to: Previous file and Next
    /// file draw off, with no more than a few edge pixels nearer ink than
    /// ink-3, and Back to verdicts draws as it does beside files to page
    /// through (W2819).
    @Test("the file bar's paging buttons draw off when there is one file", arguments: [UIUserInterfaceStyle.light, .dark])
    func fileBarPagingOff(style: UIUserInterfaceStyle) throws {
        let paging = try Drawing(of: DiffBottomBar(canPage: true, back: {}, previous: {}, next: {}), in: style, height: 200)
        let alone = try Drawing(of: DiffBottomBar(canPage: false, back: {}, previous: {}, next: {}), in: style, height: 200)
        let ink3 = Int(Self.rgb(of: .ink3, in: style)[1])
        let ink = Int(Self.rgb(of: .ink, in: style)[1])
        // Past the halfway mark from ink-3 to ink: darker in light, lighter
        // in dark. A few edge pixels may pass it where nothing is drawn in
        // ink, since an iPad draws edges up to about 11 off an ink (W2970).
        let halfway = (ink3 + ink) / 2
        let isPastInk3: ([UInt8]) -> Bool = { pixel in
            style == .dark ? Int(pixel[1]) > halfway : Int(pixel[1]) < halfway
        }
        let fewEdgePixels = 3
        // The bar is 390 points wide, with 16-point margins and 8 between
        // its buttons: Back to verdicts 16..<165, Previous file 173..<217 and
        // Next file 225..<374. Each is read 8 points inside its sides.
        let rows = 0..<200
        let counts = [24..<157, 181..<209, 233..<366].map { columns in
            (
                paging: paging.count(where: isPastInk3, in: rows, columns: columns),
                alone: alone.count(where: isPastInk3, in: rows, columns: columns)
            )
        }
        let back = try #require(counts.first)
        let previous = try #require(counts.dropFirst().first)
        let next = try #require(counts.last)

        #expect(back.paging >= 20, "Back to verdicts draws \(back.paging) pixels of ink")
        #expect(back.alone == back.paging, "Back to verdicts changes with one file: \(back.alone) against \(back.paging)")
        // The thin arrow alone drew 17 such pixels on the iPhone 18 Pro,
        // one pixel to a point, and more on the iPad.
        #expect(previous.paging >= 10, "Previous file's arrow draws \(previous.paging) pixels of ink")
        #expect(previous.alone <= fewEdgePixels, "Previous file stays on with one file: \(previous.alone) pixels of ink")
        // Next file is filled with ink while it can page.
        #expect(next.paging >= 1000, "Next file draws \(next.paging) pixels of ink")
        #expect(next.alone <= fewEdgePixels, "Next file stays on with one file: \(next.alone) pixels of ink")
    }

    /// In a window narrower than a phone, such as an iPad's 320-point one,
    /// the pinned file bar stacks its three buttons, each on its own line,
    /// so no word has to break: the bar is over twice as tall as side by
    /// side (W2819).
    @Test("the file bar stacks its buttons in a window narrower than a phone")
    func fileBarStacksWhenNarrow() throws {
        let bar = DiffBottomBar(canPage: true, back: {}, previous: {}, next: {})
        let wide = try Drawing(of: bar, width: 390, height: 400)
        let narrow = try Drawing(of: bar, width: 320, height: 400)
        try #require(wide.firstDrawnRow >= 0 && narrow.firstDrawnRow >= 0)

        let wideHeight = wide.lastDrawnRow - wide.firstDrawnRow
        let narrowHeight = narrow.lastDrawnRow - narrow.firstDrawnRow
        // Three 44-point buttons and two 8-point gaps against one button.
        #expect(wideHeight < 100, "the bar is \(wideHeight) points tall at a phone's width")
        #expect(narrowHeight >= wideHeight + 90, "the narrow bar is \(narrowHeight) points tall against \(wideHeight)")

        // Stacked, Previous file shows its words beside its arrow: its line,
        // the 44 points 8 above Next file's filled one, draws several times
        // the ink the arrow alone draws in the bar side by side (columns
        // 181..<209, as `fileBarPagingOff` reads them).
        let ink3 = Int(Self.rgb(of: .ink3, in: .light)[1])
        let ink = Int(Self.rgb(of: .ink, in: .light)[1])
        let isPastInk3: ([UInt8]) -> Bool = { Int($0[1]) < (ink3 + ink) / 2 }
        let arrow = wide.count(where: isPastInk3, in: 0..<400, columns: 181..<209)
        let nextTop = try #require(narrow.rows(where: isPastInk3, atLeast: 100).first)
        let words = narrow.count(where: isPastInk3, in: (nextTop - 52)..<(nextTop - 8), columns: 24..<296)
        #expect(arrow >= 10, "Previous file's arrow draws \(arrow) pixels of ink side by side")
        #expect(words >= arrow * 4, "stacked, Previous file draws \(words) pixels of ink against \(arrow) for its arrow alone")
    }

    /// At the narrowest bar that stays side by side and the largest text
    /// below the accessibility sizes, the larger text takes and the three
    /// buttons stay side by side, in English and in Spanish, whose words
    /// are the widest. Whether each word fits its button, so that none
    /// breaks in its middle, is not read from the drawing: a word broken a
    /// letter short can leave the bar as tall. `DiffBarLayoutTests`
    /// measures the words (W2819 skill review).
    @Test("the file bar stays side by side at its narrowest at the largest pinned text")
    func fileBarStaysSideBySideAtItsNarrowest() throws {
        let bar = DiffBottomBar(canPage: true, back: {}, previous: {}, next: {})
        let width = Int(DiffBarLayout.sideBySideWidth)
        let english = try Drawing(of: bar, textSize: .extraExtraExtraLarge, width: width, height: 400)
        let spanish = try Drawing(
            of: bar.environment(\.locale, Locale(identifier: "es")),
            textSize: .extraExtraExtraLarge,
            width: width,
            height: 400
        )
        let atDefault = try Drawing(of: bar, width: width, height: 400)
        try #require(english.firstDrawnRow >= 0 && spanish.firstDrawnRow >= 0 && atDefault.firstDrawnRow >= 0)

        let englishHeight = english.lastDrawnRow - english.firstDrawnRow
        let spanishHeight = spanish.lastDrawnRow - spanish.firstDrawnRow
        let defaultHeight = atDefault.lastDrawnRow - atDefault.firstDrawnRow
        // The larger text took and wrapped: two lines stand taller than the
        // default text's one, and the three buttons are still side by side.
        #expect(englishHeight > defaultHeight + 10, "the bar is \(englishHeight) points tall at xxxLarge against \(defaultHeight)")
        #expect(englishHeight < 100, "the bar is \(englishHeight) points tall at \(width) points wide: it stacked")
        #expect(spanishHeight > defaultHeight + 10, "the Spanish bar is \(spanishHeight) points tall at xxxLarge against \(defaultHeight)")
        #expect(spanishHeight < 100, "the Spanish bar is \(spanishHeight) points tall at \(width) points wide: it stacked")
    }

    /// At the largest text in German the bar at the end of the diff stacks
    /// its three buttons, with the diff's 16-point margins, in an iPad's
    /// narrowest window and in a phone's, and stays inside the window.
    /// Whether each word fits its button is measured, not read
    /// from the drawing: `DiffBarLayoutTests.wordsFitStackedAtTheLargestText`
    /// lays out every word of the three buttons, chevrons included, in the
    /// narrowest window (W3029). The English bar drawn beside it shows the
    /// German words reached the drawing: the two draw different ink.
    @Test("the file bar stacks in German at the largest text", arguments: [320, 390])
    func fileBarStacksInGermanAtTheLargestText(width: Int) throws {
        let bar = DiffBottomBar(canPage: true, inline: true, back: {}, previous: {}, next: {})
            .padding(.horizontal, 16)
        let german = try Drawing(
            of: bar.environment(\.locale, Locale(identifier: "de")),
            textSize: .accessibilityExtraExtraExtraLarge,
            width: width,
            height: 1200
        )
        let english = try Drawing(
            of: bar.environment(\.locale, Locale(identifier: "en")),
            textSize: .accessibilityExtraExtraExtraLarge,
            width: width,
            height: 1200
        )
        let atDefault = try Drawing(
            of: DiffBottomBar(canPage: true, inline: true, back: {}, previous: {}, next: {}).padding(.horizontal, 16),
            width: width,
            height: 1200
        )
        try #require(german.firstDrawnRow >= 0 && atDefault.firstDrawnRow >= 0)

        let germanHeight = german.lastDrawnRow - german.firstDrawnRow
        let defaultHeight = atDefault.lastDrawnRow - atDefault.firstDrawnRow
        // Three buttons and two 8-point gaps at the default text already;
        // the largest text makes each button taller still.
        #expect(defaultHeight >= 3 * 44 + 2 * 8 - 2, "the default bar is \(defaultHeight) points tall: it did not stack")
        #expect(germanHeight > defaultHeight * 2, "the German bar is \(germanHeight) points tall against \(defaultHeight)")
        #expect(german.lastDrawnRow < 1190, "the German bar ran to the window's end, \(german.lastDrawnRow)")
        let germanInk = german.count(where: Self.isInk, in: 0..<german.height, columns: 0..<german.width)
        let englishInk = english.count(where: Self.isInk, in: 0..<english.height, columns: 0..<english.width)
        #expect(germanInk != englishInk, "the German bar draws the English bar's ink, \(germanInk) pixels")
    }

    /// Orange or orange ink, which only a switch's track, a mode's check or
    /// Turn on notifications' title draws in the Settings rows below.
    private static func isWarm(_ pixel: [UInt8]) -> Bool {
        Int(pixel[0]) - Int(pixel[2]) > 100
    }

    /// The near-black ink of a row's title.
    private static func isInk(_ pixel: [UInt8]) -> Bool {
        pixel.allSatisfy { $0 < 90 }
    }

    @Test("a Settings switch goes under its text at the accessibility sizes")
    func settingsSwitchStacks() throws {
        let row = SettingsSwitchRow(
            title: "Aufgabe zurückgegeben",
            detail: nil,
            dot: nil,
            isOn: .constant(true),
            identifier: "settings-switch"
        )
        let normal = try Self.reviewPart(row, textSize: .large)
        let largest = try Self.reviewPart(row, textSize: .accessibilityExtraExtraExtraLarge)
        let normalTitle = try #require(normal.rows(where: Self.isInk).last)
        let normalSwitch = try #require(normal.rows(where: Self.isWarm).first)
        let largestTitle = try #require(largest.rows(where: Self.isInk).last)
        let largestSwitch = try #require(largest.rows(where: Self.isWarm).first)

        // Beside the text, the track starts above the title's last row; at
        // the largest text, where "zurückgegeben" broke mid-word beside it,
        // it starts below.
        #expect(normalSwitch < normalTitle)
        #expect(largestSwitch > largestTitle, "switch from row \(largestSwitch), title to row \(largestTitle)")
    }

    @Test("a Settings switch's dot goes above its text at the accessibility sizes")
    func settingsSwitchDotStacks() throws {
        // Off, so the track is grey and the dot is the only warm ink.
        let row = SettingsSwitchRow(
            title: "Aufgabe zurückgegeben",
            detail: nil,
            dot: .stDoing,
            isOn: .constant(false),
            identifier: "settings-switch"
        )
        let normal = try Self.reviewPart(row, textSize: .large)
        let largest = try Self.reviewPart(row, textSize: .accessibilityExtraExtraExtraLarge)
        let normalTitle = try #require(normal.rows(where: Self.isInk).first)
        let normalDot = try #require(normal.rows(where: Self.isWarm).last)
        let largestTitle = try #require(largest.rows(where: Self.isInk).first)
        let largestDot = try #require(largest.rows(where: Self.isWarm).last)

        // Beside the text, the dot sits on the title's first line and ends
        // below its top; at the largest text, where "zurückgegeben" broke
        // mid-word beside it on the iPhone Duo's outer display, it ends
        // above the title (W2972).
        #expect(normalDot > normalTitle)
        #expect(largestDot < largestTitle, "dot to row \(largestDot), title from row \(largestTitle)")
    }

    @Test("the German rows wrap at the largest text size", arguments: [PushEvent.agentHookFailed, .agentSilent])
    func germanAgentRowsWrap(event: PushEvent) throws {
        let german = Locale(identifier: "de")
        func row(detail: String?) -> some View {
            SettingsSwitchRow(
                title: event.title.resolved(in: german),
                detail: detail,
                dot: nil,
                isOn: .constant(false),
                identifier: "settings-switch"
            )
            .environment(\.locale, german)
        }
        let ink3 = Self.rgb(of: .ink3, in: .light).reduce(0) { $0 + Int($1) }
        // Darker than halfway from ink-3 to the white behind it, which the
        // turned-off switch's grey track is not.
        let isText = { (pixel: [UInt8]) in pixel.reduce(0) { $0 + Int($1) } < (ink3 + 765) / 2 }

        let normal = try Self.reviewPart(row(detail: nil), textSize: .large)
        let title = try Self.reviewPart(row(detail: nil), textSize: .accessibilityExtraExtraExtraLarge)
        let whole = try Self.reviewPart(
            row(detail: event.detail.resolved(in: german)),
            textSize: .accessibilityExtraExtraExtraLarge
        )
        let titleLines = Self.bands(title.rows(where: isText)).count
        let wholeLines = Self.bands(whole.rows(where: isText)).count
        #expect(Self.bands(normal.rows(where: isText)).count == 1)
        #expect(titleLines == 2, "the title is on \(titleLines) lines")
        #expect(wholeLines >= titleLines + 4, "the detail is on \(wholeLines - titleLines) lines")

        // The row's text starts 32 points in and ends 32 points before the
        // edge, so no line runs past the row.
        let columns = whole.columns(where: isText)
        let first = try #require(columns.first)
        let last = try #require(columns.last)
        #expect(first >= 30 && last < 360, "the text runs from column \(first) to \(last)")
    }

    @Test("a chosen Settings mode puts its check above its text at the accessibility sizes")
    func settingsModeStacks() throws {
        let row = SettingsModeRow(
            title: "Benutzerdefiniert",
            detail: "Ihre Schalter unten folgen keiner Voreinstellung",
            isSelected: true,
            choose: nil
        )
        let normal = try Self.reviewPart(row, textSize: .large)
        let largest = try Self.reviewPart(row, textSize: .accessibilityExtraExtraExtraLarge)
        let normalTitle = try #require(normal.rows(where: Self.isInk).first)
        let normalCheck = try #require(normal.rows(where: Self.isWarm).last)
        let largestTitle = try #require(largest.rows(where: Self.isInk).first)
        let largestCheck = try #require(largest.rows(where: Self.isWarm).last)

        // Beside the text, the check ends below the title's first row; at
        // the largest text, where "Benutzerdefiniert" broke mid-word beside
        // it, it ends above.
        #expect(normalCheck > normalTitle)
        #expect(largestCheck < largestTitle, "check to row \(largestCheck), title from row \(largestTitle)")
    }

    @Test("a sidebar row puts its icon above its title at the accessibility sizes")
    func sidebarRowStacks() throws {
        // As wide as the iPhone Duo's inner display's sidebar, where German
        // "Jetzt" broke mid-word beside its icon at the largest text (D491).
        let row = SidebarRowView(row: .tab(.now, count: 0, isSelected: false), open: { _ in })
            .frame(width: 235, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let normal = try Self.reviewPart(row, textSize: .large)
        let largest = try Self.reviewPart(row, textSize: .accessibilityExtraExtraExtraLarge)

        // The tray's outline runs unbroken across its width, so a gap of
        // more than 5 columns in the first band of ink is the one between
        // the icon and a title beside it.
        let titleBeside = { (drawing: Drawing) throws -> Bool in
            let band = try #require(Self.bands(drawing.rows(where: Self.isInk), joiningGapsUpTo: 2).first)
            let inked = drawing.columns(where: Self.isInk, in: band)
            return zip(inked, inked.dropFirst()).contains { $1 - $0 > 5 }
        }
        #expect(try titleBeside(normal))
        #expect(try titleBeside(largest) == false, "the title shares the icon's rows at the largest text")
        #expect(Self.bands(largest.rows(where: Self.isInk), joiningGapsUpTo: 2).count >= 2)
    }

    @Test("a Settings row's title breaks a word too wide for it with a hyphen")
    func settingsTitleHyphenates() throws {
        // Narrower than the word at the largest text, as the iPhone Duo's
        // outer display left "Benutzerdefiniert" (W2972). Without the soft
        // hyphens the line runs out mid-word and ends in a letter; with them
        // it breaks at a syllable and ends in a hyphen, a bar far shorter
        // than any letter's stem.
        let text = SettingsRowText(title: "Benutzerdefiniert", detail: nil)
            .frame(width: 270, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(text, textSize: .accessibilityExtraExtraExtraLarge)
        let lines = Self.bands(drawing.rows(where: Self.isInk))

        #expect(lines.count == 2, "lines \(lines)")
        try Self.expectFirstLineEndsInAHyphen(drawing, where: Self.isInk)
    }

    @Test("Turn on notifications breaks its German word with a hyphen and keeps its orange")
    func settingsActionHyphenates() throws {
        // "Benachrichtigungen" is wider than a phone's row at the largest
        // text, and wider still in the row's semibold.
        let row = SettingsActionRow(title: .notifyTurnOn, identifier: "row") {}
            .frame(width: 358, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(row, textSize: .accessibilityExtraExtraExtraLarge)

        // The helper checks that the word broke onto a second line.
        try Self.expectFirstLineEndsInAHyphen(drawing, where: Self.isWarm)
    }

    @Test("Turn on notifications turns from orange to grey while it is off")
    func settingsActionOffIsGrey() throws {
        let row = SettingsActionRow(title: .notifyTurnOn, identifier: "row") {}
        let on = try Self.reviewPart(row, textSize: .large)
        let off = try Self.reviewPart(row.disabled(true), textSize: .large)

        #expect(on.rows(where: Self.isWarm).isEmpty == false, "no orange while it is on")
        #expect(off.rows(where: Self.isWarm).isEmpty, "still orange while it is off")
        #expect(off.drawnRows > 0, "nothing drawn while it is off")
    }

    @Test("a review check row's name breaks a word too wide for it with a hyphen")
    func checkRowNameHyphenates() throws {
        // "Sicherheitsprüfung" broke mid-word with no hyphen on the iPhone
        // Duo's outer display at the largest text (D489). Stacked there, the
        // name has the row's width to itself and still overruns it.
        let row = ReviewResultRow(label: .reviewSecurity) { Text(verbatim: "") }
            .frame(width: 270, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(row, textSize: .accessibilityExtraExtraExtraLarge)

        try Self.expectFirstLineEndsInAHyphen(drawing, where: Self.isInk)
    }

    @Test("a notification sample's title breaks a word too wide for it with a hyphen")
    func notifySampleTitleHyphenates() throws {
        // "Überprüfung" broke mid-word with no hyphen in the prompt's samples
        // on the iPhone Duo's outer display at the largest text (D489). Not
        // the newest, so no "now" sits after the title.
        let sample = NotifySample(id: 0, title: .notifySampleReview(identifier: "W2701"), body: nil, isNewest: false)
        let stack = NotifySampleStack(samples: [sample])
            .frame(width: 300, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(stack, textSize: .accessibilityExtraExtraExtraLarge)
        let lines = Self.bands(drawing.rows(where: Self.isInk))

        #expect(lines.count >= 2, "lines \(lines)")
        let hyphenated = try lines.dropLast().filter { try Self.endsInAHyphen(drawing, line: $0, where: Self.isInk) }
        #expect(hyphenated.isEmpty == false, "no line ends in a hyphen: \(lines)")
    }

    @Test("a card section's heading breaks a word too wide for it with a hyphen")
    func cardHeadingHyphenates() throws {
        // "AKZEPTANZKRITERIEN" broke mid-word on the iPhone Duo's outer
        // display at the largest text (W2972).
        let section = CardSection(title: .taskCriteria, identifier: "task-criteria") { EmptyView() }
            .frame(width: 270, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(section, textSize: .accessibilityExtraExtraExtraLarge)

        try Self.expectFirstLineEndsInAHyphen(drawing, where: Self.isHeadingInk)
    }

    @Test("a verdict tile's name breaks a word too wide for it with a hyphen")
    func verdictTileHyphenates() throws {
        // "Acceptance" broke mid-word in a half-open iPhone Duo's narrow
        // tile at the normal text size (W2972).
        let tile = ReviewVerdictTile(
            tile: ReviewTile(verdict: Verdict(section: .acceptanceCriteria, state: .passed), note: nil, criteria: nil)
        )
        .frame(width: 115, alignment: .leading)
        .environment(\.locale, Locale(identifier: "en"))
        let drawing = try Self.reviewPart(tile, textSize: .large)
        // The mark sits centred across the name's two lines and would join
        // them into one, so read only the name's columns, which start after
        // the first gap wider than a letter's: the drawing is at one pixel a
        // point, the mark is 8 points from the name, letters 1 or 2 apart.
        let inked = drawing.columns(where: Self.isTileInk)
        let nameStart = try #require(zip(inked, inked.dropFirst()).first { $1 - $0 > 5 }?.1)

        // At the normal text size a p's tail ends about 4 rows above the next
        // line's t, and "Acceptance" has no i whose dot needs a wider gap.
        try Self.expectFirstLineEndsInAHyphen(drawing, where: Self.isTileInk, inColumns: nameStart..<drawing.width, lineGap: 2)
    }

    @Test("a signal light breaks a German word too wide for its pill with a hyphen")
    func signalLightHyphenates() throws {
        let light = AgentSignal.failed
        let pill = StatusPill(light.label, tone: light.tone, shape: light.shape, hyphenates: true)
            .frame(width: 290, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(pill, textSize: .accessibilityExtraExtraExtraLarge)
        let ink = Self.rgb(of: light.tone.ink, in: .light)
        let isWordInk = { (pixel: [UInt8]) in zip(pixel, ink).allSatisfy { abs(Int($0) - Int($1)) < 60 } }
        // The cross is centred across the two lines, so read the word alone,
        // which starts after the first gap wider than a letter's.
        let inked = drawing.columns(where: isWordInk)
        let wordStart = try #require(zip(inked, inked.dropFirst()).first { $1 - $0 > 8 }?.1)

        try Self.expectFirstLineEndsInAHyphen(drawing, where: isWordInk, inColumns: wordStart..<drawing.width)
    }

    @Test("a step's chip breaks a German word too wide for it with a hyphen")
    func stepChipHyphenates() throws {
        // "Implementiert" alone is 244 points wide.
        let chip = AgentStepChip.step(.implementation, since: nil)
        let view = AgentStepChipView(chip: chip, now: Self.stepStart)
            .frame(width: 200, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(view, textSize: .accessibilityExtraExtraExtraLarge)
        let ink = Self.rgb(of: try #require(chip.tone).ink, in: .light)

        try Self.expectFirstLineEndsInAHyphen(drawing) { pixel in
            zip(pixel, ink).allSatisfy { abs(Int($0) - Int($1)) < 60 }
        }
    }

    @Test(
        "the German chip wraps and keeps the minutes, and the Japanese chip is not cut, at the largest text",
        arguments: [
            ("de", AgentStepChip.step(.implementation, since: stepStart)),
            ("ja", .step(.implementation, since: stepStart)),
            ("de", .named("price_rule_regression_suite", since: stepStart)),
            ("de", .hookFailed("after_doing")),
        ]
    )
    func stepChipIsWhole(locale: String, chip: AgentStepChip) throws {
        let ink = Self.rgb(of: try #require(chip.tone).ink, in: .light)
        let isText = { (pixel: [UInt8]) in zip(pixel, ink).allSatisfy { abs(Int($0) - Int($1)) < 60 } }
        func inked(width: Double) throws -> (lines: Int, pixels: Int) {
            let view = AgentStepChipView(chip: chip, now: Self.stepStart.addingTimeInterval(75 * 60))
                .frame(width: width, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .top)
                .environment(\.locale, Locale(identifier: locale))
                .ignoresSafeArea()
            let drawing = try Drawing(
                of: view,
                textSize: .accessibilityExtraExtraExtraLarge,
                width: Int(width),
                height: 800
            )
            return (
                Self.bands(drawing.rows(where: isText)).count,
                drawing.count(where: isText, in: 0..<800, columns: 0..<Int(width))
            )
        }

        // The same words on one line, in a chip with all the room it wants.
        let whole = try inked(width: 1800)
        let wrapped = try inked(width: 300)

        #expect(whole.lines == 1)
        #expect(wrapped.lines > 1)
        #expect(wrapped.pixels > whole.pixels * 95 / 100, "\(wrapped.pixels) of \(whole.pixels) inked pixels")
    }

    private nonisolated static let stepStart = Date(timeIntervalSince1970: 1_795_166_100)

    @Test("a verdict tile's count follows its name rather than the tile's end")
    func verdictTileCountFollowsName() throws {
        let tile = ReviewVerdictTile(
            tile: ReviewTile(
                verdict: Verdict(section: .acceptanceCriteria, state: .passed),
                note: nil,
                criteria: ReviewCriteriaCount(met: 4, count: 4)
            )
        )
        .environment(\.locale, Locale(identifier: "en"))
        let drawing = try Self.reviewPart(tile, textSize: .large)
        let line = try #require(Self.bands(drawing.rows(where: Self.isTileInk)).first)
        let columns = drawing.columns(where: Self.isTileInk, in: line)
        let gaps = zip(columns, columns.dropFirst()).map { $1 - $0 }
        let widest = try #require(gaps.max())

        // The mark, the name and the count are 8 points apart; a name that
        // took the tile's width would push the count to its end.
        #expect(widest < drawing.width / 8, "widest gap \(widest) of \(drawing.width)")
    }

    /// Whether the drawing's first line of text ends in a hyphen: one short
    /// bar near the middle of the line's height, where a letter's last
    /// column runs taller (a stem), sits at the top (a T's bar) or holds
    /// three bars (an E).
    private static func expectFirstLineEndsInAHyphen(
        _ drawing: Drawing,
        where isInk: ([UInt8]) -> Bool,
        inColumns columns: Range<Int>? = nil,
        lineGap: Int = 12,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let lines = bands(drawing.rows(where: isInk, inColumns: columns ?? 0..<drawing.width), joiningGapsUpTo: lineGap)
        let first = try #require(lines.first, sourceLocation: sourceLocation)

        #expect(lines.count >= 2, "lines \(lines)", sourceLocation: sourceLocation)
        let hyphenated = try endsInAHyphen(drawing, line: first, where: isInk, sourceLocation: sourceLocation)
        #expect(hyphenated, "the first line, rows \(first), does not end in a hyphen", sourceLocation: sourceLocation)
    }

    /// The grey of a card section's heading on the card.
    private static func isHeadingInk(_ pixel: [UInt8]) -> Bool {
        pixel.allSatisfy { $0 < 170 }
    }

    /// A verdict tile's ink, far darker than its fill.
    private static func isTileInk(_ pixel: [UInt8]) -> Bool {
        pixel.reduce(0) { $0 + Int($1) } < 360
    }

    /// Runs of rows, one to a line of text: a gap of up to `gap` rows, 12 by
    /// default, such as the one under an i's dot at the largest text, stays
    /// inside a line. At the normal size lines can sit closer than that.
    private static func bands(_ rows: [Int], joiningGapsUpTo gap: Int = 12) -> [Range<Int>] {
        rows.reduce(into: []) { bands, row in
            if let last = bands.last, row - last.upperBound <= gap {
                bands[bands.count - 1] = last.lowerBound..<row + 1
            } else {
                bands.append(row..<row + 1)
            }
        }
    }

    /// The light grey of a time picker's pill.
    private static func isPill(_ pixel: [UInt8]) -> Bool {
        let low = pixel.min() ?? 0
        let high = pixel.max() ?? 0

        return low >= 200 && high <= 248 && high - low <= 6
    }

    @Test("a quiet hours time goes under its name at the accessibility sizes")
    func settingsTimeStacks() throws {
        let row = SettingsTimeRow(
            title: "Beginn",
            date: .constant(Date(timeIntervalSince1970: 79_200)),
            zone: try #require(TimeZone(identifier: "UTC")),
            identifier: "settings-time"
        )
        let normal = try Self.reviewPart(row, textSize: .large)
        let largest = try Self.reviewPart(row, textSize: .accessibilityExtraExtraExtraLarge)
        // A pill's column holds more grey than the anti-aliased edge of a
        // letter's stem beside it: about 34 points of pill against 12 of
        // stem at the normal size, and 76 against 26 at the largest.
        let normalPill = try #require(normal.columns(where: Self.isPill, atLeast: 20).first)
        let largestPill = try #require(largest.columns(where: Self.isPill, atLeast: 45).first)

        // Beside the name, the pill sits at the row's trailing end; at the
        // largest text, where "Beginn" broke mid-word beside it, it goes
        // under the name, at the row's leading end.
        #expect(normalPill > normal.width / 2, "pill from column \(normalPill) of \(normal.width)")
        #expect(largestPill < largest.width / 4, "pill from column \(largestPill) of \(largest.width)")
    }

    @Test("an archived target's row shows its Archived pill, and a live one's none, in light and dark", arguments: [
        UIUserInterfaceStyle.light, .dark,
    ])
    func targetRowArchivedPill(style: UIUserInterfaceStyle) async throws {
        let archivedRow = try await Self.launchTargetRow(archived: true)
        let liveRow = try await Self.launchTargetRow(archived: false)
        try #require(archivedRow.isArchived && liveRow.isArchived == false)
        let archived = try Self.targetRowDrawing(archivedRow, in: style)
        let live = try Self.targetRowDrawing(liveRow, in: style)
        try #require(archived.firstDrawnRow >= 0 && live.firstDrawnRow >= 0)
        let archivedTitle = archived.firstDrawnRow..<archived.firstDrawnRow + 16
        let liveTitle = live.firstDrawnRow..<live.firstDrawnRow + 16

        // Both rows are the same target, so their title lines hold the same
        // name, status pill and chevron; the Archived pill adds about 70
        // points of fill and text beside them.
        let archivedColumns = archived.columns(where: { $0 != archived.corner }, in: archivedTitle).count
        let liveColumns = live.columns(where: { $0 != live.corner }, in: liveTitle).count
        #expect(archivedColumns >= liveColumns + 40, "archived \(archivedColumns) columns, live \(liveColumns)")
    }

    @Test("the Archived pill stays whole on one line beside a long target name", arguments: ["de", "ja"])
    func targetRowArchivedPillBesideLongName(locale: String) async throws {
        let row = try await Self.launchTargetRow(
            archived: true,
            name: "Quartalsabschluss der Plattformmigration für alle Kundenkonten in Europa"
        )
        try #require(row.archivedPill != nil && row.pill.tone != .backlog)
        let drawing = try Self.targetRowDrawing(row, in: .light, locale: locale)
        let fill = Self.rgb(of: StatusTone.backlog.fill, in: .light)
        let isFill = { (pixel: [UInt8]) in zip(pixel, fill).allSatisfy { abs(Int($0) - Int($1)) <= 6 } }
        // The anti-aliased edges of the name's letters (up to 25 pixels of a
        // row in Japanese) and the progress bar's empty segment, which is
        // `surface-sunken`, come within the tolerance of the pill's fill in
        // light too, but only in short runs of rows: the pill's run is the
        // longest.
        let fillRows = drawing.rows(where: isFill, atLeast: 20)
        let runs = fillRows.reduce(into: [[Int]]()) { runs, row in
            if let last = runs.last?.last, last == row - 1 {
                runs[runs.count - 1].append(row)
            } else {
                runs.append([row])
            }
        }
        let rows = try #require(runs.max { $0.count < $1.count })
        let top = try #require(rows.first)
        // Read the columns on the pill's own rows, where its fill covers at
        // least half of each column: across the whole drawing the progress
        // bar's empty segment would meet these checks with the pill clipped.
        let pillRows = top..<top + rows.count
        let columns = (0..<drawing.width).filter {
            drawing.rows(where: isFill, in: pillRows, column: $0).count * 2 >= rows.count
        }
        let first = try #require(columns.first)
        let last = try #require(columns.last)

        // One line of footnote text in a pill about 20 points tall, less its
        // anti-aliased top and bottom rows: a squeezed pill breaks its word
        // onto a second line and doubles that.
        #expect((16...26).contains(rows.count), "the pill spans \(rows.count) rows from row \(top)")
        // The whole pill sits inside the row's padding, beside the name.
        #expect(first > 16 && last < drawing.width - 16, "the pill spans columns \(first) to \(last)")
        #expect(last - first + 1 >= 40, "the pill is \(last - first + 1) columns wide")
    }

    @Test(
        "the prompt's choices, quiet hours on, show the quiet hours note whole, in ink-3, under the switch",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func quietHoursNoteWraps(style: UIUserInterfaceStyle) throws {
        let english = try Self.notifyChoices(locale: "en", in: style)
        let german = try Self.notifyChoices(locale: "de", in: style)
        let englishNote = try Self.quietHoursNoteRows(in: english)
        let germanNote = try Self.quietHoursNoteRows(in: german)

        // Under the orange track, the English sentence takes two footnote
        // lines and the longer German one a third: with no note the group
        // ends about 10 rows below the track, a note cut to one line about
        // 18 rows sooner, and German cut to English's two lines as tall as
        // English.
        try #require(englishNote.count >= 40, "English: \(englishNote.count) rows below the switch")
        #expect(
            germanNote.count >= englishNote.count + 12,
            "German \(germanNote.count) rows, English \(englishNote.count)"
        )

        // Drawn in ink-3, never in ink or ink-2: past halfway between ink-2's
        // green and ink-3's (darker in light, lighter in dark) the note draws
        // only a few glyph-edge pixels, where an ink-2 note draws dozens in
        // dark and hundreds in light.
        // The iPad draws dark text with edge pixels up to about 11 lighter
        // than ink-3, one of them on the halfway mark, so a single pixel's
        // extreme cannot judge the ink (W2970).
        let ink2 = Int(Self.rgb(of: .ink2, in: style)[1])
        let ink3 = Int(Self.rgb(of: .ink3, in: style)[1])
        let between = (ink2 + ink3) / 2
        let text = englishNote.lowerBound + 4..<englishNote.upperBound - 4
        let pastBetween = english.count(
            where: { style == .dark ? Int($0[1]) >= between : Int($0[1]) <= between },
            in: text,
            columns: 16..<342
        )
        #expect(pastBetween <= 20, "\(pastBetween) pixels past \(between), between ink-2 and ink-3")
    }

    @Test("the quiet hours note breaks a German word too wide for its line with a hyphen")
    func quietHoursNoteHyphenates() throws {
        // At the largest text "Aktualisierungen" is about 287 points wide:
        // a phone's 326-point line holds it, a narrower window's does not,
        // such as an iPad's 320-point Slide Over (a line of about 256). The
        // 270-point frame less the note's 32 points of padding draws a
        // 238-point line. Without the soft hyphens the first line ends
        // mid-word in a letter; with them it ends in a hyphen.
        let note = QuietHoursNote(identifier: "notify-quiet-held")
            .frame(width: 270, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(note, textSize: .accessibilityExtraExtraExtraLarge)
        let ink3 = Self.rgb(of: .ink3, in: .light).reduce(0) { $0 + Int($1) }
        // Darker than halfway from ink-3 to the white behind it.
        let isNoteInk = { (pixel: [UInt8]) in pixel.reduce(0) { $0 + Int($1) } < (ink3 + 765) / 2 }

        try Self.expectFirstLineEndsInAHyphen(drawing, where: isNoteInk)
    }

    @Test("the prompt's quiet hours line breaks a German zone with a hyphen")
    func quietHoursZoneHyphenatesInThePrompt() throws {
        // "Nordamerikanische" broke mid-word with no hyphen beside the
        // switch at the largest text on an iPhone 18 Pro (D487). The other
        // rows' German words break the same way in both drawings, so a long
        // zone adds a line ending in a hyphen only when its line hyphenates.
        func choices(zone: String) -> some View {
            NotifyChoices(
                mode: .decisions,
                quietHoursEnabled: .constant(true),
                quietHoursDetail: "22:00 bis 7:00, \(zone)",
                isEnabled: true,
                choose: { _ in }
            )
            .frame(width: 358)
            .environment(\.locale, Locale(identifier: "de"))
        }

        // Drawn 2700 points tall: in 1600 the group did not fit on an iPad,
        // which squeezed its rows over each other, so the lines read wrongly
        // (2 against 2 on the iOS 27.2 iPad (A16), W2819).
        let long = try Self.reviewPart(choices(zone: "Nordamerikanische Ostküstenzeit"), textSize: .accessibilityExtraExtraExtraLarge, height: 2700)
        let short = try Self.reviewPart(choices(zone: "UTC"), textSize: .accessibilityExtraExtraExtraLarge, height: 2700)

        let longCount = try Self.hyphenatedLines(in: long)
        let shortCount = try Self.hyphenatedLines(in: short)
        #expect(longCount > shortCount, "the long zone leaves \(longCount) lines ending in a hyphen against \(shortCount)")
    }

    @Test("the Settings quiet hours line breaks a German zone with a hyphen")
    func quietHoursZoneHyphenatesInSettings() throws {
        // The same line under the Settings switch (D487), which at the
        // largest text goes under the text and leaves it the whole row: a
        // phone holds "Nordamerikanische" there, a narrower window such as an
        // iPad Slide Over does not, so the row is drawn 270 points wide.
        func row(zone: String) -> some View {
            SettingsSwitchRow(
                title: "Ruhezeiten",
                detail: "22:00 bis 7:00, \(zone)",
                dot: nil,
                isOn: .constant(true),
                identifier: "settings-quiet-switch"
            )
            .frame(width: 270)
            .environment(\.locale, Locale(identifier: "de"))
        }

        let long = try Self.reviewPart(row(zone: "Nordamerikanische Ostküstenzeit"), textSize: .accessibilityExtraExtraExtraLarge)
        let short = try Self.reviewPart(row(zone: "UTC"), textSize: .accessibilityExtraExtraExtraLarge)

        let longCount = try Self.hyphenatedLines(in: long)
        let shortCount = try Self.hyphenatedLines(in: short)
        #expect(longCount > shortCount, "the long zone leaves \(longCount) lines ending in a hyphen against \(shortCount)")
    }

    /// How many lines of ink-3 or darker text end in a hyphen, leaving out
    /// a switch's orange track.
    private static func hyphenatedLines(
        in drawing: Drawing,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Int {
        let ink3 = rgb(of: .ink3, in: .light).reduce(0) { $0 + Int($1) }
        // Darker than halfway from ink-3 to the white behind it.
        let isText = { (pixel: [UInt8]) in
            pixel.reduce(0) { $0 + Int($1) } < (ink3 + 765) / 2 && isWarm(pixel) == false
        }
        let lines = bands(drawing.rows(where: isText))

        return try lines.filter {
            try endsInAHyphen(drawing, line: $0, where: isText, sourceLocation: sourceLocation)
        }.count
    }

    /// The prompt's group of choices, as wide as the group on a 390-point
    /// phone, with Decisions chosen and quiet hours on.
    private static func notifyChoices(locale: String, in style: UIUserInterfaceStyle) throws -> Drawing {
        let choices = NotifyChoices(
            mode: .decisions,
            quietHoursEnabled: .constant(true),
            quietHoursDetail: "22:00 to 7:00, United Kingdom Time",
            isEnabled: true,
            choose: { _ in }
        )
        .environment(\.locale, Locale(identifier: locale))
        .frame(width: 358)
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()

        return try Drawing(of: choices, in: style, width: 358, height: 500)
    }

    /// The rows from below the quiet hours switch's orange track to the
    /// group's bottom border: the room the note takes.
    private static func quietHoursNoteRows(
        in drawing: Drawing,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Range<Int> {
        let track = try #require(drawing.rows(where: isWarm, atLeast: 10).last, sourceLocation: sourceLocation)
        let bottom = drawing.lastDrawnRow
        try #require(
            bottom > track,
            "the group ends at row \(bottom), the switch at \(track)",
            sourceLocation: sourceLocation
        )

        return track + 1..<bottom
    }

    /// The red, green and blue of a colour token in one appearance.
    private static func rgb(of token: ColorToken, in style: UIUserInterfaceStyle) -> [UInt8] {
        token.rgb(in: style)
    }

    /// The fixture's first target, "1.0 launch" unless `name` gives another,
    /// as its Targets row, with `archived_at` set or null, decoded through
    /// the client as the app decodes it.
    private static func launchTargetRow(archived: Bool, name: String? = nil) async throws -> TargetRow {
        let fixture = try FixtureAPI.fixture(named: Operations.ListMyTargets.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var body = try #require(root["data"] as? [String: Any])
        var targets = try #require(body["targets"] as? [[String: Any]])
        var first = try #require(targets.first)
        first["archived_at"] = archived ? "2026-11-22T08:00:00Z" : NSNull()
        if let name { first["name"] = name }
        targets[0] = first
        body["targets"] = targets
        root["data"] = body
        let data = try JSONSerialization.data(withJSONObject: root)
        let model = TargetsModel(api: FixtureAPI(replacing: [Operations.ListMyTargets.id: data]).client)
        await model.load()

        return try #require(model.rows.first)
    }

    /// One target's row in a phone's column, in English unless `locale`
    /// gives another, at the top left of the drawing.
    private static func targetRowDrawing(
        _ row: TargetRow,
        in style: UIUserInterfaceStyle,
        locale: String = "en"
    ) throws -> Drawing {
        let column = TargetRowView(row: row)
            .environment(\.locale, Locale(identifier: locale))
            .padding(16)
            .frame(width: 390)
            .frame(maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()

        return try Drawing(of: column, in: style, width: 390, height: 400)
    }

    /// The review screen's notice when a decision answers 403 `plan_required`,
    /// as `ReviewView` and the iPad workspace show it: the locked title in ink
    /// and, under it, the link to the plans in orange ink, on the notice's own
    /// `st-blocked-soft` fill, never on the screen behind it (W2969). A 403
    /// that is not `plan_required` shows no link.
    @Test(
        "the plan_required notice shows the link to the plans under its text, on the notice's fill",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func planNoticeShowsPlansLink(style: UIUserInterfaceStyle) throws {
        let withLink = try Self.reviewNotice(in: style) {
            ApproveProblemNotice(problem: .planRequired) {}
        }
        let notAllowed = try Self.reviewNotice(in: style) {
            ApproveProblemNotice(problem: .notAllowed) {}
        }
        let orange = Self.rgb(of: .strideOrangeInk, in: style)
        let fill = Self.rgb(of: .stBlockedSoft, in: style)
        let ink = Self.rgb(of: .ink, in: style)
        func near(_ token: [UInt8]) -> ([UInt8]) -> Bool {
            { pixel in zip(pixel, token).allSatisfy { abs(Int($0) - Int($1)) <= 12 } }
        }

        // The link's glyphs are the only orange ink: a notice of another 403
        // has none.
        let linkRows = withLink.rows(where: near(orange), atLeast: 3)
        #expect(notAllowed.rows(where: near(orange), atLeast: 3).isEmpty, "a 403 that is not plan_required offers the plans")
        let firstLinkRow = try #require(linkRows.first, "no link drawn in orange ink")
        let lastLinkRow = try #require(linkRows.last)

        // Under the title: every row of the title's ink, Close's ink-2 mark
        // aside (it sits right of these columns), comes before the link.
        let titleRows = withLink.rows(where: near(ink), inColumns: 16..<342)
        let lastTitleRow = try #require(titleRows.last, "no title drawn in ink")
        #expect(lastTitleRow < firstLinkRow, "the title runs to row \(lastTitleRow), the link starts at \(firstLinkRow)")

        // On the notice's fill: each of the link's rows is mostly that fill,
        // where a link below the notice would sit on the window's bg.
        let fillRows = withLink.rows(where: near(fill), atLeast: 200)
        #expect((firstLinkRow...lastLinkRow).allSatisfy(fillRows.contains), "the link leaves the notice's fill")
        #expect(withLink.corner != fill)
    }

    @Test("the plan_required notice breaks the German title's long word with a hyphen")
    func planNoticeHyphenatesInGerman() throws {
        // "Organisationstarif" is wider than the notice's text column at the
        // largest text on a phone: Geist never hyphenates by itself, so
        // without the soft hyphens a line runs out mid-word in a letter.
        let notice = ApproveProblemNotice(problem: .planRequired) {}
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(notice, textSize: .accessibilityExtraExtraExtraLarge)
        // The title's ink, darker than halfway to the nearest other ink on
        // the notice: the icon's st-blocked, Close's ink-2 and the link's
        // orange.
        let sum = { (rgb: [UInt8]) in rgb.reduce(0) { $0 + Int($1) } }
        let ink = sum(Self.rgb(of: .ink, in: .light))
        let nearest = [ColorToken.stBlocked, .ink2, .strideOrangeInk].map { sum(Self.rgb(of: $0, in: .light)) }.min() ?? 765
        let isTitleInk = { (pixel: [UInt8]) in sum(pixel) < (ink + nearest) / 2 }
        let lines = Self.bands(drawing.rows(where: isTitleInk))

        #expect(lines.count >= 3, "lines \(lines)")
        let hyphenated = try lines.dropLast().filter { try Self.endsInAHyphen(drawing, line: $0, where: isTitleInk) }
        #expect(hyphenated.isEmpty == false, "no line ends in a hyphen: \(lines)")
    }

    @Test("an empty state's message breaks a long German word with a hyphen at the largest text")
    func emptyStateHyphenatesInGerman() throws {
        // "Überprüfungen" broke mid-word with no hyphen in the iPad's empty
        // Review queue at the largest German text, before beta 2. At 300
        // points the word just fits its own line on the iPhone, so the
        // drawing is narrower than the word, as the iPad's column was.
        let empty = EmptyStateView(message: .reviewQueueEmpty, identifier: "review-empty")
            .frame(width: 220)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(empty, textSize: .accessibilityExtraExtraExtraLarge)
        // The message's ink-2, neutral and darker than halfway to white, so
        // the green check above it is left out.
        let sum = { (rgb: [UInt8]) in rgb.reduce(0) { $0 + Int($1) } }
        let ink2 = sum(Self.rgb(of: .ink2, in: .light))
        let isMessageInk = { (pixel: [UInt8]) in
            let channels = pixel.prefix(3)
            let spread = Int(channels.max() ?? 0) - Int(channels.min() ?? 0)
            return spread < 25 && sum(Array(channels)) < (ink2 + 765) / 2
        }
        let lines = Self.bands(drawing.rows(where: isMessageInk))

        #expect(lines.count >= 2, "lines \(lines)")
        let hyphenated = try lines.dropLast().filter { try Self.endsInAHyphen(drawing, line: $0, where: isMessageInk) }
        #expect(hyphenated.isEmpty == false, "no line ends in a hyphen: \(lines)")

        // Each line stays centred under the check: the drawing is at one
        // pixel a point, so a line set to the leading edge sits tens of
        // points off the check's centre.
        let isCheck = { (pixel: [UInt8]) in
            let channels = pixel.prefix(3)
            return Int(channels.max() ?? 0) - Int(channels.min() ?? 0) >= 40
        }
        let check = drawing.columns(where: isCheck)
        let checkLeft = try #require(check.first)
        let checkRight = try #require(check.last)
        let checkCentre = (checkLeft + checkRight) / 2
        for line in lines {
            let inked = drawing.columns(where: isMessageInk, in: line)
            let left = try #require(inked.first)
            let right = try #require(inked.last)
            #expect(abs((left + right) / 2 - checkCentre) <= 4, "line \(line) spans \(left)...\(right), the check's centre is \(checkCentre)")
        }
    }

    @Test("the Review queue's title breaks the German word with a hyphen at the largest text")
    func reviewQueueTitleHyphenatesInGerman() throws {
        // "Überprüfung" broke mid-word with no hyphen over the iPad's Review
        // queue at the largest German text, before beta 2.
        let header = ReviewQueueHeader(waiting: nil)
            .frame(width: 300, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(header, textSize: .accessibilityExtraExtraExtraLarge)

        try Self.expectFirstLineEndsInAHyphen(drawing, where: Self.isInk)
    }

    @Test("a Boards goal card breaks a long German title with a hyphen at the largest text")
    func goalCardTitleHyphenatesInGerman() throws {
        // A goal's title is server text in Geist, which SwiftUI never
        // hyphenates by itself: without `HyphenatingText` a word wider than
        // the card breaks mid-word with no hyphen (W3033).
        let goal = BoardGoalContent(
            id: 4790, identifier: "G88", title: "Benachrichtigungseinstellungsverwaltung", done: 2, total: 7
        )
        let card = BoardGoalCard(goal: goal)
            .frame(width: 300, alignment: .leading)
            .environment(\.locale, Locale(identifier: "de"))
        let drawing = try Self.reviewPart(card, textSize: .accessibilityExtraExtraExtraLarge)
        // The card's violet ink, darker than halfway to its violet border;
        // its soft fill and the window behind are lighter still.
        let sum = { (rgb: [UInt8]) in rgb.reduce(0) { $0 + Int($1) } }
        let ink = sum(Self.rgb(of: .strideVioletInk, in: .light))
        let border = sum(Self.rgb(of: .strideViolet, in: .light))
        let isVioletInk = { (pixel: [UInt8]) in sum(pixel) < (ink + border) / 2 }
        let lines = Self.bands(drawing.rows(where: isVioletInk))

        // "ZIEL G88" and "2/7" stack above the title's lines in the same
        // ink, so only the title's lines, after those two, are read.
        #expect(lines.count >= 4, "lines \(lines)")
        let titleLines = lines.dropFirst(2).dropLast()
        let hyphenated = try titleLines.filter { try Self.endsInAHyphen(drawing, line: $0, where: isVioletInk) }
        #expect(hyphenated.isEmpty == false, "no line ends in a hyphen: \(lines)")
    }

    @Test("a Boards goal card's done of total sits at the far end, and stacks at the accessibility sizes")
    func goalCardTopRowStacks() throws {
        let row = BoardGoalCardTopRow(identifier: "G88", fraction: "2/7")
            .environment(\.locale, Locale(identifier: "en"))
        let normal = try Self.reviewPart(row, textSize: .large)
        let largest = try Self.reviewPart(row, textSize: .accessibilityExtraExtraExtraLarge)
        let sum = { (rgb: [UInt8]) in rgb.reduce(0) { $0 + Int($1) } }
        let ink = sum(Self.rgb(of: .strideVioletInk, in: .light))
        let isVioletInk = { (pixel: [UInt8]) in sum(pixel) < (ink + 765) / 2 }

        // Upper case and digits leave no gap inside a line, so lines split
        // at any gap of more than three blank rows. Beside each other,
        // "GOAL G88" and "2/7" make one band of ink that reaches the row's
        // trailing edge (390 less the 16-point padding).
        let normalLines = Self.bands(normal.rows(where: isVioletInk), joiningGapsUpTo: 3)
        #expect(normalLines.count == 1, "lines \(normalLines)")
        let line = try #require(normalLines.first)
        let normalColumns = normal.columns(where: isVioletInk, in: line)
        let start = try #require(normalColumns.first)
        let end = try #require(normalColumns.last)
        #expect(start < 30, "the label starts at \(start)")
        #expect(end > 360, "the done of total ends at \(end)")

        // Stacked, "2/7" is a second band at the leading edge, far short of
        // the trailing one, so neither is cut.
        let largestLines = Self.bands(largest.rows(where: isVioletInk), joiningGapsUpTo: 3)
        #expect(largestLines.count == 2, "lines \(largestLines)")
        let fraction = try #require(largestLines.dropFirst().first)
        let fractionColumns = largest.columns(where: isVioletInk, in: fraction)
        let fractionStart = try #require(fractionColumns.first)
        let fractionEnd = try #require(fractionColumns.last)
        #expect(fractionStart < 30, "the done of total starts at \(fractionStart)")
        #expect(fractionEnd < 250, "the done of total ends at \(fractionEnd)")
    }

    /// Whether `line` of the drawing ends in a hyphen: one short bar near
    /// the middle of the line's height, where a letter's last column runs
    /// taller (a stem), sits at the top (a T's bar) or holds three bars (an
    /// E). `expectFirstLineEndsInAHyphen` reads the first line through it.
    private static func endsInAHyphen(
        _ drawing: Drawing,
        line: Range<Int>,
        where isInk: ([UInt8]) -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Bool {
        let columns = drawing.columns(where: isInk, in: line)
        let first = try #require(columns.first, sourceLocation: sourceLocation)
        let end = try #require(columns.last, sourceLocation: sourceLocation)
        // Two columns in from the edge, past its anti-aliasing.
        let mark = drawing.rows(where: isInk, in: line, column: end - 2)
        guard let top = mark.first, let bottom = mark.last else { return false }
        let middle = Double(top + bottom) / 2 - Double(line.lowerBound)

        // The bar's columns, back from the end to the first with no ink on
        // its rows. A hyphen stands alone in them; an r's arm, which ends
        // "zur" in a short bar too, runs into its stem, which has ink below
        // the bar (W2974).
        var start = end
        while start > first, drawing.rows(where: isInk, in: top..<(bottom + 1), column: start - 1).isEmpty == false {
            start -= 1
        }
        let bar = (top - 1)...(bottom + 1)
        let alone = start > first && (start...end).allSatisfy { column in
            drawing.rows(where: isInk, in: line, column: column).allSatisfy { bar.contains($0) }
        }

        // A bar, where an n's stem runs two thirds of the line at the normal
        // size, and one bar, where an E's end is three.
        return alone && (1...10).contains(mark.count) && mark.count * 4 <= line.count && bottom - top + 1 == mark.count
            && (0.25...0.75).contains(middle / Double(line.count))
    }

    /// A review notice across a phone's 358-point column, as the review
    /// screen pins it, on the window's `bg`.
    private static func reviewNotice(
        in style: UIUserInterfaceStyle,
        @ViewBuilder _ notice: () -> some View
    ) throws -> Drawing {
        let framed = notice()
            .padding(16)
            .frame(width: 390, height: 300, alignment: .top)
            .background(ColorToken.bg.color)
            .environment(\.locale, Locale(identifier: "en"))
            // From the bitmap's top row, so the fixed columns and rows the
            // tests read are on the notice on every device.
            .ignoresSafeArea()

        return try Drawing(of: framed, in: style, width: 390, height: 300)
    }
}
