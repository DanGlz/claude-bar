import AppKit
import Carbon

let hotKeyCode = UInt32(kVK_Space)
let hotKeyModifiers = UInt32(optionKey)
let idleTimeout: TimeInterval = 300
let barWidth: CGFloat = 640

final class AppDelegate: NSObject, NSApplicationDelegate {
    let panel = BarPanel()
    var session: ClaudeSession!
    var sessionDead = false  // claude exited; the next submit starts a fresh one
    var lastActivity = Date()
    var hotKey: EventHotKeyRef?  // held for the app's lifetime
    var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ note: Notification) {
        startSession()
        panel.onSubmit = { [unowned self] text in
            if sessionDead { newChat() }
            guard !session.isBusy else { return false }
            panel.appendQuestion(text)
            session.send(text)
            lastActivity = Date()
            return true
        }
        panel.onNewChat = { [unowned self] in newChat() }
        panel.onModelChange = { [unowned self] _ in newChat() }

        // Idle reset: a quiet bar starts the next question in a fresh conversation. Never mid-answer.
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [unowned self] _ in
            if !session.isBusy, !sessionDead, !panel.isEmpty, Date().timeIntervalSince(lastActivity) >= idleTimeout { newChat() }
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "✦"
        let menu = NSMenu()
        menu.addItem(withTitle: "New chat", action: #selector(newChat), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        // The C callback can't capture, so it reaches the panel through the global delegate.
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in delegate.panel.toggle(); return noErr }, 1, &spec, nil, nil)
        let status = RegisterEventHotKey(hotKeyCode, hotKeyModifiers, EventHotKeyID(signature: OSType(0x434C_4252), id: 1),
                                         GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "Option+Space is taken. Turn off the Claude app's quick-entry shortcut in its settings, then relaunch Claude Bar."
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    @objc func newChat() {
        session?.stop()  // a stopped session's late events and exit are dropped
        panel.clear()
        startSession()
    }

    private func startSession() {
        sessionDead = false
        let model = allowedModel(UserDefaults.standard.string(forKey: "model"))
        session = ClaudeSession(model: model, executable: ClaudeSession.findClaude(), onEvent: { [unowned self] event in
            switch event {
            case .delta(let t): panel.appendDelta(t)
            case .turnEnd(true, let text): lastActivity = Date(); panel.showError(text)
            case .turnEnd(false, let text):
                lastActivity = Date()
                if let t = answerFallback(streamed: panel.lastAnswer, result: text) { panel.appendDelta(t) }
                panel.finishAnswer()
            case .other: break
            }
        }, onExit: { [unowned self] msg in sessionDead = true; panel.showError(msg) })
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
