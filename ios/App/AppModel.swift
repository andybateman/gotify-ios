import Security
import SwiftUI
import UserNotifications

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    enum Push: Equatable {
        case notSetUp, working, registered, denied
        case failed(String)
    }

    var gotifyURL = UserDefaults.standard.string(forKey: "gotifyURL") ?? ""
    var ipushURL = UserDefaults.standard.string(forKey: "ipushURL") ?? ""
    var clientToken = ((try? Keychain.read(.clientToken)) ?? nil).map { String(decoding: $0, as: UTF8.self) } ?? ""
    private(set) var push = Push.notSetUp
    private(set) var timeline = Timeline()
    private(set) var apps: [Int: GotifyApp] = [:]
    private(set) var loadError: String?
    private(set) var hasLoaded = false
    /// Goes up when the settings change, which restarts the live stream.
    private(set) var session = 0
    /// Show one app's messages only.
    private(set) var filter: Int?
    /// What's open on top of the list. An alert puts its message here.
    var path: [Message] = []
    var deleteError: String?
    private var loadingOlder = false

    var isSetUp: Bool { api != nil }

    private var api: GotifyAPI? {
        guard !clientToken.isEmpty, let gotify = Self.server(gotifyURL), let ipush = Self.server(ipushURL)
        else { return nil }
        return GotifyAPI(gotify: gotify, ipush: ipush, clientToken: clientToken)
    }

    private static func server(_ text: String) -> URL? {
        guard let url = URL(string: text), url.host() != nil else { return nil }
        #if DEBUG
        if url.host() == "localhost" { return url } // dev/fake_gotify.py
        #endif
        return url.scheme == "https" ? url : nil // tokens travel in the headers
    }

    init() {
        #if DEBUG
        // Lets the simulator run against dev/fake_gotify.py without touching the saved settings.
        if let demo = ProcessInfo.processInfo.environment["GOTIFY_DEMO_URL"] {
            (gotifyURL, ipushURL, clientToken) = (demo, demo, "demo")
        }
        #endif
    }

    func save() async {
        clientToken = clientToken.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(gotifyURL, forKey: "gotifyURL")
        UserDefaults.standard.set(ipushURL, forKey: "ipushURL")
        do {
            try Keychain.write(Data(clientToken.utf8), to: .clientToken)
        } catch {
            push = .failed(error.localizedDescription)
            return
        }
        session += 1
        await start()
    }

    /// Runs at every launch: Apple can change the device token, so iPush needs the current one each time.
    func start() async {
        guard isSetUp else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["GOTIFY_DEMO_URL"] != nil { return }
        #endif
        push = .working
        do {
            guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) else {
                push = .denied
                return
            }
            UIApplication.shared.registerForRemoteNotifications() // the answer comes back through AppDelegate
        } catch {
            push = .failed(error.localizedDescription)
        }
    }

    func refresh() async {
        guard let api else { return }
        let (filter, newest) = (filter, timeline.newestID)
        do {
            async let page = api.messages(app: filter)
            async let apps = api.applications()
            let (newPage, newApps) = try await (page, apps)
            self.apps = Dictionary(uniqueKeysWithValues: newApps.map { ($0.id, $0) })
            Task { await IconSync.run(newApps) { api.iconURL($0) } }
            guard filter == self.filter else { return } // the filter changed while we waited
            timeline.refresh(newPage, newestAtRequest: newest)
            loadError = nil
            hasLoaded = true
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
        }
    }

    func iconURL(_ app: Int) -> URL? {
        apps[app].flatMap { api?.iconURL($0) }
    }

    func loadOlder() async {
        guard let api, !loadingOlder, timeline.hasMore, let last = timeline.messages.last else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        let filter = filter
        do {
            let page = try await api.messages(app: filter, since: last.id)
            if filter == self.filter { timeline.append(older: page) }
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
        }
    }

    func show(only app: Int?) async {
        guard app != filter else { return }
        filter = app
        timeline = Timeline()
        hasLoaded = false
        await refresh()
    }

    /// Runs for as long as the app is on screen, reconnecting as needed.
    func listen() async {
        var delay = 1
        while !Task.isCancelled, let api {
            await refresh()
            do {
                for try await event in api.stream() {
                    switch event {
                    case .opened:
                        delay = 1
                        await refresh() // picks up anything sent while we were connecting
                    case .message(let message):
                        if filter == nil || filter == message.appid { timeline.insert(message) }
                    }
                }
            } catch {}
            try? await Task.sleep(for: .seconds(delay))
            delay = min(delay * 2, 30)
        }
    }

    /// Deletes from Gotify itself, so it goes everywhere. The row goes first and comes back if Gotify says no.
    func delete(_ message: Message) async {
        guard let api else { return }
        timeline.delete(message)
        path.removeAll { $0.id == message.id }
        do {
            try await api.delete(message)
        } catch {
            if filter == nil || filter == message.appid { timeline.undoDelete(message) }
            deleteError = error.localizedDescription
        }
    }

    /// An alert was tapped. `fallback` is the alert's own text, which will do if Gotify can't be reached.
    func open(_ fallback: Message) async {
        if let known = timeline.messages.first(where: { $0.id == fallback.id }) {
            path = [known]
            return
        }
        path = [fallback]
        if let full = try? await api?.message(fallback.id), path == [fallback] { path = [full] }
    }

    func received(deviceToken: Data) async {
        guard let api else { return }
        do {
            try await api.register(deviceToken: deviceToken, key: pushKey())
            push = .registered
        } catch {
            push = .failed(error.localizedDescription)
        }
    }

    func registrationFailed(_ error: Error) {
        push = .failed(error.localizedDescription)
    }

    /// Made once on this phone. iPush gets a copy over Tailscale; Apple never sees it.
    private func pushKey() throws -> Data {
        if let key = try Keychain.read(.pushKey) { return key }
        var key = Data(count: 32)
        let status = key.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard status == errSecSuccess else { throw Keychain.Failure(status: status) }
        try Keychain.write(key, to: .pushKey)
        return key
    }
}
