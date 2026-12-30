// Checks the list, date and Markdown logic. Runs on a Mac or in Actions without a simulator:
//   swiftc ios/Tests/main.swift ios/App/{Models,Timeline,MessageText,Snapshot}.swift ios/Shared/PushMessage.swift -o /tmp/t && /tmp/t
import Foundation

var failures = 0
func expect<T: Equatable>(_ got: T, _ want: T, _ what: String) {
    if got == want { print("ok    \(what)") } else { failures += 1; print("FAIL  \(what): got \(got), wanted \(want)") }
}
func decode<T: Decodable>(_ json: String) -> T { try! JSONDecoder().decode(T.self, from: Data(json.utf8)) }
func msg(_ id: Int, app: Int = 1) -> Message { Message(id: id, appid: app, title: "", message: "") }
func page(_ ids: [Int], more: Bool) -> MessagePage {
    MessagePage(messages: ids.map { msg($0) }, paging: .init(next: more ? "/message?since=1" : nil))
}
func ids(_ t: Timeline) -> [Int] { t.messages.map(\.id) }

var t = Timeline()
t.refresh(page([9, 8, 7], more: true), newestAtRequest: 0)
t.append(older: page([6, 5, 4], more: true))
expect(ids(t), [9, 8, 7, 6, 5, 4], "older page joins on")
t.refresh(page([10, 9, 7], more: true), newestAtRequest: 9)
expect(ids(t), [10, 9, 7, 6, 5, 4], "refresh adds new, drops one deleted elsewhere, keeps scrolled history")
let asked = t.newestID
t.insert(msg(11))
t.insert(msg(11))
t.refresh(page([10, 9, 7], more: true), newestAtRequest: asked)
expect(ids(t).first, 11, "live message survives a page asked for before it")
t.refresh(page([10, 9, 7], more: true), newestAtRequest: 11)
expect(ids(t).first, 10, "newest one deleted elsewhere goes at the next refresh")
t.refresh(page([50, 49, 48], more: true), newestAtRequest: 10)
expect(ids(t), [50, 49, 48], "a gap drops old history rather than hiding the hole")
expect(t.hasMore, true, "and it can be scrolled to again")
t.delete(msg(49))
t.refresh(page([50, 49, 48], more: false), newestAtRequest: 50)
expect(ids(t), [50, 48], "a deleted message can't come back in a slow page")
t.undoDelete(msg(49))
expect(ids(t), [50, 49, 48], "a failed delete goes back in its place")
t.refresh(page([], more: false), newestAtRequest: 50)
expect(ids(t), [], "emptied elsewhere")

var all = Timeline()
all.refresh(MessagePage(messages: [msg(9), msg(8, app: 2), msg(7), msg(6, app: 2)], paging: .init(next: "/x")), newestAtRequest: 0)
var two = all.only(2)
expect(ids(two), [8, 6], "one app's share of the list")
expect(two.hasMore, true, "and there may be more of it")
two.refresh(MessagePage(messages: [msg(10, app: 2), msg(8, app: 2)], paging: .init(next: "/x")), newestAtRequest: 8)
expect(ids(two), [10, 8, 6], "the server's page joins on to it")
expect(all.only(3).hasMore, false, "no spinner under an empty list")

let full: Message = decode(#"{"id":1,"appid":2,"message":"x","title":"T","priority":8,"date":"2026-12-30T15:32:01.123456789+13:00","extras":{"client::display":{"contentType":"text/markdown"},"client::notification":{"click":{"url":"https://a.nz/b"}}}}"#)
expect(full.date, Date(timeIntervalSince1970: 1_798_597_921), "nine decimals and a time zone")
expect(full.isMarkdown, true, "markdown flag")
expect(full.clickURL?.absoluteString, "https://a.nz/b", "click link")
expect(full.level, .urgent, "priority 8 is urgent")
let odd: Message = decode(#"{"id":1,"appid":2,"message":"x","date":"2026-12-30T02:32:01Z","extras":{"client::display":"nonsense","other":[1]}}"#)
expect(odd.isMarkdown, false, "odd extras don't lose the message")
expect(odd.date, full.date, "UTC date")

func text(_ a: AttributedString) -> String { String(a.characters) }
let md = MessageText.markdown("# Backup\n- **4tb** done\n  * [log](https://a.nz)\n```\n- raw *text*\n```\nend_of_file_name")
expect(text(md), "Backup\n• 4tb done\n  • log\n- raw *text*\nend_of_file_name", "markdown blocks")
expect(md.runs.compactMap(\.link).count, 1, "markdown link")
let plain = MessageText.plain("🐹 see https://a.nz/x **now**")
expect(text(plain), "🐹 see https://a.nz/x **now**", "plain text is left alone")
expect(plain.runs.compactMap(\.link).first?.absoluteString, "https://a.nz/x", "plain link found after an emoji")

let logged: Message = decode(#"{"id":1,"appid":2,"message":"One\n\n  \nsee https://a.nz/x"}"#)
expect(text(MessageText.digest(logged)), "One see https://a.nz/x", "digest runs lines together")
expect(MessageText.digest(logged).runs.compactMap(\.link).count, 0, "digest has no links to tap by mistake")
let marked: Message = decode(##"{"id":1,"appid":2,"message":"# Backup\n\n- **4tb** [log](https://a.nz)","extras":{"client::display":{"contentType":"text/markdown"}}}"##)
expect(text(MessageText.digest(marked)), "Backup • 4tb log", "digest of Markdown")
expect(MessageText.digest(marked).runs.compactMap(\.link).count, 0, "with its links off too")

let file = FileManager.default.temporaryDirectory.appending(path: "gotify-test-\(UUID()).json")
let (home, away) = (URL(string: "https://a.nz")!, URL(string: "https://b.nz")!)
Snapshot(server: home, messages: Data("m".utf8), apps: Data("a".utf8)).save(to: file)
expect(Snapshot.load(server: home, from: file)?.messages, Data("m".utf8), "saved messages come back")
expect(Snapshot.load(server: away, from: file) == nil, true, "but not for another server")
Snapshot.clear(file)
expect(Snapshot.load(server: home, from: file) == nil, true, "and not once cleared")

// Sealed by iPush's own build_payload. If either end changes the recipe, it shows here and not on the lock screen.
let seal = "AAAAAAAAAAAAAAAAdZ7cupcWo4okiItUaFz4/fB5dmAEoUJb6erf5ufFfXQMPoXXX4LLJB/jU5ikvRovzmJj3FlTDcAi003j4UAhiskbVm+xvTmMtqkjWIadauRqYTorZwmdMe9hg6L//Tt5"
let opened = try? PushMessage(sealed: seal, key: Data(0..<32))
expect([opened?.title, opened?.message], ["Backups", "Kererū on the line 🐹"], "opens what iPush seals")
expect([opened?.id, opened?.appid], [7, 3], "and knows which message it was")

exit(failures == 0 ? 0 : 1)
