import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var showSettings = false
    @Environment(\.scenePhase) private var phase

    private struct Listening: Equatable { let active: Bool, session: Int }

    /// A glance at Notification Centre only makes the app inactive. Hang up when it really leaves, not when it blinks.
    private var onScreen: Bool { phase != .background }

    var body: some View {
        NavigationStack(path: $model.path) {
            MessageList(model: model)
                // No title bar: every point of height belongs to messages, and the controls sit under a thumb.
                .safeAreaBar(edge: .bottom) { FilterBar(model: model) { showSettings = true } }
                // Empty, but it gives the list something to fade under behind the clock.
                .safeAreaBar(edge: .top) { Color.clear.frame(height: 0) }
                .scrollEdgeEffectStyle(.hard, for: .top)
                .navigationTitle("Gotify")
                .toolbarVisibility(.hidden, for: .navigationBar)
                .navigationDestination(for: Message.self) { MessageDetail(model: model, message: $0) }
        }
        .sheet(isPresented: $showSettings) { SettingsView(model: model) }
        .alert("Couldn't delete", isPresented: .init(get: { model.deleteError != nil }, set: { _ in model.deleteError = nil })) {
        } message: {
            Text(model.deleteError ?? "")
        }
        .task { showSettings = !model.isSetUp }
        .task(id: onScreen) {
            if onScreen { await model.start() }
        }
        // Leaving the app cancels this, and coming back starts it again.
        .task(id: Listening(active: onScreen, session: model.session)) {
            if onScreen { await model.listen() }
        }
    }
}
