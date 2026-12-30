import SwiftUI

struct SettingsView: View {
    let model: AppModel
    // Typed here first and handed over on Save, so a half-typed address never gets the token.
    // Draft dodging, the good kind.
    @State private var gotify: String
    @State private var ipush: String
    @State private var token: String
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Density.key) private var density = Density.compact

    init(model: AppModel) {
        self.model = model
        _gotify = State(initialValue: model.gotifyURL)
        _ipush = State(initialValue: model.ipushURL)
        _token = State(initialValue: model.clientToken)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Servers") {
                    field("Gotify") { TextField("https://…", text: $gotify).keyboardType(.URL) }
                    field("iPush") { TextField("https://…", text: $ipush).keyboardType(.URL) }
                    field("Gotify client token") { SecureField("Required", text: $token) }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                Section("Push") {
                    status
                    Button("Save and register") { Task { await model.save(gotify: gotify, ipush: ipush, token: token) } }
                        .disabled(!AppModel.canConnect(gotify, ipush, token) || model.push == .working)
                }
                Section("Message list") {
                    Picker("Spacing", selection: $density) {
                        ForEach(Density.allCases) { Text($0.name).tag($0) }
                    }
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
