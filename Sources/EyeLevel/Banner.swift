import AppKit

/// A small silent banner at the top of the screen, above every app (also
/// full-screen ones). Clicks pass straight through it.
final class Banner {
    private static let height: CGFloat = 40
    private static let iconSize: CGFloat = 26
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let iconBack = NSView()
    private let box = NSVisualEffectView()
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

        box.material = .hudWindow
        box.appearance = NSAppearance(named: .vibrantDark)
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = Self.height / 2
        box.layer?.cornerCurve = .continuous
        box.layer?.masksToBounds = true
        box.layer?.borderWidth = 1

        iconBack.wantsLayer = true
        iconBack.layer?.cornerRadius = Self.iconSize / 2
        iconBack.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.symbolConfiguration = .init(pointSize: 12, weight: .bold)
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconBack.addSubview(icon)

        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white

        let stack = NSStackView(views: [iconBack, label])
        stack.orientation = .horizontal
        stack.spacing = 9
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 7, bottom: 0, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            iconBack.widthAnchor.constraint(equalToConstant: Self.iconSize),
            iconBack.heightAnchor.constraint(equalToConstant: Self.iconSize),
            icon.centerXAnchor.constraint(equalTo: iconBack.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBack.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 15),
            icon.heightAnchor.constraint(equalToConstant: 15),
        ])
        panel.contentView = box
    }

    func show(_ text: String, symbol: String, tint: NSColor = .systemOrange) {
        label.stringValue = text
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .white
        iconBack.layer?.backgroundColor = tint.cgColor
        box.layer?.borderColor = tint.withAlphaComponent(0.45).cgColor
        let width = ceil(label.intrinsicContentSize.width) + 7 + Self.iconSize + 9 + 16 + 4
        let frame = screenUnderMouse().visibleFrame
        let target = NSRect(x: frame.midX - width / 2, y: frame.maxY - Self.height - 10, width: width, height: Self.height)
        if isShown {
            panel.setFrame(target, display: true)
            panel.orderFrontRegardless()
            return
        }
        isShown = true
        // Slide down a little while fading in.
        panel.setFrame(target.offsetBy(dx: 0, dy: 12), display: true)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.28
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(target, display: true)
        }
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        let up = panel.frame.offsetBy(dx: 0, dy: 8)
        NSAnimationContext.runAnimationGroup({
            $0.duration = 0.3
            panel.animator().alphaValue = 0
            panel.animator().setFrame(up, display: true)
        }) { [weak self] in
            if self?.isShown == false { self?.panel.orderOut(nil) }
        }
    }

    private func screenUnderMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
}
