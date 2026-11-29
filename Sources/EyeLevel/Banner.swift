import AppKit

/// A small silent banner at the top of the screen, above every app (also
/// full-screen ones). Clicks pass straight through it.
final class Banner {
    private static let height: CGFloat = 34
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private(set) var isShown = false

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: Self.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.alphaValue = 0

        let box = NSVisualEffectView()
        box.material = .hudWindow
        box.appearance = NSAppearance(named: .vibrantDark)
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 10
        box.layer?.masksToBounds = true

        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = .systemOrange
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white

        let stack = NSStackView(views: [icon, label])
        stack.orientation = .horizontal
        stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 11, bottom: 0, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 15),
            icon.heightAnchor.constraint(equalToConstant: 15),
        ])
        panel.contentView = box
    }

    func show(_ text: String, symbol: String, tint: NSColor = .systemOrange) {
        label.stringValue = text
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = tint
        let width = ceil(label.intrinsicContentSize.width) + 11 + 15 + 7 + 12 + 4
        let screen = screenUnderMouse()
        let frame = screen.visibleFrame
        panel.setFrame(NSRect(x: frame.midX - width / 2, y: frame.maxY - Self.height - 8, width: width, height: Self.height),
                       display: true)
        panel.orderFrontRegardless()
        guard !isShown else { return }
        isShown = true
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; panel.animator().alphaValue = 0 }) {
            [weak self] in
            if self?.isShown == false { self?.panel.orderOut(nil) }
        }
    }

    private func screenUnderMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
}
