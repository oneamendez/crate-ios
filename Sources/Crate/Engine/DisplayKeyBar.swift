// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import UIKit

/// The row of extra keys above the keyboard while typing into the VM's screen:
/// Esc, Ctrl, Super, Tab, a few symbols, function keys and arrows, which an
/// iPhone keyboard doesn't have. The console gets the same row from SwiftTerm;
/// this one looks the same and sends Linux key codes to the virtio keyboard.
///
/// A key goes down when touched and up when released, as a physical key does,
/// so the guest repeats a held key and a game sees it held.
///
/// The console has the same row where SwiftTerm's can't go: below the fold,
/// with iPhone Duo folded like a laptop (ConsoleView). There it has no Super,
/// its symbols are text (`onSymbol`), and its Ctrl is the terminal's
/// (`onControlLatch`).
final class DisplayKeyBar: UIInputView, UIInputViewAudioFeedback {
    /// A key went down or came up.
    var onKey: ((UInt16, Bool) -> Void)?
    var onPaste: ((String) -> Void)?
    private let pasteTarget = KeyPasteTarget()
    private var pasteControl: UIPasteControl?
    var showsPaste = false {
        didSet {
            guard showsPaste != oldValue else { return }
            if showsPaste {
                let config = UIPasteControl.Configuration()
                config.displayMode = .iconOnly
                config.baseBackgroundColor = Self.darkKeyColor
                config.baseForegroundColor = Self.labelColor
                config.cornerStyle = .small
                let control = UIPasteControl(configuration: config)
                control.accessibilityLabel = "Paste from iPad"
                pasteTarget.deliver = { [weak self] text in
                    guard let self, self.showsPaste, self.window != nil else { return }
                    self.unlatch()
                    self.onPaste?(text)
                }
                control.target = pasteTarget
                addSubview(control)
                pasteControl = control
            } else {
                pasteTarget.cancel()
                pasteControl?.removeFromSuperview()
                pasteControl = nil
            }
            setNeedsLayout()
        }
    }

    /// The keyboard should go away.
    var onDismiss: (() -> Void)?
    /// The console's row: a symbol key's text, for its terminal to type. Nil
    /// on the VM's screen, where the symbols are keystrokes like the rest.
    var onSymbol: ((String) -> Void)?
    /// The console's row: Ctrl was latched or let go. Its terminal applies
    /// Ctrl to the next key typed itself, and says when it has (`unlatch`).
    var onControlLatch: ((Bool) -> Void)?

    /// Ctrl and Super, each latched by its key until the next key press uses
    /// it, from this row or the keyboard: Ctrl then "c" is Ctrl-C either way.
    /// Super is what the desktops' shortcuts are built on, and an iPhone
    /// keyboard has nothing that sends it.
    private var latched: [UInt16] = [] {
        didSet {
            controlButton.isSelected = latched.contains(Self.control)
            superButton.isSelected = latched.contains(Self.superKey)
            if latched.contains(Self.control) != oldValue.contains(Self.control) {
                onControlLatch?(latched.contains(Self.control))
            }
        }
    }

    private static let control: UInt16 = 29
    private static let superKey: UInt16 = 125

    private struct Key {
        let button: UIButton
        /// Key codes pressed in order and released in reverse; nil for a key
        /// that isn't a keystroke (Ctrl, Super, dismiss).
        let codes: [UInt16]?
        /// What a symbol key types, for the console (`onSymbol`).
        var text: String?
    }

    private var leading: [Key] = []
    private var symbols: [Key] = []
    private var functionKeys: [Key] = []
    private var trailing: [Key] = []
    private var controlButton: UIButton!
    private var superButton: UIButton!
    /// What each held button pressed, so its release undoes exactly that.
    private var held: [ObjectIdentifier: [UInt16]] = [:]
    private var labelsAreNarrow = false
    private let hasSuper: Bool

    var enableInputClicksWhenVisible: Bool { true }

    /// The row's height: a key's, plus a margin above and below.
    static var height: CGFloat { UIDevice.current.userInterfaceIdiom == .phone ? 36 : 48 }

