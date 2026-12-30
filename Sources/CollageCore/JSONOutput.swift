import Foundation

/// The JSON the tools print and write: keys sorted, so output is stable, and "/" left unescaped,
/// so photo IDs and paths read as they are.
enum JSONOutput {
    static func data<T: Encodable>(_ value: T, pretty: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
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
