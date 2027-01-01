import Foundation

/// The JSON the tools print and write: keys sorted, so output is stable, and "/" left unescaped,
/// so photo IDs and paths read as they are.
enum JSONOutput {
    static func data<T: Encodable>(_ value: T, pretty: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting =
            pretty
            ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            : [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    /// Writes `value` to `file` as pretty-printed JSON, replacing it whole.
    static func write<T: Encodable>(_ value: T, to file: URL) throws {
        do {
            try data(value, pretty: true).write(to: file, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(file.path)
        }
    }

    static func string<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try data(value), as: UTF8.self)
    }
}

// The initializer is written out because the synthesized one would default the value to nil.
// swift-format-ignore: UseSynthesizedInitializer
/// An optional that is written as an explicit `null` when nil, where synthesized `Encodable` would
/// leave its key out, so a JSON shape never varies.
@propertyWrapper
struct Nullable<Value: Encodable>: Encodable {
    var wrappedValue: Value?

    init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}
