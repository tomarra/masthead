import Foundation
import Yams

/// A post's YAML front matter, kept as the original lines so unchanged fields keep their exact bytes.
///
/// Fields are read through Yams but written by editing only the lines of the field that changed,
/// in the style (plain, single- or double-quoted) that field already used.
public struct FrontMatter: Equatable, Sendable {
    /// The lines between the `---` fences, without their `\n` terminators.
    public private(set) var lines: [String]

    /// Key order the site uses. New keys are inserted to keep this order; unknown keys stay where they are.
    public static let canonicalOrder = ["layout", "title", "description", "link_url", "date", "image", "tags"]

    public init(lines: [String]) {
        self.lines = lines
    }

    // MARK: Reading

    /// Top-level keys in file order.
    public var keys: [String] { fields().map(\.key) }

    public func contains(_ key: String) -> Bool { field(key) != nil }

    /// The YAML node for a key, or nil if the key is missing or its field isn't valid YAML.
    public func node(_ key: String) -> Node? {
        guard let field = field(key) else { return nil }
        let text = lines[field.lines].map(Self.trimCR).joined(separator: "\n")
        return (try? Yams.compose(yaml: text))?.mapping?[key]
    }

    /// The value as a string, without YAML type resolution: `title: 2026` reads as `"2026"`.
    public func string(_ key: String) -> String? {
        node(key)?.scalar?.string
    }

    // MARK: Writing

    /// Sets a string value, or removes the key when `value` is nil.
    ///
    /// Does nothing when the field already holds `value`, so rewriting an unchanged post is byte-identical.
    /// Otherwise the field's lines are replaced by one line in the field's existing quoting style.
    public mutating func setString(_ value: String?, for key: String) {
        guard let value else {
            remove(key)
            return
        }
        if string(key) == value { return }
        replace(key, encoded: encode(value, for: key))
    }

    /// Re-encodes the field from its decoded value, even if unchanged. Used by tests to prove
    /// the encoder reproduces hand-written lines.
    mutating func reencode(_ key: String) {
        guard let scalar = node(key)?.scalar else { return }
        replace(key, encoded: encode(scalar.string, for: key))
    }

    /// Keys whose values are meant to be read by Jekyll as something other than a string,
    /// so a plain `2026-06-22` must stay unquoted.
    static let typedKeys: Set<String> = ["date"]

    private func encode(_ value: String, for key: String) -> String {
        Self.encode(value, preferring: node(key)?.scalar?.style ?? .plain, allowTyped: Self.typedKeys.contains(key))
    }

    public mutating func remove(_ key: String) {
        guard let field = field(key) else { return }
        lines.removeSubrange(field.lines)
    }

    private mutating func replace(_ key: String, encoded: String) {
        let line = "\(key): \(encoded)"
        if let field = field(key) {
            // Keep a CRLF file CRLF.
            let cr = lines[field.lines.lowerBound].hasSuffix("\r") ? "\r" : ""
            lines.replaceSubrange(field.lines, with: [line + cr])
        } else {
            let cr = lines.first?.hasSuffix("\r") == true ? "\r" : ""
            lines.insert(line + cr, at: insertionIndex(for: key))
        }
    }

    private func insertionIndex(for key: String) -> Int {
        let fields = fields()
        guard let rank = Self.canonicalOrder.firstIndex(of: key) else {
            return fields.last?.lines.upperBound ?? lines.count
        }
        let before = Set(Self.canonicalOrder[..<rank])
        if let last = fields.last(where: { before.contains($0.key) }) {
            return last.lines.upperBound
        }
        let after = Set(Self.canonicalOrder[(rank + 1)...])
        if let first = fields.first(where: { after.contains($0.key) }) {
            return first.lines.lowerBound
        }
        return fields.last?.lines.upperBound ?? lines.count
    }

    // MARK: Scalar encoding

