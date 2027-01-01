import CryptoKit
import Foundation

/// Sends this device's APNs token to the server (design 7.8), so pushes reach
/// it: `PUT /api/me/devices/current` with the token in hex and the APNs
/// environment it belongs to.
///
/// The app hands it every token iOS gives, at each launch, each time the app
/// comes back to the front and after the person allows notifications. It
/// sends one only when it differs from the last one the server took, which it
/// remembers as a digest in `PushTokenMemory`, never as the token.
/// `unregister()` clears the token on the server while the device is still
/// signed in; `forget()` drops the digest after any sign-out, so the next
/// sign-in, which is a new device on the server, registers the same token
/// again.
///
/// Never log, print or show a token or its digest.
public actor PushRegistration {
    /// The APNs environment the token was issued in: sandbox for a debug
    /// build, whose entitlement is `development`, production for a release.
    public enum Environment: Sendable {
        case sandbox
        case production
    }

    private let api: (any StrideAPI)?
    private let environment: Environment
    private let memory: any PushTokenMemory

    /// The digest of a token whose request is on its way, so a second
    /// callback with the same token waits for none.
    private var sending: String?
    /// The requests on their way, so `unregister()` clears the token only
    /// after they land and none of them puts it back.
    private var sends: [Int: Task<Bool, Never>] = [:]
    private var nextSend = 0
    /// Bumped by `forget()` and `unregister()`, so an answer that set out
    /// before a sign-out records nothing.
    private var epoch = 0

    public init(api: (any StrideAPI)?, environment: Environment, memory: any PushTokenMemory) {
        self.api = api
        self.environment = environment
        self.memory = memory
    }

    /// Sends `token` unless the server already has it. Returns whether the
    /// server has it now. A failure records nothing, so the next launch
    /// or return to the front tries again.
    @discardableResult
    public func register(token: Data) async -> Bool {
        guard let api, token.isEmpty == false else { return false }

        let hex = Self.hex(token)
        let digest = digest(of: hex)
        guard sending != digest else { return false }
        if memory.digest() == digest { return true }

        let started = epoch
        sending = digest
        // A send from before a sign-out leaves the marker of the one after it.
        defer { if started == epoch, sending == digest { sending = nil } }
        let body = Components.Schemas.UserDeviceUpdate(pushToken: hex, pushEnvironment: payloadEnvironment)
        guard await send(body, using: api), started == epoch else { return false }

        memory.record(digest)
        return true
    }

    /// Clears the token on the server, for a sign-out the person asks for,
    /// while the device's tokens still work, and forgets it here. It waits
    /// for every send on its way, so the clear lands last. Returns whether
    /// the server took it.
    @discardableResult
    public func unregister() async -> Bool {
        guard let api else { return false }

        epoch += 1
        sending = nil
        while let (id, pending) = sends.first {
            _ = await pending.value
            sends[id] = nil
        }
        // An empty token clears it; a nil one is left out of the body.
        let cleared = await send(Components.Schemas.UserDeviceUpdate(pushToken: ""), using: api)
        forget()
        return cleared
    }

    /// Forgets the token after a sign-out, so the next sign-in sends it again.
    public func forget() {
        epoch += 1
        sending = nil
        memory.record(nil)
    }

    /// Sends one device update as a task `unregister()` can wait for, and
    /// cancels it when the caller is cancelled.
    private func send(_ body: Components.Schemas.UserDeviceUpdate, using api: any StrideAPI) async -> Bool {
        let id = nextSend
        nextSend += 1
        let request = Task { (try? await api.updateCurrentDevice(body: .json(body)).ok) != nil }
        sends[id] = request
        defer { sends[id] = nil }

        return await withTaskCancellationHandler {
            await request.value
        } onCancel: {
            request.cancel()
        }
    }

    /// The token as APNs and the server write it: two lower-case hex digits
    /// per byte.
    static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    /// A digest of the token and its environment, so a build that moves to
    /// the other environment registers again.
    private func digest(of hex: String) -> String {
        let input = Data("\(environment):\(hex)".utf8)
        return SHA256.hash(data: input).map { String(format: "%02x", $0) }.joined()
    }

    private var payloadEnvironment: Components.Schemas.UserDeviceUpdate.PushEnvironmentPayload {
        switch environment {
        case .sandbox: .sandbox
        case .production: .production
        }
    }
}
