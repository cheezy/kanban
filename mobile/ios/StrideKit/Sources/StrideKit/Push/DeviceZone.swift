import Foundation

/// Keeps the time zone the server holds for this device current, which
/// decides what its dates call today: `PUT /api/me/devices/current` with the
/// zone alone.
///
/// The sign-in sends the zone once. The app calls `tell()` once the sign-in
/// is kept, each time it comes to the front and each time the connection
/// returns. A zone goes out only when it differs from the last one the server
/// took, which `DeviceZoneMemory` keeps across starts, so most calls send
/// nothing. A send that fails leaves nothing remembered, and the next call
/// tries again.
/// `forget()` drops the memory after any sign-out, since the next sign-in is
/// a new device on the server.
public actor DeviceZone {
    private let api: (any StrideAPI)?
    private let memory: any DeviceZoneMemory
    private let current: @Sendable () -> String

    /// The send on its way. One goes at a time, so the server never gets an
    /// older zone after a newer one.
    private var sending: Task<Bool, Never>?
    /// Bumped by `forget()` and `signedIn(sent:)`, so an answer that set out
    /// for an earlier sign-in records nothing.
    private var epoch = 0

    public init(
        api: (any StrideAPI)?,
        memory: any DeviceZoneMemory,
        current: @escaping @Sendable () -> String = DeviceZone.system
    ) {
        self.api = api
        self.memory = memory
        self.current = current
    }

    /// The device's zone now, such as `Europe/Paris`. Foundation keeps the
    /// zone it first read, so a zone changed while the app ran would
    /// otherwise read as the old one.
    @Sendable
    public static func system() -> String {
        NSTimeZone.resetSystemTimeZone()
        return TimeZone.current.identifier
    }

    /// Sends the device's zone unless the server already has it. While a send
    /// is on its way it waits for that one first, then sends only what still
    /// differs. Answers whether the last send it made or waited for was
    /// taken, so what the server works out in the zone can be read again.
    ///
    /// Once a zone sets out, the old one is no longer remembered: the server
    /// may take it and the answer get lost, and a device back in the old zone
    /// by the next look would then tell the server nothing.
    @discardableResult
    public func tell() async -> Bool {
        guard let api else { return false }

        let asked = epoch
        var isTaken = false
        while let sending { isTaken = await sending.value }
        let zone = current()
        guard Task.isCancelled == false, asked == epoch, zone != memory.zone() else { return isTaken }

        memory.record(nil)
        let request = Task { await send(zone, using: api, epoch: asked) }
        sending = request
        return await withTaskCancellationHandler {
            await request.value
        } onCancel: {
            request.cancel()
        }
    }

    /// Remembers the zone a sign-in's token exchange sent, nil when it sent
    /// none, in place of whatever an earlier sign-in left.
    public func signedIn(sent zone: String?) {
        begin(with: zone)
    }

    /// Forgets the zone after a sign-out, so nothing of the last sign-in is
    /// taken for the next one's.
    public func forget() {
        begin(with: nil)
    }

    private func begin(with zone: String?) {
        epoch += 1
        sending?.cancel()
        sending = nil
        memory.record(zone)
    }

    /// Sends `zone` and records it once the server took it, and answers
    /// whether it did for this sign-in. It clears `sending` itself, before
    /// any waiter reads it again.
    private func send(_ zone: String, using api: any StrideAPI, epoch asked: Int) async -> Bool {
        let body = Components.Schemas.UserDeviceUpdate(timeZone: zone)
        let isTaken = (try? await api.updateCurrentDevice(body: .json(body)).ok) != nil
        guard asked == epoch else { return false }

        sending = nil
        if isTaken { memory.record(zone) }
        return isTaken
    }
}
