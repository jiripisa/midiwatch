/// Joins the 7-bit SysEx fragments (UMP type 3) of one port into complete messages.
/// Keeps one message under assembly per group.
public struct SysExAssembler: Sendable {

    /// A message under assembly larger than this is dropped (16 MB).
    public static let maximumSize = 16 * 1024 * 1024

    private var pending: [UInt8: [UInt8]] = [:]

    public init() {}

    /// Returns the complete payload, without F0 and F7, when `m` finishes a message; nil otherwise.
    /// A start (or a complete message) drops an unfinished one of the same group; a continue or end
    /// without a start is ignored.
    public mutating func feed(_ m: MIDIMessage) -> [UInt8]? {
        guard case .sysExFragment(let group, let status, let bytes) = m else { return nil }
        switch status {
        case 0:
            pending[group] = nil
            return bytes
        case 1:
            pending[group] = bytes
            return nil
        case 2, 3:
            guard var buffer = pending[group] else { return nil }
            pending[group] = nil // take it out so the append does not copy
            guard buffer.count + bytes.count <= Self.maximumSize else { return nil }
            buffer.append(contentsOf: bytes)
            if status == 3 { return buffer }
            pending[group] = buffer
            return nil
        default:
            return nil
        }
    }
}
