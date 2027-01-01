/// Bytes as two lower-case hex digits each, as APNs and the server write a push
/// token.
extension Sequence<UInt8> {
    var lowercaseHex: String {
        map { byte in
            let digits = String(byte, radix: 16)
            return byte < 16 ? "0" + digits : digits
        }
        .joined()
    }
}
