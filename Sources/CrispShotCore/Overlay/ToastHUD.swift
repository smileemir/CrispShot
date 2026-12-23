import AppKit
import Foundation

/// Non-activating translucent HUD notification displayed briefly after Copy or Save.
@MainActor
public final class ToastHUD {
    public static let shared = ToastHUD()

    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?

    private init() {}

    public func hideImmediately() {
        dismissWorkItem?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }

    public func show(
        title: String,
        subtitle: String,
        symbolName: String = "checkmark.circle.fill",
        accentColor: NSColor = NSColor(srgbRed: 0.22, green: 0.84, blue: 0.42, alpha: 1.0),
        onScreen targetScreen: NSScreen? = nil
    ) {
        dismissWorkItem?.cancel()
        panel?.orderOut(nil)

        let screen = targetScreen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }

        let contentView = makeContentView(title: title, subtitle: subtitle, symbolName: symbolName, accentColor: accentColor)
        contentView.layoutSubtreeIfNeeded()
        let size = contentView.fittingSize
        let width = max(270, min(460, size.width + 28))
        let height = max(56, size.height + 20)

        let originX = screen.visibleFrame.midX - width * 0.5
        let originY = screen.visibleFrame.minY + 48

        let panel = NSPanel(
            contentRect: NSRect(x: originX, y: originY, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.sharingType = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.alphaValue = 0

        let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: NSSize(width: width, height: height)))
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.appearance = NSAppearance(named: .darkAqua)
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 14
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor

        contentView.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),
            contentView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -14),
            contentView.centerYAnchor.constraint(equalTo: effectView.centerYAnchor)
        ])

        panel.contentView = effectView
        panel.orderFrontRegardless()
        self.panel = panel

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1.0
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, let currentPanel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                currentPanel.animator().alphaValue = 0.0
            }, completionHandler: {
                currentPanel.orderOut(nil)
            })
        }
        self.dismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.3, execute: workItem)
    }

    private func makeContentView(
        title: String,
        subtitle: String,
        symbolName: String,
        accentColor: NSColor
    ) -> NSView {
        let iconView = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        iconView.contentTintColor = accentColor
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail

        let subtitleLabel = NSTextField(labelWithString: subtitle)
        subtitleLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = NSColor.white.withAlphaComponent(0.75)
        subtitleLabel.lineBreakMode = .byTruncatingMiddle

        let textStack = NSStackView(views: [titleLabel, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let row = NSStackView(views: [iconView, textStack])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }
}