    /// `hasSuper` false for the console, where Super means nothing.
    init(hasSuper: Bool = true) {
        self.hasSuper = hasSuper
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Keys

    private func build() {
        controlButton = makeButton(title: "ctrl", icon: nil, dark: true)
        controlButton.addTarget(self, action: #selector(toggleLatch(_:)), for: .touchDown)
        // ⌘, because Command is what a hardware keyboard's Super arrives as.
        superButton = makeButton(title: nil, icon: "command", dark: true)
        superButton.addTarget(self, action: #selector(toggleLatch(_:)), for: .touchDown)
        let escape = key(title: "esc", dark: true, codes: [1])
        let tab = key(icon: "arrow.right.to.line.compact", dark: true, codes: [15])
        escape.button.accessibilityLabel = "Escape"
        tab.button.accessibilityLabel = "Tab"
        leading = [escape, Key(button: controlButton, codes: nil)]
            + (hasSuper ? [Key(button: superButton, codes: nil)] : [])
            + [tab]
        symbols = ["~", "|", "/", "-"].compactMap { text in
            guard let stroke = LinuxKeys.stroke(for: Character(text)) else { return nil }
            var symbol = key(title: text, dark: false, codes: stroke.shift ? [LinuxKeys.leftShift, stroke.code] : [stroke.code])
            symbol.text = text
            return symbol
        }
        // F1 to F10 are 59 to 68.
        functionKeys = (0..<10).map { index in
            key(title: "F\(index + 1)", dark: false, codes: [59 + UInt16(index)])
        }
        let dismiss = makeButton(title: nil, icon: "keyboard.chevron.compact.down", dark: true)
        dismiss.addTarget(self, action: #selector(dismissKeyboard), for: .touchUpInside)
        dismiss.accessibilityLabel = "Hide Keyboard"
        trailing = KeyRowLayout.arrows.map { arrow in
            let item = key(icon: arrow.icon, dark: false, codes: [arrow.code])
            item.button.accessibilityLabel = arrow.label
            return item
        }
        trailing.append(Key(button: dismiss, codes: nil))
        controlButton.accessibilityLabel = "Control"
        superButton.accessibilityLabel = "Super"
        for key in leading + symbols + functionKeys + trailing {
            addSubview(key.button)
        }
    }

    private func key(title: String? = nil, icon: String? = nil, dark: Bool, codes: [UInt16]) -> Key {
        let button = makeButton(title: title, icon: icon, dark: dark)
        button.addTarget(self, action: #selector(press(_:)), for: .touchDown)
        button.addTarget(self, action: #selector(release(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return Key(button: button, codes: codes)
    }

    @objc private func press(_ sender: UIButton) {
        guard let key = (leading + symbols + functionKeys + trailing).first(where: { $0.button === sender }),
              let codes = key.codes else { return }
        UIDevice.current.playInputClick()
        if let text = key.text, let onSymbol {
            // The terminal applies a latched Ctrl to it, and lets go.
            onSymbol(text)
            return
        }
        let pressed = takeModifiers() + codes
        held[ObjectIdentifier(sender)] = pressed
        for code in pressed { onKey?(code, true) }
    }

    @objc private func release(_ sender: UIButton) {
        guard let pressed = held.removeValue(forKey: ObjectIdentifier(sender)) else { return }
        for code in pressed.reversed() { onKey?(code, false) }
    }

    @objc private func toggleLatch(_ sender: UIButton) {
        UIDevice.current.playInputClick()
        let code = sender === superButton ? Self.superKey : Self.control
        if let index = latched.firstIndex(of: code) {
            latched.remove(at: index)
        } else {
            latched.append(code)
        }
    }

    @objc private func dismissKeyboard() {
        latched = []
        onDismiss?()
    }

    /// The latched modifiers, unlatching them: the key asking is the one they
    /// modify.
    func takeModifiers() -> [UInt16] {
        defer { latched = [] }
        return latched
    }

    /// Lets go of Ctrl: the console's terminal used it.
    func unlatch() {
        latched = []
    }

    /// Lets go of anything still held, as when the keyboard goes away
    /// mid-press.
    func releaseAll() {
        pasteTarget.cancel()
        for (_, pressed) in held {
            for code in pressed.reversed() { onKey?(code, false) }
        }
        held.removeAll()
        latched = []
    }

    // MARK: - Layout

    /// SwiftTerm's arrangement, plus Super: Esc, Ctrl, Super and Tab at the
    /// leading edge, arrows and the dismiss key at the trailing edge, the
    /// symbols after the leading group, then as many function keys as the
    /// width leaves room for. What remains widens the keys that are always
    /// there rather than leaving a gap.
    override func layoutSubviews() {
        super.layoutSubviews()
        let height = max(0, bounds.height - 8)
        let narrow = bounds.width < 380
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let layout = KeyRowLayout(width: bounds.width, phone: phone,
                                  required: leading.count + trailing.count + (showsPaste ? 1 : 0),
                                  symbols: symbols.count, functions: functionKeys.count)
        let minimum = layout.functionWidth
        let pad = layout.gap

        // Narrow screens swap the Esc and Ctrl labels for symbols, as SwiftTerm does.
        if narrow != labelsAreNarrow {
            labelsAreNarrow = narrow
            setLabel(leading[0].button, title: narrow ? nil : "esc", icon: narrow ? "escape" : nil)
            setLabel(controlButton, title: narrow ? nil : "ctrl", icon: narrow ? "control" : nil)
        }

        let fitting = layout.functionCount
        let wide = layout.keyWidth
        for (index, item) in symbols.enumerated() {
            item.button.isHidden = index >= layout.symbolCount
        }

        var x = pad
        for key in leading + Array(symbols.prefix(layout.symbolCount)) {
            key.button.frame = CGRect(x: x, y: 4, width: wide, height: height)
            x += wide + pad
        }
        for (index, key) in functionKeys.enumerated() {
            key.button.isHidden = index >= fitting
            guard index < fitting else { continue }
            key.button.frame = CGRect(x: x, y: 4, width: minimum, height: height)
            x += minimum + pad
        }
        var right = bounds.width - pad
        for key in trailing.reversed() {
            key.button.frame = CGRect(x: right - wide, y: 4, width: wide, height: height)
            right -= wide + pad
        }
        pasteControl?.frame = CGRect(x: right - wide, y: 4, width: wide, height: height)
    }

    // MARK: - Appearance

    /// SwiftTerm's colours, so the two rows look like one: light keys for
    /// characters, darker ones for keys that do something.
    private static let keyColor = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 150 / 255, alpha: 1) : .white }
    private static let darkKeyColor = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 117 / 255, alpha: 1)
        : UIColor(red: 180 / 255, green: 184 / 255, blue: 193 / 255, alpha: 1) }
    private static let labelColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }

    private func makeButton(title: String?, icon: String?, dark: Bool) -> UIButton {
        let button = KeyButton(type: .custom)
        button.restingColor = dark ? Self.darkKeyColor : Self.keyColor
        button.layer.cornerRadius = 5
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.layer.shadowRadius = 0
        button.layer.shadowOpacity = 0.35
        button.setTitleColor(Self.labelColor, for: .normal)
        button.setTitleColor(Self.labelColor, for: .selected)
        button.titleLabel?.font = .systemFont(ofSize: UIDevice.current.userInterfaceIdiom == .phone ? 14 : 17)
        button.tintColor = Self.labelColor
        setLabel(button, title: title, icon: icon)
        return button
    }

    private func setLabel(_ button: UIButton, title: String?, icon: String?) {
        button.setTitle(title, for: .normal)
        button.setImage(icon.flatMap {
            UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14))
        }, for: .normal)
    }
}

