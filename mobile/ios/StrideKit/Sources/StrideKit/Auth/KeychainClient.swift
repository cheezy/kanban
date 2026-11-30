import Foundation
import Security

/// The Keychain calls `AuthStore` makes, so that tests can replace them.
/// Each takes the attribute dictionary of the `SecItem` function it stands for.
protocol KeychainClient: Sendable {
    func add(_ attributes: [String: Any]) -> OSStatus
    func copyData(matching query: [String: Any]) -> (status: OSStatus, data: Data?)
    /// Whether an item matches, asked without returning its data or attributes.
    func exists(matching query: [String: Any]) -> OSStatus
    func update(_ query: [String: Any], to attributes: [String: Any]) -> OSStatus
    func delete(_ query: [String: Any]) -> OSStatus
}
