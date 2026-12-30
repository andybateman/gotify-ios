import Foundation

/// Turns a message body into styled text.
enum MessageText {
    static func body(_ message: Message) -> AttributedString {
        message.isMarkdown ? markdown(message.message) : plain(message.message)
    }

    /// For the list: links keep quiet, so tapping a row opens the message and not somebody's website.
    static func preview(_ message: Message) -> AttributedString {
        var text = body(message)
        text.link = nil
        return text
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
        var result = AttributedString()
        for (index, line) in lines.enumerated() {
            if index > 0 { result += AttributedString("\n") }
            result += line
        }
        return result
    }

    private static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