/// A key cap: its own colour at rest, the app's accent while latched, paler
/// while held. The accent is the window's: the button's own tint is its
/// label's colour.
private final class KeyButton: UIButton {
    var restingColor: UIColor = .white {
        didSet { refresh() }
    }

    override var isSelected: Bool {
        didSet { refresh() }
    }

    override var isHighlighted: Bool {
        didSet { refresh() }
    }

    private func refresh() {
        if isSelected {
            backgroundColor = window?.tintColor ?? .systemBlue
        } else {
            backgroundColor = isHighlighted ? restingColor.withAlphaComponent(0.6) : restingColor
        }
    }
}

/// Keep the system paste target local to this row. Discard delayed results
/// when the keyboard closes or a more recent request supersedes this one.
@MainActor
private final class KeyPasteTarget: NSObject, UIPasteConfigurationSupporting {
    var pasteConfiguration: UIPasteConfiguration? = UIPasteConfiguration(forAccepting: NSString.self)
    var deliver: ((String) -> Void)?
    private var generation = 0

    func cancel() { generation &+= 1 }

    func paste(itemProviders: [NSItemProvider]) {
        guard let item = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
        cancel()
        let request = generation
        item.loadObject(ofClass: NSString.self) { [weak self] value, _ in
            guard let text = value as? String else { return }
            Task { @MainActor in
                guard let self, self.generation == request else { return }
                self.deliver?(text)
            }
        }
    }
}
