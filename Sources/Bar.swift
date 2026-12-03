import AppKit

private let rowHeight: CGFloat = 52
private let sidePad: CGFloat = 16
private let bodyFont = NSFont.systemFont(ofSize: 14)
private let fieldPad: CGFloat = 15      // input text sits this far from the bar's bottom edge
private let maxInputLines: CGFloat = 6
private let idleFill = NSColor.black.withAlphaComponent(0.006).cgColor   // invisible, but makes the square clickable
private let hoverFill = NSColor.labelColor.withAlphaComponent(0.08).cgColor  // the input grows with Shift+Enter / pasted text up to this many lines

final class BarPanel: NSPanel, NSTextFieldDelegate {
    var onSubmit: (String) -> Bool = { _ in true }  // false = not accepted (busy); the field keeps the text
    var onNewChat: () -> Void = {}
    var onModelChange: (String) -> Void = { _ in }
    private(set) var lastAnswer = ""
    private var copyButton: NSButton?
    private var buttons: [NSButton] = []      // right to left: hide, copy, open in Claude, new chat
    private var chatButtons: [NSButton] = []  // shown only once there's a chat (copy, open in Claude, new chat)
    private var thinkingTimer: Timer?         // pulses the dot until the first words arrive
    private var lastQuestion = ""
    var isEmpty: Bool { textView.textStorage!.length == 0 }

