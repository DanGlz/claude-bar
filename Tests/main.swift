import Foundation

// encode round-trip, tricky text
let tricky = "He said \"hi\"\\ \n line2 🎉"
let obj = try! JSONSerialization.jsonObject(with: Data(encodeUserMessage(tricky).utf8)) as! [String: Any]
precondition(obj["type"] as? String == "user")
let msg = obj["message"] as! [String: Any]
precondition(msg["role"] as? String == "user" && msg["content"] as? String == tricky)
precondition(!encodeUserMessage(tricky).contains("\n"))

// parse
precondition(parseLine(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"ok"}}}"#) == .delta("ok"))
precondition(parseLine(#"{"type":"result","subtype":"success","is_error":false,"result":"ok"}"#) == .turnEnd(isError: false, text: "ok"))
precondition(parseLine(#"{"type":"result","is_error":true,"result":"Not logged in"}"#) == .turnEnd(isError: true, text: "Not logged in"))
precondition(parseLine(#"{"type":"system","subtype":"init"}"#) == .other)
precondition(parseLine("not json") == .other)

// line buffer: split mid-line
var buf = LineBuffer()
precondition(buf.feed(#"{"a":"#) == [])
precondition(buf.feed("1}\n{\"b\":2}\n{\"c\"") == [#"{"a":1}"#, #"{"b":2}"#])
precondition(buf.feed(":3}\n\n") == [#"{"c":3}"#])

// session
func waitUntil(_ cond: () -> Bool) {
    let end = Date() + 5
    while !cond() {
        if Date() > end { preconditionFailure("waitUntil timed out") }
        RunLoop.main.run(until: Date() + 0.05)
    }
}
precondition(ClaudeSession.findClaude(candidates: ["/nonexistent", "/bin/cat"]) == "/bin/cat")
precondition(ClaudeSession.findClaude(candidates: ["/nonexistent"]) == nil)

let fake = FileManager.default.currentDirectoryPath + "/Tests/fake-claude.sh"  // absolute: Session runs in temp dir
var events: [ClaudeEvent] = []; var exitMsg: String?
let s = ClaudeSession(model: "sonnet", executable: fake,
                      onEvent: { events.append($0) }, onExit: { exitMsg = $0 })
s.send("one"); precondition(s.isBusy)
s.send("ignored while busy")
waitUntil { events.contains(.turnEnd(isError: false, text: "hi")) }
precondition(!s.isBusy && events.filter { $0 == .delta("hi") }.count == 1)
s.send("CRASH")
waitUntil { exitMsg != nil }
precondition(exitMsg!.contains("boom"))

var missing: String?
_ = ClaudeSession(model: "sonnet", executable: nil, onEvent: { _ in }, onExit: { missing = $0 })
waitUntil { missing != nil }
precondition(missing!.contains("not found"))

var stoppedExit = false
let s2 = ClaudeSession(model: "sonnet", executable: fake, onEvent: { _ in }, onExit: { _ in stoppedExit = true })
s2.stop(); RunLoop.main.run(until: Date() + 0.5)
precondition(!stoppedExit)

// send after death: dead session, and child dead while `running` is still true
s.send("again"); precondition(!s.isBusy)
var deadExit: String?
let s3 = ClaudeSession(model: "sonnet", executable: fake, onEvent: { _ in }, onExit: { deadExit = $0 })
kill(s3.childPID, SIGKILL); Thread.sleep(forTimeInterval: 0.3)  // main queue not drained
s3.send("x"); precondition(!s3.isBusy)
waitUntil { deadExit != nil }

// model allowlist + no-token turn fallback
precondition(allowedModel(nil) == "sonnet" && allowedModel("bogus") == "sonnet" && allowedModel("Opus") == "sonnet")
precondition(["haiku", "sonnet", "opus"].allSatisfy { allowedModel($0) == $0 })
precondition(answerFallback(streamed: "", result: "cost") == "cost")
precondition(answerFallback(streamed: "hi", result: "hi") == nil && answerFallback(streamed: "", result: "") == nil)

// open-in-Claude deep link: same format the Claude app's own Services menu uses; + and & must survive
let u = claudeAppURL(question: "a+b & c?")!
precondition(u.scheme == "claude" && u.host == "claude.ai" && u.path == "/new")
let q = URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!
precondition(q.first { $0.name == "q" }?.value == "a+b & c?" && q.first { $0.name == "surface" }?.value == "chat")
precondition(!u.absoluteString.contains("+"))  // a literal + would read back as a space

// plain-text copy: no backticks, bold markers or code fences; snake_case, a*b and (parens) survive
precondition(plainText("Run `ls -la` **now**") == "Run ls -la now")
precondition(plainText("```bash\nls -la\n```") == "ls -la")
precondition(plainText("  ```\nmy_var = a*b (x)\n```  \n") == "my_var = a*b (x)")

if CommandLine.arguments.contains("--live") {
    var liveText = ""; var done = false
    let live = ClaudeSession(model: "haiku", executable: ClaudeSession.findClaude(),
                             onEvent: { if case .delta(let t) = $0 { liveText += t } else if case .turnEnd = $0 { done = true } },
                             onExit: { print("live exit: \($0)"); done = true })
    live.send("Reply with just: pong")
    let end = Date() + 90
    while !done && Date() < end { RunLoop.main.run(until: Date() + 0.05) }
    print(liveText)
    live.stop()
    exit(0)
}
print("ALL CHECKS PASSED")
