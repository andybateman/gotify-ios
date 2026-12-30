import SwiftUI

// Small things the screens share.

struct AppIcon: View {
    let model: AppModel
    let app: Int
    let size: CGFloat

    var body: some View {
        AsyncImage(url: model.iconURL(app)) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            // Fills the same square as a real icon, so apps without one still line up.
            Image(systemName: "bell.fill")
                .resizable().scaledToFit()
                .padding(size * 0.22)
                .foregroundStyle(.secondary)
                .background(Color(.secondarySystemFill))
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.22))
        .accessibilityHidden(true)
    }
}

extension Message.Level {
    /// The Android app's colours, near enough. The orange is deeper in light mode, where the system one washes out.
    var colour: Color? {
        switch self {
        case .quiet: nil
        case .normal: Color(UIColor { $0.userInterfaceStyle == .dark ? .systemOrange : UIColor(red: 0.79, green: 0.43, blue: 0, alpha: 1) })
        case .urgent: .red
        }
    }
}

extension Date {
    /// As short as it can be and still say when: the time today, the day this week, the date before that.
    var listTime: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return formatted(date: .omitted, time: .shortened) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: self), to: calendar.startOfDay(for: .now)).day ?? 7
        if days < 7 { return formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
        if calendar.isDate(self, equalTo: .now, toGranularity: .year) { return formatted(.dateTime.day().month(.abbreviated)) }
        return formatted(date: .numeric, time: .omitted)
    }
}

extension MessageText {
    /// The preview as one flowing paragraph. Each line break in a list row pushes another message off the screen.
    static func digest(_ message: Message) -> AttributedString {
        let text = preview(message)
        var result = AttributedString()
        var start = text.startIndex
        func take(to end: AttributedString.Index) {
            let line = text[start..<end]
            guard line.characters.contains(where: { !$0.isWhitespace }) else { return }
            if !result.characters.isEmpty { result += AttributedString(" ") }
            result += AttributedString(line)
        }
        for index in text.characters.indices where text.characters[index].isNewline {
            take(to: index)
            start = text.characters.index(after: index)
        }
        take(to: text.endIndex)
        return result
    }
}