    private let effect = NSVisualEffectView()
    private let field = NSTextField()
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var popupRight: CGFloat = 0
    private let scroll = NSScrollView()
    private let textView = NSTextView()
    private var answerStart = 0  // where the streaming answer begins in the text storage
    private var radius = rowHeight / 2
    private var keyMods: NSEvent.ModifierFlags = []  // modifiers of the key being handled

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: barWidth, height: rowHeight),
                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        // The blur is composited by the window server, so our own pixels are transparent and clicks
        // would fall through to the window behind. Setting this explicitly makes the whole bar clickable.
        ignoresMouseEvents = false
        hidesOnDeactivate = false  // the app is never active, so this would hide the bar for good
        isReleasedWhenClosed = false

        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active  // stay vibrant even though the app never activates
        contentView = effect

        let star = NSTextField(labelWithString: "✦")
        star.font = .systemFont(ofSize: 17)
        star.textColor = .secondaryLabelColor
        star.sizeToFit()
        star.frame.origin = NSPoint(x: sidePad, y: (rowHeight - star.frame.height) / 2)
        star.autoresizingMask = [.maxYMargin]

        field.placeholderString = "Ask Claude…"
        field.font = .systemFont(ofSize: 17)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = false       // Shift+Enter / Option+Enter / paste can add lines
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.delegate = self
        let fieldX = star.frame.maxX + 10
        let fieldH: CGFloat = 22
        field.frame = NSRect(x: fieldX, y: fieldPad, width: 0, height: fieldH)  // width set by fitPopup; height grows
        field.autoresizingMask = [.maxYMargin]

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: sidePad, height: 14)
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        scroll.frame = NSRect(x: 0, y: rowHeight, width: barWidth, height: 0)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = textView
        textView.frame = NSRect(origin: .zero, size: scroll.contentSize)
        scroll.isHidden = true

        // Right-aligned controls: model popup, then new chat / copy / hide icons.
        popup.isBordered = false
        popup.font = .systemFont(ofSize: 12)
        popup.alignment = .center
        popup.refusesFirstResponder = true
        for name in ["Haiku", "Sonnet", "Opus"] { popup.addItem(withTitle: name) }
        popup.selectItem(withTitle: allowedModel(UserDefaults.standard.string(forKey: "model")).capitalized)
        popup.target = self
        popup.action = #selector(modelPicked(_:))

        for (symbol, label, action) in [("xmark", "Hide", #selector(hideClicked)), ("doc.on.doc", "Copy answer", #selector(copyAnswer)),
                                        ("arrow.up.message", "Continue in the Claude app", #selector(openClaudeApp)),
                                        ("plus", "New chat", #selector(newChatClicked))] {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: self, action: action)
            b.isBordered = false
            b.contentTintColor = .secondaryLabelColor
            b.refusesFirstResponder = true
            b.toolTip = label
            b.frame = NSRect(x: 0, y: (rowHeight - 22) / 2, width: 22, height: 22)
            if action == #selector(copyAnswer) { copyButton = b }
            if action != #selector(hideClicked) { chatButtons.append(b); b.isHidden = true }
            buttons.append(b)
        }
        let controls: [NSView] = buttons + [popup]
        for c in controls {
            c.autoresizingMask = [.maxYMargin]
            // The window server only delivers clicks on non-transparent pixels, and the blur doesn't
            // count, so a thin glyph like "+" was almost unclickable. A fill too faint to see keeps the
            // whole control square clickable; hovering shows a soft highlight like a Mac toolbar.
            c.wantsLayer = true
            c.layer?.backgroundColor = idleFill
            c.layer?.cornerRadius = 6
            c.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                             owner: self, userInfo: ["view": c]))
        }
        layoutControls()

        for v in [scroll, star, field] + controls { effect.addSubview(v) }
        effect.maskImage = roundedMask(radius)

        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            self?.appActivated(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }

    override var canBecomeKey: Bool { true }

    // Esc closes the bar. Caught here, before the text field sees it (the field editor would
    // otherwise treat Esc as "autocomplete" and the key equivalent path never fires).
    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown { keyMods = e.modifierFlags }  // read by Enter vs Shift+Enter below
        if e.type == .keyDown, e.keyCode == 53 { hideBar(); return }
        super.sendEvent(e)
    }

    // No main menu in an accessory app, so wire Esc and the shortcuts here (works whatever has focus).
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let edit = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)), "v": #selector(NSText.paste(_:)),
                    "a": #selector(NSText.selectAll(_:)), "z": Selector(("undo:"))]
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])  // ignores Caps Lock
        let key = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods == .command, key == "n" { onNewChat(); return true }
        if mods == [.command, .shift], key == "c" { copyAnswer(); return true }
        if mods == [.command, .shift], key == "z", NSApp.sendAction(Selector(("redo:")), to: nil, from: self) { return true }
        if mods == .command, let sel = edit[key], NSApp.sendAction(sel, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: e)
    }

    // While open, the bar is the active app (like Alfred or Raycast), so clipboard managers such as Clipy
    // and Maccy paste into it. It hides when you switch to another app; menu-bar popups don't count.
    private func appActivated(_ app: NSRunningApplication?) {
        guard isVisible, app?.activationPolicy == .regular, app != NSRunningApplication.current else { return }
        hideBar()
    }

    func controlTextDidChange(_ obj: Notification) { resize() }

    // Enter sends; Shift+Enter adds a line (Option+Enter does too, through AppKit's own binding).
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(NSResponder.insertNewline(_:)) else { return false }
        if keyMods.contains(.shift) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, onSubmit(text) { field.stringValue = ""; resize() }
        return true
    }

    override func mouseEntered(with e: NSEvent) { (e.trackingArea?.userInfo?["view"] as? NSView)?.layer?.backgroundColor = hoverFill }
    override func mouseExited(with e: NSEvent) { (e.trackingArea?.userInfo?["view"] as? NSView)?.layer?.backgroundColor = idleFill }

    // Place the visible buttons right to left, then the model chip, then end the field before it.
    private func layoutControls() {
        var x = barWidth - sidePad
        for b in buttons where !b.isHidden {
            x -= 22
            b.frame.origin.x = x
            x -= 6
        }
        popupRight = x
        fitPopup()
    }

    // Fit the chip to the current model's name (sizeToFit would size it for the longest name).
    private func fitPopup() {
        popup.sizeToFit()
        let title = (popup.titleOfSelectedItem ?? "") as NSString
        let w = ceil(title.size(withAttributes: [.font: popup.font!]).width) + 26  // + up/down arrows and padding
        popup.frame = NSRect(x: popupRight - w, y: (rowHeight - popup.frame.height) / 2, width: w, height: popup.frame.height)
        field.frame.size.width = popup.frame.minX - 8 - field.frame.minX
    }

    @objc private func modelPicked(_ sender: NSPopUpButton) {
        let model = sender.titleOfSelectedItem!.lowercased()
        guard model != allowedModel(UserDefaults.standard.string(forKey: "model")) else { return }  // same item re-picked: keep the chat
        UserDefaults.standard.set(model, forKey: "model")
        fitPopup()
        onModelChange(model)
    }
    @objc private func newChatClicked() { onNewChat() }
    // Carries what's typed in the field, else the last question asked, into a new chat in the app.
    @objc private func openClaudeApp() {
        hideBar()
        let typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let question = typed.isEmpty ? lastQuestion : typed
        if !question.isEmpty, let link = claudeAppURL(question: question) {
            NSWorkspace.shared.open(link)
        } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }
    @objc private func hideClicked() { hideBar() }
    @objc private func copyAnswer() {
        guard !lastAnswer.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(plainText(lastAnswer), forType: .string)
        // Brief checkmark so you can see the copy happened.
        copyButton?.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.copyButton?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy answer")
        }
    }

    func toggle() { isVisible ? hideBar() : showBar() }

    func showBar() {
        let mouse = NSEvent.mouseLocation
        guard let vf = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: vf.midX - barWidth / 2, y: vf.minY + 80))
        resize()
        NSApp.unhideWithoutActivation()
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
    }

    func hideBar() {
        guard isVisible else { return }
        orderOut(nil)
        NSApp.hide(nil)   // hands focus straight back to the app you were in
    }

    func appendQuestion(_ text: String) {
        lastQuestion = text
        let s = textView.textStorage!
        let sep = s.length > 0 ? "\n\n" : ""
        let gap = NSMutableParagraphStyle(); gap.paragraphSpacing = 6   // breathing room before the answer
        s.append(NSAttributedString(string: sep + text + "\n", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium),
                                                                          .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: gap]))
        answerStart = s.length
        lastAnswer = ""
        field.placeholderString = "Answering…"
        startThinking()
        resize()
    }

    // A small pulsing dot where the answer will appear, until the first words arrive.
    private func startThinking() {
        let s = textView.textStorage!
        s.append(NSAttributedString(string: "●", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.tertiaryLabelColor]))
        var bright = false
        thinkingTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            guard let self, self.answerStart < s.length else { return }
            bright.toggle()
            s.addAttribute(.foregroundColor, value: bright ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor,
                           range: NSRange(location: self.answerStart, length: 1))
        }
    }

    private func stopThinking() {
        guard let t = thinkingTimer else { return }
        t.invalidate(); thinkingTimer = nil
        let s = textView.textStorage!
        if lastAnswer.isEmpty, answerStart < s.length { s.deleteCharacters(in: NSRange(location: answerStart, length: s.length - answerStart)) }
    }

    func appendDelta(_ text: String) {
        stopThinking()
        lastAnswer += text
        let s = textView.textStorage!
        // ponytail: re-renders the whole answer per token; fine for bar-sized answers
        s.replaceCharacters(in: NSRange(location: answerStart, length: s.length - answerStart), with: render(lastAnswer))
        resize()
    }

    func finishAnswer() { stopThinking(); field.placeholderString = "Ask a follow-up…" }

    func showError(_ text: String) {
        stopThinking()
        let s = textView.textStorage!
        let sep = s.length > 0 ? "\n\n" : ""
        s.append(NSAttributedString(string: sep + text, attributes: [.font: bodyFont, .foregroundColor: NSColor.systemRed]))
        answerStart = s.length
        field.placeholderString = "Ask Claude…"
        resize()
    }

    func clear() {
        thinkingTimer?.invalidate(); thinkingTimer = nil
        textView.textStorage!.setAttributedString(NSAttributedString())
        answerStart = 0
        lastAnswer = ""
        lastQuestion = ""
        field.placeholderString = "Ask Claude…"
        resize()
    }

    // The input's height for what's typed: one line by default, up to maxInputLines.
    private var inputHeight: CGFloat {
        let line: CGFloat = 22
        // Measure what's being edited (the field's own value lags behind while you type).
        var text = field.currentEditor()?.string ?? field.stringValue
        if text.isEmpty || text.hasSuffix("\n") { text += " " }  // count a fresh empty last line
        let fit = (text as NSString).boundingRect(with: NSSize(width: field.frame.width - 4, height: .greatestFiniteMagnitude),
                                                  options: [.usesLineFragmentOrigin], attributes: [.font: field.font!]).height
        let fieldH = min(max(line, ceil(fit)), line * maxInputLines)
        field.frame.size.height = fieldH
        return fieldH + fieldPad * 2
    }

    // Height = input + transcript, capped at half the screen. Only the height changes,
    // and AppKit's origin is the bottom-left corner, so the bottom edge stays put.
    private func resize() {
        let empty = textView.textStorage!.length == 0
        let input = inputHeight
        var h = input
        if !empty, let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
            let textH = lm.usedRect(for: tc).height + textView.textContainerInset.height * 2
            h = min(input + textH, (screen ?? NSScreen.main).map { $0.frame.height / 2 } ?? 600)
        }
        scroll.isHidden = empty
        if chatButtons[0].isHidden != empty {  // chat started or cleared: show / hide copy, open, new chat
            chatButtons.forEach { $0.isHidden = empty }
            layoutControls()
        }
        let r = empty && input == rowHeight ? rowHeight / 2 : 18
        if h != frame.height || r != radius {  // most tokens change neither; skip the mask/shadow rebuild
            radius = r
            var f = frame
            f.size.height = h
            setFrame(f, display: true)
            effect.maskImage = roundedMask(r)
            invalidateShadow()
        }
        scroll.frame = NSRect(x: 0, y: input, width: barWidth, height: max(0, h - input))  // transcript sits above the input
        textView.scrollToEndOfDocument(nil)
    }
}

