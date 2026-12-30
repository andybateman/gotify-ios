import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Servers") {
                    field("Gotify") { TextField("https://…", text: $model.gotifyURL).keyboardType(.URL) }
                    field("iPush") { TextField("https://…", text: $model.ipushURL).keyboardType(.URL) }
                    field("Gotify client token") { SecureField("Required", text: $model.clientToken) }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                Section("Push") {
                    status
                    Button("Save and register") { Task { await model.save() } }
                        .disabled(!model.isSetUp || model.push == .working)
                }
                // Answers "am I on the new one?" without a trip to Xcode.
                Section {} footer: {
                    Text(version)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(release) (\(build))"
    }

    /// The name stays put above the box. A placeholder vanishes as soon as there's something to label.
    private func field(_ name: String, @ViewBuilder input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            input().accessibilityLabel(name)
        }
    }

    @ViewBuilder private var status: some View {
        switch model.push {
        case .notSetUp: state("Not set up", "bell.slash", .secondary)
        case .working: state("Registering…", "hourglass", .secondary)
        case .registered: state("Registered with iPush", "checkmark.circle.fill", .green)
        case .denied: state("Notifications are off in iOS Settings", "bell.slash.fill", .red)
        case .failed(let why): state(why, "exclamationmark.triangle.fill", .red)
        }
    }

    /// The colour goes on the symbol only: green and red text is hard to read on white.
    private func state(_ text: String, _ symbol: String, _ colour: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(colour) }
    }
}
