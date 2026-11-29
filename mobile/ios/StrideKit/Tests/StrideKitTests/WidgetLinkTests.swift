import Foundation
import Testing

@testable import StrideKit

struct WidgetLinkTests {
    @Test("the small widget's tap names Now")
    func now() {
        #expect(WidgetLink.now.absoluteString == "stride-widget://now")
    }

    @Test("a row's tap carries its push's keys, in one order whatever order they came in")
    func decision() throws {
        let url = WidgetLink.decision(["task_id": "4812", "kind": "review_requested", "board_id": "55"])
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))

        #expect(components.scheme == "stride-widget")
        #expect(components.host == "decision")
        #expect(components.queryItems == [
            URLQueryItem(name: "board_id", value: "55"),
            URLQueryItem(name: "kind", value: "review_requested"),
            URLQueryItem(name: "task_id", value: "4812"),
        ])
    }
}