private func render(_ md: String) -> NSAttributedString {
    let lines = NSMutableParagraphStyle(); lines.lineSpacing = 2      // easier to read multi-line answers
    let base: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: lines]
    guard let a = try? AttributedString(markdown: md, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    else { return NSAttributedString(string: md, attributes: base) }
    // NSTextView ignores presentation intents, so map them to fonts by hand.
    let out = NSMutableAttributedString()
    for run in a.runs {
        var attrs = base
        let intent = run.inlinePresentationIntent ?? []
        if intent.contains(.code) {
            attrs[.font] = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        } else {
            var traits: NSFontDescriptor.SymbolicTraits = []
            if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if intent.contains(.emphasized) { traits.insert(.italic) }
            if !traits.isEmpty { attrs[.font] = NSFont(descriptor: bodyFont.fontDescriptor.withSymbolicTraits(traits), size: 14) ?? bodyFont }
        }
        if let url = run.link { attrs[.link] = url }
        out.append(NSAttributedString(string: String(a[run.range].characters), attributes: attrs))
    }
    return out
}

private func roundedMask(_ r: CGFloat) -> NSImage {
    let d = r * 2 + 1
    let img = NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
        NSColor.black.setFill()
        NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
        return true
    }
    img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
    img.resizingMode = .stretch
    return img
}

