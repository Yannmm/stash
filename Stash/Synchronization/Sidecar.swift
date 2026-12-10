import Foundation

struct Sidecar: Codable, Equatable {
    let uid: UUID
    let timestamp: Date
    let prettyTimestamp: String?
    let device: String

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

extension Sidecar {
    private enum CodingKeys: String, CodingKey {
        case uid, timestamp, prettyTimestamp, device
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decode(UUID.self, forKey: .uid)
        timestamp = Date.repairingLegacyEncoding(try c.decode(Date.self, forKey: .timestamp))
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
