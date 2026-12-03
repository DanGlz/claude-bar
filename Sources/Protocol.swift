import Foundation

func encodeUserMessage(_ text: String) -> String {
    let obj: [String: Any] = ["type": "user", "message": ["role": "user", "content": text]]
    let data = try! JSONSerialization.data(withJSONObject: obj)
    return String(decoding: data, as: UTF8.self)
}

enum ClaudeEvent: Equatable {
    case delta(String)
    case turnEnd(isError: Bool, text: String)
    case other
}

func parseLine(_ line: String) -> ClaudeEvent {
    guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
          let type = obj["type"] as? String else { return .other }
    switch type {
    case "stream_event":
        if let ev = obj["event"] as? [String: Any], ev["type"] as? String == "content_block_delta",
           let d = ev["delta"] as? [String: Any], d["type"] as? String == "text_delta",
           let t = d["text"] as? String { return .delta(t) }
    case "result":
        return .turnEnd(isError: obj["is_error"] as? Bool ?? false, text: obj["result"] as? String ?? "")
    default: break
    }
    return .other
}

struct LineBuffer {
    private var rest = ""
    mutating func feed(_ chunk: String) -> [String] {
        rest += chunk
        var parts = rest.components(separatedBy: "\n")
        rest = parts.removeLast()
        return parts.filter { !$0.isEmpty }
    }
}

/// The stored model reaches `--model`, so only these names pass; anything else falls back to sonnet.
func allowedModel(_ stored: String?) -> String {
    ["haiku", "sonnet", "opus"].contains(stored ?? "") ? stored! : "sonnet"
}

/// Opens a new chat in the Claude desktop app with `question` filled in — the same link the
/// app's own macOS Services entry uses. The app caps it at 16 KB, so we do too.
func claudeAppURL(question: String) -> URL? {
    var c = URLComponents(string: "claude://claude.ai/new")!
    c.queryItems = [URLQueryItem(name: "q", value: String(question.prefix(16_000))), URLQueryItem(name: "surface", value: "chat")]
    c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return c.url
}

/// The answer as paste-ready text: drops code-fence lines, backticks and `**` bold markers.
/// ponytail: only the markers Claude actually uses here; headings/italics stay as typed.
func plainText(_ markdown: String) -> String {
    markdown.components(separatedBy: "\n")
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        .joined(separator: "\n")
        .replacingOccurrences(of: "**", with: "")
        .replacingOccurrences(of: "`", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

/// A turn that streamed no tokens (e.g. `/cost`) still has its answer in the result text.
func answerFallback(streamed: String, result: String) -> String? {
    streamed.isEmpty && !result.isEmpty ? result : nil
}
