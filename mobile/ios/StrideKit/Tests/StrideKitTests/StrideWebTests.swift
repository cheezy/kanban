import Foundation
import Testing

@testable import StrideKit

struct StrideWebTests {
    @Test("a page on the Stride server over https is a Stride page")
    func stridePage() throws {
        let page = try #require(URL(string: "https://www.stridelikeaboss.com/boards/12/tasks/4812"))

        #expect(StrideWeb.isStridePage(page))
        #expect(StrideWeb.isStridePage(StrideWeb.pricing))
    }

    @Test("the web review selects the task on the Stride server, marked to stay on the web")
    func review() throws {
        let url = StrideWeb.review(taskID: 4812)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))

        #expect(StrideWeb.isStridePage(url))
        #expect(components.path == "/review")
        #expect(components.queryItems == [
            URLQueryItem(name: "task", value: "4812"),
            URLQueryItem(name: "web", value: "1"),
        ])
    }

    @Test("the web task opens the task on its board on the Stride server, marked to stay on the web")
    func task() {
        let url = StrideWeb.task(boardID: 12, taskID: 4812)

        #expect(StrideWeb.isStridePage(url))
        #expect(url.path() == "/boards/12/tasks/4812/edit")
        #expect(url.query() == "web=1")
    }

    @Test("the web target opens the target's page on the Stride server, marked to stay on the web")
    func target() {
        let url = StrideWeb.target(id: 3)

        #expect(StrideWeb.isStridePage(url))
        #expect(url.path() == "/targets/3")
        #expect(url.query() == "web=1")
    }

    @Test("the web board opens the board's page on the Stride server, marked to stay on the web")
    func board() {
        let url = StrideWeb.board(id: 12)

        #expect(StrideWeb.isStridePage(url))
        #expect(url.path() == "/boards/12")
        #expect(url.query() == "web=1")
    }

    @Test("the web goal opens the goal's page on its board on the Stride server, marked to stay on the web")
    func goal() {
        let url = StrideWeb.goal(boardID: 12, goalID: 61)

        #expect(StrideWeb.isStridePage(url))
        #expect(url.path() == "/boards/12/goals/61")
        #expect(url.query() == "web=1")
    }

    @Test("the web devices page opens the Devices section of the settings on the Stride server")
    func devices() {
        let url = StrideWeb.devices

        #expect(StrideWeb.isStridePage(url))
        #expect(url.path() == "/users/settings")
        #expect(url.query() == "section=devices")
    }

    @Test("the privacy address is built from the server")
    func privacyPolicy() {
        let url = StrideWeb.privacyPolicy

        #expect(url.absoluteString == "https://www.stridelikeaboss.com/privacy")
        #expect(StrideWeb.isStridePage(url))
    }

    @Test("the deletion address has the section's anchor, not an escaped #")
    func accountDeletion() {
        let url = StrideWeb.accountDeletion

        #expect(url.absoluteString == "https://www.stridelikeaboss.com/privacy#privacy-account-deletion")
        #expect(url.path() == "/privacy")
        #expect(url.fragment() == "privacy-account-deletion")
        #expect(StrideWeb.isStridePage(url))
    }

    @Test("a trailing slash gives one slash", arguments: [
        ("https://stride.example", "https://stride.example"),
        ("https://stride.example/", "https://stride.example"),
        ("https://stride.example/team/", "https://stride.example/team"),
    ])
    func trailingSlash(server: String, base: String) throws {
        let server = try #require(URL(string: server))

        #expect(StrideWeb.privacyPolicyPage(on: server).absoluteString == "\(base)/privacy")
        #expect(StrideWeb.accountDeletionPage(on: server).absoluteString == "\(base)/privacy#privacy-account-deletion")
    }

    @Test("a path in the server address is kept, as for the devices link", arguments: [
        ("https://stride.example/team", "/team"),
        ("https://stride.example/team/stride", "/team/stride"),
        ("https://stride.example/my%20team", "/my%20team"),
    ])
    func serverWithPath(server: String, path: String) throws {
        let server = try #require(URL(string: server))
        let deletion = StrideWeb.accountDeletionPage(on: server)

        #expect(StrideWeb.devicesPage(on: server).path() == "\(path)/users/settings")
        #expect(StrideWeb.privacyPolicyPage(on: server).path() == "\(path)/privacy")
        #expect(deletion.path() == "\(path)/privacy")
        #expect(deletion.fragment() == "privacy-account-deletion")
    }

    @Test("a local server keeps its scheme and port", arguments: ["http://localhost:4000", "http://127.0.0.1:4000"])
    func localServer(address: String) throws {
        let server = try #require(URL(string: address))

        #expect(StrideWeb.privacyPolicyPage(on: server).absoluteString == "\(address)/privacy")
        #expect(StrideWeb.accountDeletionPage(on: server).absoluteString == "\(address)/privacy#privacy-account-deletion")
    }

    @Test("a Stride page the app has no screen for is marked to stay on the web, once")
    func onWeb() throws {
        let page = try #require(URL(string: "https://www.stridelikeaboss.com/boards/12/settings?tab=hooks"))
        let marked = StrideWeb.onWeb(page)

        #expect(marked.path() == "/boards/12/settings")
        #expect(marked.query() == "tab=hooks&web=1")
        #expect(StrideWeb.onWeb(marked) == marked)
    }

    @Test("another site's address is left as it is")
    func onWebLeavesOtherSites() throws {
        let other = try #require(URL(string: "https://stride.example/boards/12"))

        #expect(StrideWeb.onWeb(other) == other)
    }

    @Test(
        "any other address is not",
        arguments: [
            "http://www.stridelikeaboss.com/boards/12",
            "https://stride.example/boards/12",
            "https://www.stridelikeaboss.com.evil.example/boards/12",
            "https://evil.example/?u=https://www.stridelikeaboss.com",
            "https://user:secret@www.stridelikeaboss.com/boards/12",
            "https://www.stridelikeaboss.com:8443/boards/12",
            "javascript:alert(1)",
            "https://",
        ]
    )
    func otherAddresses(address: String) throws {
        let url = try #require(URL(string: address))

        #expect(StrideWeb.isStridePage(url) == false)
    }
}
