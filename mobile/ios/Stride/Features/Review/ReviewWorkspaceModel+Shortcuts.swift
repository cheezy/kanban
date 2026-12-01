extension ReviewWorkspaceModel {
    /// The workspace's shortcuts: the review's own, with F showing the next
    /// file beside the spec while the review has more than one to page to.
    func shortcuts(keys: ReviewQueueKeys, approve: @escaping () -> Void) -> ReviewShortcuts? {
        review.shortcuts(keys: keys, canPage: canPage, approve: approve) { [weak self] in
            Task { await self?.showNextFile() }
        }
    }

    /// Whether F has a next file to show.
    var canPage: Bool { diff?.canPage == true }

    /// Shows the next file beside the spec, as F does.
    func showNextFile() async {
        await diff?.showNext()
    }
}
