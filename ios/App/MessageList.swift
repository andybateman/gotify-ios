import SwiftUI

struct MessageList: View {
    let model: AppModel

    var body: some View {
        List {
            if let error = model.loadError {
                Label(error, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.red)
            }
            ForEach(model.timeline.messages) { message in
                NavigationLink(value: message) { MessageRow(model: model, message: message) }
                    // The chevron costs a word or two a line, and everyone knows a message opens.
                    .navigationLinkIndicatorVisibility(.hidden)
                    .listRowInsets(EdgeInsets(top: 7, leading: 14, bottom: 8, trailing: 14))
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
                    // A new identity each time, or SwiftUI only asks for the first extra page.
                    .id(model.timeline.messages.last?.id)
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

/// One message in as few lines as will still read well: a title with the time, then the gist.
struct MessageRow: View {
    let model: AppModel
    let message: Message
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .subheadline) private var iconSize = 30

    private var appName: String { model.apps[message.appid]?.name ?? "" }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Grows with the text, but not so far that it crowds the words out.
            AppIcon(model: model, app: message.appid, size: min(iconSize, 44))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                if textSize.isAccessibilitySize {
                    // Side by side, the time would squeeze the title down to a word a line.
                    // So who and when share the second line, and the message gets the rest to itself.
                    heading
                    byline.font(.subheadline).foregroundStyle(.secondary)
                    Text(MessageText.digest(message)).font(.subheadline).lineLimit(3)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        heading.frame(maxWidth: .infinity, alignment: .leading)
                        if let date = message.date {
                            Text(date.listTime).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    summary.font(.subheadline).lineLimit(2)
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
        .accessibilityLabel(spoken)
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
        .font(.subheadline.weight(.semibold))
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
    private var summary: Text {
        let body = Text(MessageText.digest(message))
        guard let sender else { return body }
        return Text("\(Text("\(sender) · ").fontWeight(.medium).foregroundStyle(.secondary))\(body)")
    }

    private var spoken: String {
        [message.level == .urgent ? "Urgent" : "", appName, message.title,
         String(MessageText.digest(message).characters), message.date?.listTime ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}
