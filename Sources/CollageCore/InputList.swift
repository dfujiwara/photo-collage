import Foundation

/// The files an `--inputs` list gives by Photos ID: the JSON `photos export`, `photos export-clips`
/// or `photos thumbnails` prints, `[{id, path} | {id, error, message}]`. An entry with an error has
/// no file and is left out; a repeated ID keeps its first file.
struct InputList {
    /// Each listed ID's file.
    let files: [String: URL]
    /// The IDs with a file, in the order listed.
    let ids: [String]

    /// Reads the list `--inputs` names, resolving relative paths against `workingDirectory`; nil when
    /// no --inputs is given. `printedBy` names the commands that print the list, for the error.
    init?(_ options: Options, in workingDirectory: URL, printedBy: String) throws {
        guard let path = options.values["--inputs"],
            let data = try options.contents("--inputs", in: workingDirectory)
        else { return nil }
        struct Entry: Decodable {
            let id: String
            let path: String?
            let error: String?
        }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data),
            entries.allSatisfy({ ($0.path == nil) != ($0.error == nil) })
        else {
            throw UsageError(
                "Invalid --inputs file \(path): it must be the JSON printed by \(printedBy), "
                    + "[{id, path} | {id, error, message}].")
        }
        var files: [String: URL] = [:]
        var ids: [String] = []
        for entry in entries {
            if let file = entry.path, files[entry.id] == nil {
                files[entry.id] = Options.file(file, in: workingDirectory)
                ids.append(entry.id)
            }
        }
        self.files = files
        self.ids = ids
    }

    /// The files for exactly `wanted`, the IDs of a document such as a layout or edit file, or a
    /// usage error naming the IDs missing from the list and those listed but not wanted. `items`
    /// names what is listed, `document` the document (with its path), `notIn` how "Not in …" names
    /// it, and `advice` what to do.
    func exactly(
        _ wanted: [String], items: String, document: String, notIn: String,
        advice: String
    ) throws -> [String: URL] {
        let missing = wanted.filter { files[$0] == nil }
        let extra = ids.filter { !wanted.contains($0) }
        guard missing.isEmpty, extra.isEmpty else {
            var parts = ["The --inputs \(items) do not match \(document)."]
            if !missing.isEmpty { parts.append("Missing: \(missing.joined(separator: ", ")).") }
            if !extra.isEmpty { parts.append("Not in \(notIn): \(extra.joined(separator: ", ")).") }
            parts.append(advice)
            throw UsageError(parts.joined(separator: " "))
        }
        return files
    }
}
