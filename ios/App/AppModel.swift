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

    private(set) var gotifyURL = UserDefaults.standard.string(forKey: "gotifyURL") ?? ""
    private(set) var ipushURL = UserDefaults.standard.string(forKey: "ipushURL") ?? ""
    private(set) var clientToken = ((try? Keychain.read(.clientToken)) ?? nil).map { String(decoding: $0, as: UTF8.self) } ?? ""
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
    /// The full list, put aside while one app's messages are showing.
    private var everything = Timeline()
    /// The server and token the messages on screen came from.
    private var connection: [String] = []

    var isSetUp: Bool { api != nil }

    /// Alerts won't arrive, and that's worth a mark outside Settings.
    var pushIsBroken: Bool {
        switch push {
        case .denied, .failed: true
        case .notSetUp, .working, .registered: false
        }
    }

    private var api: GotifyAPI? { Self.connect(gotifyURL, ipushURL, clientToken) }

    static func canConnect(_ gotify: String, _ ipush: String, _ token: String) -> Bool {
        connect(gotify, ipush, token) != nil
    }

    private static func connect(_ gotify: String, _ ipush: String, _ token: String) -> GotifyAPI? {
        guard !token.isEmpty, let gotify = server(gotify), let ipush = server(ipush) else { return nil }
        return GotifyAPI(gotify: gotify, ipush: ipush, clientToken: token)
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
        connection = [gotifyURL, clientToken]
        restore()
    }

    /// Last time's messages, to read while Gotify is asked for this time's.
    private func restore() {
        guard let api, let saved = Snapshot.load(server: api.gotify),
              let page = try? JSONDecoder().decode(MessagePage.self, from: saved.messages),
              let apps = try? JSONDecoder().decode([GotifyApp].self, from: saved.apps)
        else { return }
        timeline.refresh(page, newestAtRequest: 0)
        self.apps = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
    }

    /// A different server, or a different user on the same one: nothing on screen belongs to it.
    private func forget() {
        Snapshot.clear()
        (timeline, everything, apps, path) = (Timeline(), Timeline(), [:], [])
        filter = nil
        hasLoaded = false
        loadError = nil
    }

    func save(gotify: String, ipush: String, token: String) async {
        (gotifyURL, ipushURL) = (gotify, ipush)
        clientToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(gotifyURL, forKey: "gotifyURL")
        UserDefaults.standard.set(ipushURL, forKey: "ipushURL")
        do {
            try Keychain.write(Data(clientToken.utf8), to: .clientToken)
        } catch {
            push = .failed(error.localizedDescription)
            return
        }
        if connection != [gotifyURL, clientToken] {
            connection = [gotifyURL, clientToken]
            forget()
        }
        session += 1
        push = .notSetUp // so the button is seen to do something, even if we were registered already
        await start()
    }

    /// Runs on every return to the app and not just at launch. Apple can change our number, and iPush can lose it.
    /// Either way, this is the call back.
    func start() async {
        guard isSetUp else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["GOTIFY_DEMO_URL"] != nil { return }
        #endif
        if push != .registered { push = .working } // no need to flicker when all is well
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
        let (filter, newest, session) = (filter, timeline.newestID, session)
        do {
            async let messages = api.messageData(app: filter)
            async let apps = api.applicationData()
            let (messageData, appData) = try await (messages, apps)
            let newPage = try JSONDecoder().decode(MessagePage.self, from: messageData)
            let newApps = try JSONDecoder().decode([GotifyApp].self, from: appData)
            guard session == self.session else { return } // these are the old server's
            if filter == nil { Snapshot(server: api.gotify, messages: messageData, apps: appData).save() }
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

    /// Fetches the next page, and keeps trying while the spinner is on screen: it only asks once per page.
    func loadOlder() async {
        guard let last = timeline.messages.last else { return }
        let (filter, session) = (filter, session)
        while !Task.isCancelled, let api, timeline.hasMore {
            do {
                let page = try await api.messages(app: filter, since: last.id)
                // The list may have moved on while we waited. If so, a new spinner has already asked for the right page.
                guard filter == self.filter, session == self.session, timeline.messages.last?.id == last.id else { return }
                timeline.append(older: page)
                loadError = nil
                return
            } catch {
                guard !Task.isCancelled else { return }
                loadError = error.localizedDescription
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    func show(only app: Int?) async {
        guard app != filter else { return }
        if filter == nil { everything = timeline }
        filter = app
        // Start with what's here already. The refresh fills in the rest.
        timeline = app.map { everything.only($0) } ?? everything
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
        everything.delete(message)
        path.removeAll { $0.id == message.id }
        do {
            try await api.delete(message)
        } catch {
            if filter == nil || filter == message.appid { timeline.undoDelete(message) }
            everything = Timeline() // it may not know where this one goes, so fetch it afresh next time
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
