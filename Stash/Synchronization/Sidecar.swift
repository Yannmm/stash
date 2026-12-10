import Foundation

struct Sidecar: Codable, Equatable {
    /// Format of this sidecar, see `Sidecar.legacyFormat` and `Sidecar.currentFormat`.
    /// Copied unchanged on push/pull like the rest of the version, so it tells which build stamped it.
    let format: Int
    let uid: UUID
    let timestamp: Date
    let prettyTimestamp: String?
    let device: String

    init(format: Int = Constant.currentFormat, uid: UUID, timestamp: Date, prettyTimestamp: String?, device: String) {
        self.format = format
        self.uid = uid
        self.timestamp = timestamp
        self.prettyTimestamp = prettyTimestamp
        self.device = device
    }

    static func stamp() -> Sidecar {
        let timestamp = Date()

        return Sidecar(
            uid: UUID(),
            timestamp: timestamp,
            prettyTimestamp: timestamp.formatted(
                date: .numeric,
                time: .standard
            ),
            device: Host.current().localizedName ?? "Unknown"
        )
    }
}

internal extension Sidecar {
    enum Constant {
        /// Sidecars written before the field existed (up to 3.1.4) and decoded without it.
        static let legacyFormat = 0

        /// Format stamped by this build: `timestamp` is seconds since 2001 (the default `Date` encoding).
        static let currentFormat = 1
    }
}

extension Sidecar {
    private enum CodingKeys: String, CodingKey {
        case format, uid, timestamp, prettyTimestamp, device
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(Int.self, forKey: .format) ?? Constant.legacyFormat
        uid = try c.decode(UUID.self, forKey: .uid)
        let raw = try c.decode(Date.self, forKey: .timestamp)
        // Only legacy sidecars can carry the mis-encoded date
        timestamp = format == Constant.legacyFormat ? Date.repairingLegacyEncoding(raw) : raw
        prettyTimestamp = try c.decodeIfPresent(String.self, forKey: .prettyTimestamp)
        device = try c.decode(String.self, forKey: .device)
    }
}

extension Date {
    /// Builds from 0054700 up to 7defd44 wrote the local sidecar's timestamp as seconds since 1970, while
    /// every reader decodes seconds since 2001, so it read back 31 years late (e.g. 2026 became 2057) and
    /// then spread to remotes and history. Anything past 2048 can only be such a value, it's re-read as
    /// seconds since 1970, which lands after 2017.
    static func repairingLegacyEncoding(_ date: Date) -> Date {
        let seconds = date.timeIntervalSinceReferenceDate
        return seconds > 1.5e9 ? Date(timeIntervalSince1970: seconds) : date
    }
}
