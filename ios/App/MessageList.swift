import SwiftUI

struct MessageList: View {
    let model: AppModel
    @AppStorage(Density.key) private var density = Density.compact

    var body: some View {
        List {
            if let error = model.loadError {
                // Red on the symbol only: small red print on white is hard to read, and this line is worth reading.
                Label { Text(error) } icon: { Image(systemName: "wifi.exclamationmark").foregroundStyle(.red) }
                    .font(.footnote)
            }
            ForEach(model.timeline.messages) { message in
                NavigationLink(value: message) { MessageRow(model: model, message: message, density: density) }
                    // The chevron costs a word or two a line, and everyone knows a message opens.
                    .navigationLinkIndicatorVisibility(.hidden)
                    .listRowInsets(EdgeInsets(top: density.padding, leading: 14, bottom: density.padding + 1, trailing: 14))
                    // Only in the full list: one app's alerts can all be urgent, and an all-red screen warns of nothing.
                    .listRowBackground(message.level == .urgent && model.filter == nil ? Color.red.opacity(0.1) : Color.clear)
                    // No full swipe: this deletes from the server, so it takes a deliberate tap.
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) { Task { await model.delete(message) } }
                    }
            }
            if model.timeline.hasMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    // A new identity each time, or SwiftUI only asks for the first extra page. The filter is part of
                    // who this spinner is: the same last message in a different list is a different question.
                    .id("\(model.filter ?? 0)-\(model.timeline.messages.last?.id ?? 0)")
                    .task { await model.loadOlder() }
            }
        }
        .listStyle(.plain)
        .animation(.default, value: model.timeline.messages.map(\.id))
        .refreshable { await model.refresh() }
        .overlay {
            if model.timeline.messages.isEmpty && model.loadError == nil {
                if model.isSetUp && !model.hasLoaded {
                    ProgressView()
                } else {
                    ContentUnavailableView(emptyTitle, systemImage: "bell")
                }
            }
        }
    }

    private var emptyTitle: String {
        model.filter.flatMap { model.apps[$0]?.name }.map { "No messages from \($0)" } ?? "No messages"
    }
}

/// One message: a title with the time, then the gist. The density says how much of it, and how tightly packed.
struct MessageRow: View {
    let model: AppModel
    let message: Message
    let density: Density
    @Environment(\.dynamicTypeSize) private var textSize
    /// How far text is scaled, as a percentage. It gets rounded to the nearest pixel, so scaling from 1 would be lumpy.
    @ScaledMetric(relativeTo: .subheadline) private var textScale: CGFloat = 100

    private var appName: String { model.apps[message.appid]?.name ?? "" }

    var body: some View {
        // Worked out once and served twice, to the eye and to VoiceOver. Nobody enjoys digesting the same thing twice.
        let digest = MessageText.digest(message)
        HStack(alignment: .top, spacing: 10) {
            // Grows with the text, but not so far that it crowds the words out.
            AppIcon(model: model, app: message.appid, size: min(density.iconSize * textScale / 100, max(density.iconSize, 44)))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: density.lineGap) {
                if textSize.isAccessibilitySize {
                    // Side by side, the time would squeeze the title down to a word a line.
                    // So who and when share the second line, and the message gets the rest to itself.
                    heading
                    byline.font(.subheadline).foregroundStyle(.secondary)
                    Text(digest).font(density.font).lineLimit(max(density.summaryLines, 3))
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        heading.frame(maxWidth: .infinity, alignment: .leading)
                        if let date = message.date {
                            Text(date.listTime).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    summary(digest).font(density.font).lineLimit(density.summaryLines)
                }
            }
        }
        .overlay(alignment: .leading) {
            // Urgent only: when nearly every message has a bar, a bar means nothing.
            if message.level == .urgent {
                Capsule().fill(.red).frame(width: 4).offset(x: -10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(digest))
    }

    private var heading: some View {
        let title = message.title.isEmpty ? appName : message.title
        return Group {
            // A shape as well as a colour, for eyes that don't tell red from orange.
            if message.level == .urgent {
                Text("\(Text(Image(systemName: "exclamationmark.triangle.fill")).foregroundStyle(.red)) \(title)")
            } else {
                Text(title)
            }
        }
        .font(density.font.weight(.semibold))
        .lineLimit(2)
    }

    /// Nothing to add when the heading or the filter has already said which app.
    private var sender: String? {
        message.title.isEmpty || model.filter != nil || appName.isEmpty ? nil : appName
    }

    private var byline: Text {
        Text([sender, message.date?.listTime].compactMap { $0 }.joined(separator: " · "))
    }

    /// The app's name leads the text, chat-list style, rather than taking a line of its own.
    private func summary(_ digest: AttributedString) -> Text {
        let body = Text(digest)
        guard let sender else { return body }
        return Text("\(Text("\(sender) · ").fontWeight(.medium).foregroundStyle(.secondary))\(body)")
    }

    private func spoken(_ digest: AttributedString) -> String {
        [message.level == .urgent ? "Urgent" : "", appName, message.title,
         String(digest.characters), message.date?.listTime ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}
