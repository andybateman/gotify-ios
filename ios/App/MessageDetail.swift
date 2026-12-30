import SwiftUI

struct MessageDetail: View {
    let model: AppModel
    let message: Message

    private var appName: String { model.apps[message.appid]?.name ?? "Gotify" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if !message.title.isEmpty { Text(message.title).font(.title3.bold()) }
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            sent
                            Spacer()
                            priority
                        }
                        VStack(alignment: .leading) {
                            sent
                            priority
                        }
                    }
                    .font(.footnote)
                }
                Text(MessageText.body(message)).textSelection(.enabled)
                if let url = message.clickURL {
                    Link(destination: url) {
                        Label("Open link", systemImage: "arrow.up.right.square").frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        // Who sent it goes in the bar, which was going to be there anyway.
        .navigationTitle(appName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    AppIcon(model: model, app: message.appid, size: 24)
                    Text(appName).font(.headline).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Delete", systemImage: "trash", role: .destructive) { Task { await model.delete(message) } }
            }
        }
    }

    @ViewBuilder private var sent: some View {
        if let date = message.date {
            Text(date, format: .dateTime.weekday().day().month().hour().minute()).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var priority: some View {
        if message.date != nil { // an alert's own copy doesn't carry its priority
            HStack(spacing: 4) {
                if message.level == .urgent {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityHidden(true)
                } else if let colour = message.level.colour {
                    Circle().fill(colour).frame(width: 8, height: 8)
                }
                Text(message.level == .urgent ? "Urgent, priority \(message.priority)" : "Priority \(message.priority)")
                    .foregroundStyle(message.level == .quiet ? .secondary : .primary)
            }
            .fontWeight(.medium)
        }
    }
}
