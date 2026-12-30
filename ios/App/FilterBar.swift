import SwiftUI

/// The apps along the bottom, one tap each, with Settings on the end.
struct FilterBar: View {
    let model: AppModel
    let openSettings: () -> Void

    private var apps: [GotifyApp] {
        model.apps.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        HStack(spacing: 8) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        chip(nil, name: "All")
                        ForEach(apps) { chip($0.id, name: $0.name) }
                    }
                    .padding(4)
                }
                .scrollIndicators(.hidden)
                // The chosen app may be well off to the right. Bring it where it can be seen.
                .onChange(of: model.filter) { withAnimation { scroll.scrollTo(model.filter ?? 0, anchor: .center) } }
            }
            .clipShape(.capsule)
            .background { glass(.capsule) }

            Button(action: openSettings) {
                Image(systemName: "gear").font(.title3).frame(width: 52, height: 52).contentShape(.circle)
                    // Alerts that stop arriving are easy to miss, so somebody has to say something.
                    .overlay(alignment: .topTrailing) {
                        if model.pushIsBroken {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.footnote).foregroundStyle(.white, .red).padding(8)
                        }
                    }
            }
            .buttonStyle(.plain)
            .background { glass(.circle) }
            .accessibilityLabel(model.pushIsBroken ? "Settings, alerts aren't working" : "Settings")
            .accessibilityShowsLargeContentViewer { Label("Settings", systemImage: "gear") }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        // Bars stop growing here, as the system's own do. A long press shows the label full size.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Behind the labels rather than around them: inside the glass the chosen chip washes out to grey.
    /// Tinted, so rows sliding underneath don't compete with the names.
    private func glass(_ shape: some Shape) -> some View {
        Color.clear.glassEffect(.regular.tint(Color(.systemBackground).opacity(0.7)), in: shape)
    }

    private func chip(_ app: Int?, name: String) -> some View {
        let selected = model.filter == app
        return Button {
            // Tapping the chosen app again goes back to the lot.
            Task { await model.show(only: selected ? nil : app) }
        } label: {
            HStack(spacing: 6) {
                if let app { AppIcon(model: model, app: app, size: 22) }
                Text(name).lineLimit(1)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
            .padding(.horizontal, 12)
            .frame(minWidth: 52, minHeight: 44)
            // Solid against clear, so the choice shows without leaning on a colour.
            .background(selected ? Color.primary : Color.clear, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .id(app ?? 0)
        .accessibilityLabel(app == nil ? "All apps" : name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Text(name) }
    }
}