    /// YAML for a single-line string value, as a person would write it.
    ///
    /// Plain when that reads back as the same string; otherwise quoted. An existing quoting style is kept
    /// when it can represent the value, so `title: "GitHub for Mac"` stays quoted.
    static func encode(_ value: String, preferring style: Node.Scalar.Style, allowTyped: Bool = false) -> String {
        switch style {
        case .doubleQuoted:
            return doubleQuoted(value)
        case .singleQuoted where !value.contains("\n"):
            return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
        default:
            return isSafePlain(value, allowTyped: allowTyped) ? value : doubleQuoted(value)
        }
    }

    static func isSafePlain(_ value: String, allowTyped: Bool = false) -> Bool {
        guard !value.isEmpty, !value.contains("\n"), !value.contains("\r"),
              value.trimmingCharacters(in: .whitespaces) == value
        else { return false }
        // Let the YAML parser decide: the value must come back as the same string, typed as a string.
        guard let node = try? Yams.compose(yaml: "k: \(value)"),
              let scalar = node.mapping?["k"]?.scalar,
              scalar.style == .plain, scalar.string == value,
              let loaded = (try? Yams.load(yaml: "k: \(value)")) as? [String: Any]
        else { return false }
        // A plain `2026`, `yes` or `null` would load as a number, bool or nil.
        return allowTyped || loaded["k"] as? String == value
    }

    static func doubleQuoted(_ value: String) -> String {
        var out = "\""
        for ch in value.unicodeScalars {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            // YAML reads these as line breaks, so a pasted one would come back changed.
            case "\u{85}": out += "\\N"
            case "\u{2028}": out += "\\L"
            case "\u{2029}": out += "\\P"
            default:
                if ch.value < 0x20 || ch.value == 0x7F {
                    out += String(format: "\\x%02X", ch.value)
                } else {
                    out.unicodeScalars.append(ch)
                }
            }
        }
        return out + "\""
    }

    // MARK: Field layout

    struct Field {
        let key: String
        let lines: Range<Int>
    }

    /// Splits lines into top-level fields. A field is a `key:` line plus any following indented or
    /// `- ` list lines. Comments and blank lines belong to no field, except blank lines inside a
    /// `|` or `>` block scalar, which belong to its value when more of it follows.
    func fields() -> [Field] {
        var result: [Field] = []
        var current: (key: String, start: Int, isBlock: Bool)?
        var end = 0

        func close() {
            if let c = current { result.append(Field(key: c.key, lines: c.start..<end)) }
            current = nil
        }

        for (i, raw) in lines.enumerated() {
            let line = Self.trimCR(raw)
            if let key = Self.topLevelKey(line) {
                close()
                current = (key, i, Self.startsBlockScalar(line))
                end = i + 1
            } else if current != nil, line.first == " " || line.first == "\t" || line.hasPrefix("- ") || line == "-" {
                end = i + 1
            } else if current?.isBlock == true, line.allSatisfy({ $0 == " " || $0 == "\t" }) {
                // A blank line in a block scalar: the field takes it only if more indented text follows.
                continue
            } else {
                close()
            }
        }
        close()
        return result
    }

    private func field(_ key: String) -> Field? {
        fields().first { $0.key == key }
    }

    /// `key: |`, `key: >-`, `key: |2` and the like, optionally followed by a comment.
    private static func startsBlockScalar(_ line: String) -> Bool {
        guard let colon = line.firstIndex(of: ":") else { return false }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        let indicator = value.split(separator: "#", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? value
        return indicator.wholeMatch(of: /[|>][-+0-9]*/) != nil
    }

    private static func topLevelKey(_ line: String) -> String? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let key = line[..<colon]
        guard !key.isEmpty,
              key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }),
              key.first != "-"
        else { return nil }
        let rest = line[line.index(after: colon)...]
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        return String(key)
    }

    static func trimCR(_ line: String) -> String {
        line.hasSuffix("\r") ? String(line.dropLast()) : line
    }
}
