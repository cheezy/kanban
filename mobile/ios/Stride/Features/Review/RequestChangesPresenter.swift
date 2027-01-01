import Observation

/// The Request changes sheet the shell shows over the whole app, and the
/// review that opened it. The shell presents it outside the switch between
/// the tab bar and the sidebar, so a fold does not close and open it again:
/// presented by the review screen, which a fold builds again, it lost its
/// keyboard, and changes that landed while the new screen opened it again
/// left it open, idle, over the decided review (D492, W2974).
@MainActor
@Observable
final class RequestChangesPresenter {
    /// The sheet shown. The shell presents it, and a swipe that closes it
    /// sets it to nil, which lets go of the review that opened it.
    var sheet: RequestChangesModel? {
        didSet { if sheet == nil { owner = nil } }
    }

    /// The review that opened the sheet shown, held while the sheet shows:
    /// a route can leave a sheet that is sending over another screen and drop
    /// the review's screen, and a send refused then must still show its
    /// problem in a sheet whose Send and Cancel work (W2974 review).
    @ObservationIgnored private(set) var owner: AnyObject?

    /// The sheet `review` opened, while it shows; nil when another review
    /// opened the sheet shown, or none shows.
    func sheet(of review: AnyObject) -> RequestChangesModel? {
        // Read first, so an observer tracks the sheet even while another
        // review owns it.
        let shown = sheet
        return owner === review ? shown : nil
    }

    /// Shows `sheet` for `review`, or, given nil, closes the sheet only when
    /// `review` opened it, so one review never closes another's.
    func show(_ sheet: RequestChangesModel?, for review: AnyObject) {
        if let sheet {
            self.sheet = sheet
            owner = review
        } else if owner === review {
            self.sheet = nil
        }
    }
}
