import Foundation

/// Pages of the Stride web app that the app opens in the browser. The Review,
/// task, board, goal and target pages are paths the app's associated domains also claim
/// (`KanbanWeb.AppLinksController.components/0`), so their links carry
/// `web=1`, which that list keeps in the browser: without it, opening one
/// would come straight back into the app.
public enum StrideWeb {
    public static let signUp = StrideClient.serverURL.appending(path: "users/register")
    public static let pricing = StrideClient.serverURL.appending(path: "pricing")
    /// The Devices section of the web's settings, where the person signs out
    /// their other devices. The associated domains claim no settings page, so
    /// it needs no `web=1`.
    public static let devices = devicesPage(on: StrideClient.serverURL)
    /// The privacy policy. The associated domains do not claim it either, so
    /// it needs no `web=1`.
    public static let privacyPolicy = privacyPolicyPage(on: StrideClient.serverURL)
    /// The privacy policy's section on deleting an account, which leads on to
    /// the web's Delete account.
    public static let accountDeletion = accountDeletionPage(on: StrideClient.serverURL)

    /// The page `devices` opens, on `server`.
    static func devicesPage(on server: URL) -> URL {
        server
            .appending(path: "users/settings")
            .appending(queryItems: [URLQueryItem(name: "section", value: "devices")])
    }

    /// The page `privacyPolicy` opens, on `server`.
    static func privacyPolicyPage(on server: URL) -> URL {
        server.appending(path: "privacy")
    }

    /// The page `accountDeletion` opens, on `server`. The section's anchor is
    /// the `id` `KanbanWeb.PrivacyMobileApps` gives it. It is set as the
    /// address's fragment, since a path would escape its `#`.
    static func accountDeletionPage(on server: URL) -> URL {
        let policy = privacyPolicyPage(on: server)
        var components = URLComponents(url: policy, resolvingAgainstBaseURL: true)
        components?.fragment = "privacy-account-deletion"

        return components?.url ?? policy
    }

    /// The web's Review page with the task `taskID` selected, where a change
    /// too large to approve on a phone is approved.
    public static func review(taskID: Int) -> URL {
        StrideClient.serverURL
            .appending(path: "review")
            .appending(queryItems: [URLQueryItem(name: "task", value: String(taskID)), onTheWeb])
    }

    /// The task `taskID` on its board's page on the web, for a task the app
    /// cannot show.
    public static func task(boardID: Int, taskID: Int) -> URL {
        StrideClient.serverURL
            .appending(path: "boards")
            .appending(path: String(boardID))
            .appending(path: "tasks")
            .appending(path: String(taskID))
            .appending(path: "edit")
            .appending(queryItems: [onTheWeb])
    }

    /// The target `id`'s page on the web, where its owner edits it, assigns
    /// goals to it or archives it.
    public static func target(id: Int) -> URL {
        StrideClient.serverURL
            .appending(path: "targets")
            .appending(path: String(id))
            .appending(queryItems: [onTheWeb])
    }

    /// The board `id`'s page on the web, for a board the app cannot show,
    /// such as one outside the person's plan.
    public static func board(id: Int) -> URL {
        StrideClient.serverURL
            .appending(path: "boards")
            .appending(path: String(id))
            .appending(queryItems: [onTheWeb])
    }

    /// The goal `goalID`'s page on its board on the web, for a goal the app
    /// cannot show.
    public static func goal(boardID: Int, goalID: Int) -> URL {
        StrideClient.serverURL
            .appending(path: "boards")
            .appending(path: String(boardID))
            .appending(path: "goals")
            .appending(path: String(goalID))
            .appending(queryItems: [onTheWeb])
    }

    /// `url` marked as a link the app opens on the web, for a Stride page
    /// the app has no screen for, so a path the associated domains claim
    /// cannot bring it straight back. Any other address is left as it is.
    public static func onWeb(_ url: URL) -> URL {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard isStridePage(url), items.contains(onTheWeb) == false else { return url }

        return url.appending(queryItems: [onTheWeb])
    }

    /// Marks a link the app opens on the web, which the associated domains
    /// leave to the browser.
    private static let onTheWeb = URLQueryItem(name: "web", value: "1")

    /// Whether `url` is an https page on the Stride server, with no user,
    /// password or port, so that an address from the server's answer cannot
    /// send the person to another site.
    public static func isStridePage(_ url: URL) -> Bool {
        url.scheme == "https"
            && url.host() != nil
            && url.host() == StrideClient.serverURL.host()
            && url.user() == nil && url.password() == nil && url.port == nil
    }
}
