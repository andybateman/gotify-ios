import Foundation

/// Turns a message body into styled text.
enum MessageText {
    static func body(_ message: Message) -> AttributedString {
        message.isMarkdown ? markdown(message.message) : plain(message.message)
    }

    /// The most of a message the list will ever style. Well past what five lines can show, and
    /// a pasted log can go on a bit. Nobody wants the whole tree.
    static let digestLimit = 1500

    /// For the list: one flowing paragraph, as each line break in a row pushes another message off the screen.
    /// Links keep quiet, so tapping a row opens the message and not somebody's website.
    static func digest(_ message: Message) -> AttributedString {
        let text = String(message.message.prefix(digestLimit))
        guard message.isMarkdown else { return AttributedString(flowing(text)) }
        var result = AttributedString()
        for line in markdownLines(text) where line.characters.contains(where: { !$0.isWhitespace }) {
            if !result.characters.isEmpty { result += AttributedString(" ") }
            result += line
        }
        result.link = nil
        return result
    }

    private static func flowing(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: " ")
    }

    static func plain(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
            guard let url = match.url, let range = Range(match.range, in: text),
                  let start = AttributedString.Index(range.lowerBound, within: result),
                  let end = AttributedString.Index(range.upperBound, within: result)
            else { continue }
            result[start..<end].link = url
        }
        return result
    }

    /// SwiftUI's Markdown does bold, links and code but not blocks, so headings, bullets and fences are done by line.
    static func markdown(_ text: String) -> AttributedString {
        var result = AttributedString()
        for (index, line) in markdownLines(text).enumerated() {
            if index > 0 { result += AttributedString("\n") }
            result += line
        }
        return result
    }

    private static func markdownLines(_ text: String) -> [AttributedString] {
        var lines: [AttributedString] = []
        var inFence = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
            } else if inFence {
                var code = AttributedString(String(line))
                code.inlinePresentationIntent = .code
                lines.append(code)
            } else if let heading = trimmed.firstMatch(of: #/^\#{1,6}\s+(.+)$/#) {
                var styled = inline(String(heading.1))
                styled.inlinePresentationIntent = .stronglyEmphasized
                lines.append(styled)
            } else if let bullet = line.firstMatch(of: #/^(\s*)[-*+]\s+(.+)$/#) {
                lines.append(AttributedString("\(bullet.1)• ") + inline(String(bullet.2)))
            } else {
                lines.append(inline(String(line)))
            }
        }
        return lines
    }

    private static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
