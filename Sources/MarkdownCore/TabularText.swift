import Foundation

public enum TabularText {
    public static func parse(_ text: String) -> [[String]]? {
        guard text.contains("\t") else { return nil }
        let chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false, index = 0
        while index < chars.count {
            let c = chars[index]
            if c == "\"", quoted {
                if index + 1 < chars.count, chars[index + 1] == "\"" { cell.append(c); index += 1 }
                else { quoted = false }
            } else if c == "\"", cell.isEmpty { quoted = true }
            else if !quoted && c == "\t" { row.append(cell); cell = "" }
            else if !quoted && c == "\n" { row.append(cell); rows.append(row); row = []; cell = "" }
            else { cell.append(c) }
            index += 1
        }
        guard !quoted else { return nil }
        if !row.isEmpty || !cell.isEmpty { row.append(cell); rows.append(row) }
        guard !rows.isEmpty, let width = rows.map(\.count).max(), width > 1 else { return nil }
        return rows.map { $0 + Array(repeating: "", count: width - $0.count) }
    }

    public static func markdown(_ rows: [[String]]) -> String {
        guard let first = rows.first, !first.isEmpty else { return "" }
        func escape(_ text: String) -> String {
            var result = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            for character in ["\\", "|", "*", "_", "`", "[", "]"] { result = result.replacingOccurrences(of: character, with: "\\" + character) }
            return result.replacingOccurrences(of: "\n", with: "<br>")
        }
        func line(_ row: [String]) -> String { "| " + row.map(escape).joined(separator: " | ") + " |" }
        return "\n\n" + ([line(first), "| " + Array(repeating: "---", count: first.count).joined(separator: " | ") + " |"] + rows.dropFirst().map(line)).joined(separator: "\n") + "\n\n"
    }
}
