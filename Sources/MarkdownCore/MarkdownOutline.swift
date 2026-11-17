import Foundation

public struct MarkdownHeading: Equatable, Sendable {
    public let title: String
    public let level: Int
    public let offset: Int
    public init(title: String, level: Int, offset: Int) {
        self.title = title; self.level = level; self.offset = offset
    }
}

public enum MarkdownOutline {
    /// Source offsets use UTF-16, matching TextKit and the preview bridge.
    public static func headings(in markdown: String) -> [MarkdownHeading] {
        let source = markdown as NSString
        var result: [MarkdownHeading] = []
        var offset = 0
        var fence: Character?
        var fenceLength = 0
        var previous: (String, Int)?
        while offset < source.length {
            let range = source.lineRange(for: NSRange(location: offset, length: 0))
            let line = source.substring(with: range).trimmingCharacters(in: .newlines)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " }.count
            defer { offset = NSMaxRange(range) }
            if indent < 4, let first = trimmed.first, first == "`" || first == "~" {
                let length = trimmed.prefix { $0 == first }.count
                if length >= 3 {
                    if fence == nil { fence = first; fenceLength = length }
                    else if fence == first && length >= fenceLength && trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces).isEmpty { fence = nil }
                    previous = nil
                    continue
                }
            }
            guard fence == nil, indent < 4, !line.hasPrefix("\t") else { previous = nil; continue }
            let hashes = trimmed.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), trimmed.count == hashes || trimmed.dropFirst(hashes).first?.isWhitespace == true {
                var title = String(trimmed.dropFirst(hashes)).trimmingCharacters(in: .whitespaces)
                title = title.replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
                result.append(.init(title: title, level: hashes, offset: offset))
                previous = nil
            } else if let (title, start) = previous, !trimmed.isEmpty,
                      trimmed.allSatisfy({ $0 == "=" }) || trimmed.allSatisfy({ $0 == "-" }) {
                result.append(.init(title: title, level: trimmed.first == "=" ? 1 : 2, offset: start))
                previous = nil
            } else {
                previous = trimmed.isEmpty || trimmed.hasPrefix(">") || trimmed.hasPrefix("<") ? nil : (trimmed, offset)
            }
        }
        return result
    }
}
