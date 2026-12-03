import Foundation

let kSystemPrompt = "You are a quick-answer assistant inside a small floating bar on the user's Mac. Answer concisely. Use Markdown sparingly (bold, inline code, short lists). Give one best answer — never a menu of options, versions or alternatives unless the user asks for them. For rewrite, rephrase, fix or translate requests, reply with only the resulting text: no preamble, no quotes, no explanation."

final class ClaudeSession {
    static let defaultCandidates = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                                    NSHomeDirectory() + "/.local/bin/claude",
                                    NSHomeDirectory() + "/.claude/local/claude"]

    static func findClaude(candidates: [String] = defaultCandidates) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // A write to a dead child must not kill the app: ignore SIGPIPE once, process-wide.
    private static let ignoreSigpipe: Void = { signal(SIGPIPE, SIG_IGN); return }()

    private(set) var isBusy = false
    var childPID: Int32 { process.processIdentifier }
    private let process = Process()
    private let stdin = Pipe()
    private var running = false
    private var stopped = false

    init(model: String, executable: String?,
         onEvent: @escaping (ClaudeEvent) -> Void, onExit: @escaping (String) -> Void) {
        _ = ClaudeSession.ignoreSigpipe
        guard let executable else {
            DispatchQueue.main.async { onExit("claude not found — install Claude Code") }
            return
        }
        let out = Pipe(), err = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                             "--include-partial-messages", "--verbose", "--model", model,
                             "--tools", "", "--strict-mcp-config", "--setting-sources", "",
                             "--system-prompt", kSystemPrompt]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = stdin
        process.standardOutput = out
        process.standardError = err

        // Raw bytes are buffered and decoded only up to the last newline, so a
        // multi-byte character split across reads is never corrupted.
        var pending = Data()
        var lines = LineBuffer()
        out.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil; return }
            pending.append(chunk)
            guard let nl = pending.lastIndex(of: 0x0A) else { return }
            let text = String(decoding: pending[pending.startIndex...nl], as: UTF8.self)
            pending = Data(pending[(nl + 1)...])
            let events = lines.feed(text).map(parseLine).filter { $0 != .other }
            if events.isEmpty { return }
            DispatchQueue.main.async {
                if self.stopped { return }  // a stopped session's late tokens must not reach the UI
                for e in events {
                    if case .turnEnd = e { self.isBusy = false }
                    onEvent(e)
                }
            }
        }
        process.terminationHandler = { [weak self] _ in
            let errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let code = self?.process.terminationStatus ?? -1
            DispatchQueue.main.async {
                guard let self, !self.stopped else { return }
                self.running = false
                self.isBusy = false
                onExit(errText.isEmpty ? "Claude exited (code \(code))" : String(errText.suffix(300)))
            }
        }
        do { try process.run(); running = true }
        catch { DispatchQueue.main.async { onExit("Could not start claude: \(error.localizedDescription)") } }
    }

    func send(_ text: String) {
        guard running, process.isRunning, !isBusy else { return }
        isBusy = true
        do { try stdin.fileHandleForWriting.write(contentsOf: Data((encodeUserMessage(text) + "\n").utf8)) }
        catch { isBusy = false }  // exit is reported by the termination handler
    }

    func stop() {
        stopped = true
        running = false
        if process.isRunning { process.terminate() }
    }
}
