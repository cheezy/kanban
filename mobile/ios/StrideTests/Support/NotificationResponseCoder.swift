import Foundation
import UserNotifications

/// Makes the response iOS hands the app for an opened notification, which has
/// no public initializer, by decoding one from the values a test names. So a
/// test calls the delegate method iOS calls, not only the code behind it: the
/// fault of D606 was in how iOS was answered.
final class NotificationResponseCoder: NSCoder {
    private let action: String
    private let text: String?
    private let request: UNNotificationRequest

    private init(action: String, push: [String: String], text: String?, title: String, identifier: String) {
        let content = UNMutableNotificationContent()
        content.userInfo = push
        content.title = title
        self.action = action
        self.text = text
        self.request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
    }

    /// The response to `action` on a notification that carries `push`, or nil
    /// when iOS refuses to decode one.
    static func response(action: String, push: [String: String]) -> UNNotificationResponse? {
        UNNotificationResponse(
            coder: NotificationResponseCoder(action: action, push: push, text: nil, title: "", identifier: "made-up")
        )
    }

    /// The response to an action the person typed `text` into.
    static func textResponse(
        action: String,
        text: String,
        push: [String: String],
        title: String
    ) -> UNTextInputNotificationResponse? {
        UNTextInputNotificationResponse(
            coder: NotificationResponseCoder(action: action, push: push, text: text, title: title, identifier: "made-up")
        )
    }

    /// A notification that arrived under `identifier`.
    static func notification(identifier: String) -> UNNotification? {
        UNNotification(
            coder: NotificationResponseCoder(action: "", push: [:], text: nil, title: "", identifier: identifier)
        )
    }

    override var allowsKeyedCoding: Bool { true }

    override func containsValue(forKey key: String) -> Bool { true }

    override func decodeObject(forKey key: String) -> Any? {
        switch key {
        case "notification": UNNotification(coder: self)
        case "request": request
        case "actionIdentifier": action
        case "userText": text
        case "date": Date(timeIntervalSince1970: 0)
        default: nil
        }
    }

    override func decodeBool(forKey key: String) -> Bool { false }

    override func decodeInteger(forKey key: String) -> Int { 0 }

    override func decodeInt64(forKey key: String) -> Int64 { 0 }

    override func decodeDouble(forKey key: String) -> Double { 0 }
}
