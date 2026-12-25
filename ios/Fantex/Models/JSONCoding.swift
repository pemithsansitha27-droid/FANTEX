import Foundation

extension JSONDecoder {
    /// Decoder for every Fantex wire payload: camelCase keys (the backend already
    /// emits camelCase) and ISO-8601 timestamps with or without fractional seconds.
    static func fantex() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = FantexDateCoding.date(from: raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 date: \(raw)"
                )
            }
            return date
        }
        return decoder
    }
}

extension JSONEncoder {
    static func fantex() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(FantexDateCoding.string(from: date))
        }
        return encoder
    }
}

/// ISO8601DateFormatter is not Sendable, so access is serialized through a lock.
enum FantexDateCoding {
    private static let lock = NSLock()

    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func date(from string: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return fractional.date(from: string) ?? plain.date(from: string)
    }

    static func string(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return fractional.string(from: date)
    }
}

enum JSONValueCoding {
    /// Converts an Encodable value into JSONSerialization-compatible objects so it
    /// can be embedded in a Socket.IO argument array.
    static func object<T: Encodable>(_ value: T) throws -> Any {
        let data = try JSONEncoder.fantex().encode(value)
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }
}
