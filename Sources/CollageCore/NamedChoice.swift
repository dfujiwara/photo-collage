/// A setting chosen by name from a fixed list, such as a canvas, print size, title-card corner or
/// clip quality, read the same way from a plan, an edit file or a command-line option.
extension CaseIterable where Self: RawRepresentable, RawValue: LosslessStringConvertible {
    /// The names to choose from, comma-separated, for messages.
    static var names: String { allCases.map { String($0.rawValue) }.joined(separator: ", ") }

    /// The choice `value` names, or `fallback` when none is given. `name` is the field or option the
    /// value came from, for the error.
    static func parse(_ value: String?, default fallback: Self, for name: String) throws -> Self {
        guard let value else { return fallback }
        guard let raw = RawValue(value), let choice = Self(rawValue: raw) else {
            throw UsageError("\(name) must be one of: \(names).")
        }
        return choice
    }
}
