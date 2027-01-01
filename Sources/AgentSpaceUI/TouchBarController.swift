import AgentCore
import AppKit
import Foundation

@MainActor
public final class TouchBarController: NSObject, NSTouchBarDelegate {
    private static let controlStripID = NSTouchBarItem.Identifier("com.hoga.agentspace.controlstrip")
    private static let systemFoldID = NSTouchBarItem.Identifier("com.hoga.agentspace.fold.system")
    private static let systemLeftStripID = NSTouchBarItem.Identifier("com.hoga.agentspace.leftstrip.system")
    private static let windowFoldID = NSTouchBarItem.Identifier("com.hoga.agentspace.fold.window")
    private static let windowLeftStripID = NSTouchBarItem.Identifier("com.hoga.agentspace.leftstrip.window")

    private let systemTouchBar = NSTouchBar()
    private let controlStripItem = NSCustomTouchBarItem(identifier: TouchBarController.controlStripID)
    private let systemFoldButton = PaddedTouchBarButton(
        sessionID: nil,
        horizontalPadding: 10,
        iconSpacing: 0
    )
    private let windowFoldButton = PaddedTouchBarButton(
        sessionID: nil,
        horizontalPadding: 10,
        iconSpacing: 0
    )

    private let systemStackView = NSStackView()
    private let windowStackView = NSStackView()

    private var currentSessions: [AgentSession] = []
    private var isModalCurrentlyPresented = false
    private var workspaceObserver: NSObjectProtocol?
    private var spaceChangeObserver: NSObjectProtocol?
    private var resignActiveObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    public var onSelectSession: ((String) -> Void)?
    public var onOpenInspector: (() -> Void)?
    public var onPinStateChanged: ((Bool) -> Void)?

    public private(set) var isGlobalOverlayPinned: Bool = true
    public private(set) var isListFolded: Bool = false

    public override init() {
        super.init()
        configureFoldButtons()
        configureStacks()
        configureSystemTouchBar()
        observeWorkspaceActivation()
    }

    public func start(initiallyPinned: Bool) {
        self.isGlobalOverlayPinned = initiallyPinned
        guard DFRBridge.shared.isAvailable else { return }

        DFRBridge.shared.setShowsCloseBoxWhenFrontMost(false)
        // Keep the right-side macOS Control Strip clean (no AgentSpace tray icon on the right).
        DFRBridge.shared.registerControlStripItem(controlStripItem, visible: false)

        if initiallyPinned {
            presentGlobalLeftBar()
        }
    }

    public func reattachIfPinned() {
        guard isGlobalOverlayPinned, DFRBridge.shared.isAvailable else { return }
        DFRBridge.shared.setShowsCloseBoxWhenFrontMost(false)
        DFRBridge.shared.setControlStripPresence(identifier: Self.controlStripID, enabled: false)
        presentGlobalLeftBar()
    }

    public func setGlobalOverlayPinned(_ pinned: Bool) {
        guard isGlobalOverlayPinned != pinned || (pinned && !isModalCurrentlyPresented) else { return }
        isGlobalOverlayPinned = pinned
        if pinned {
            presentGlobalLeftBar()
        } else {
            dismissGlobalLeftBar()
        }
        onPinStateChanged?(pinned)
    }

    public func toggleGlobalOverlay() {
        setGlobalOverlayPinned(!isGlobalOverlayPinned)
    }

    public func toggleListFolded() {
        isListFolded.toggle()
        updateFoldButtonsAppearance()
        rebuildChipStack(systemStackView, folded: isListFolded)
        rebuildChipStack(windowStackView, folded: isListFolded)
    }

    public func update(sessions: [AgentSession]) {
        self.currentSessions = sessions
        rebuildChipStack(systemStackView, folded: isListFolded)
        rebuildChipStack(windowStackView, folded: isListFolded)
        updateFoldButtonsAppearance()
    }

    public func makeWindowTouchBar() -> NSTouchBar {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [Self.windowFoldID, Self.windowLeftStripID, .flexibleSpace]
        return bar
    }

    public func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        if identifier == Self.systemFoldID {
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = systemFoldButton
            return item
        }
        if identifier == Self.windowFoldID {
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = windowFoldButton
            return item
        }
        if identifier == Self.systemLeftStripID {
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = wrapInHorizontalScrollView(stack: systemStackView)
            return item
        }
        if identifier == Self.windowLeftStripID {
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = wrapInHorizontalScrollView(stack: windowStackView)
            return item
        }
        return nil
    }

    private func configureFoldButtons() {
        for btn in [systemFoldButton, windowFoldButton] {
            btn.target = self
            btn.action = #selector(handleFoldToggleTap)
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.setContentHuggingPriority(.required, for: .horizontal)
        }
        updateFoldButtonsAppearance()
    }

    private func makeChevronImage(pointingRight: Bool, color: NSColor) -> NSImage {
        let img = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(2.0)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            if pointingRight {
                ctx.move(to: CGPoint(x: 5.0, y: 2.5))
                ctx.addLine(to: CGPoint(x: 9.5, y: 7.0))
                ctx.addLine(to: CGPoint(x: 5.0, y: 11.5))
            } else {
                ctx.move(to: CGPoint(x: 9.0, y: 2.5))
                ctx.addLine(to: CGPoint(x: 4.5, y: 7.0))
                ctx.addLine(to: CGPoint(x: 9.0, y: 11.5))
            }
            ctx.strokePath()
            return true
        }
        img.isTemplate = false
        return img
    }

    private func updateFoldButtonsAppearance() {
        let fg = NSColor(srgbRed: 0.90, green: 0.92, blue: 0.96, alpha: 1.0)
        let bg = NSColor(srgbRed: 0.110, green: 0.122, blue: 0.149, alpha: 1.0)
        let border = NSColor(srgbRed: 0.420, green: 0.447, blue: 0.502, alpha: 1.0)

        let foldIcon = makeChevronImage(pointingRight: false, color: fg)
        let expandIcon = makeChevronImage(pointingRight: true, color: fg)

        let icon = isListFolded ? expandIcon : foldIcon
        let a11y = isListFolded ? "Expand AgentSpace agent list" : "Fold AgentSpace agent list"

        for btn in [systemFoldButton, windowFoldButton] {
            btn.configure(
                title: "",
                icon: icon,
                font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                backgroundColor: bg,
                foregroundColor: fg,
                borderColor: border,
                borderWidth: 1.0
            )
            btn.setAccessibilityLabel(a11y)
        }
    }

    private func configureStacks() {
        for stack in [systemStackView, windowStackView] {
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 6
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 8)
            stack.translatesAutoresizingMaskIntoConstraints = false
        }
        rebuildChipStack(systemStackView, folded: isListFolded)
        rebuildChipStack(windowStackView, folded: isListFolded)
    }

    private func wrapInHorizontalScrollView(stack: NSStackView) -> NSView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let document = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 30))
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.heightAnchor.constraint(equalToConstant: 30)
        ])

        scroll.documentView = document
        return scroll
    }

    private func configureSystemTouchBar() {
        systemTouchBar.delegate = self
        systemTouchBar.defaultItemIdentifiers = [Self.systemFoldID, Self.systemLeftStripID, .flexibleSpace]
    }

    private func observeWorkspaceActivation() {
        // Re-assert immediately on the main queue (no async Task hop) when leaving AgentSpace
        // or switching Spaces so macOS doesn't briefly blink back to the Control Strip.
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self, self.isGlobalOverlayPinned, DFRBridge.shared.isAvailable else { return }
                self.presentGlobalLeftBar()
            }
        }

        spaceChangeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self, self.isGlobalOverlayPinned, DFRBridge.shared.isAvailable else { return }
                self.presentGlobalLeftBar()
            }
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self = self, self.isGlobalOverlayPinned, DFRBridge.shared.isAvailable else { return }
                let activated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                // Only re-assert when another app activates or if the modal isn't currently presented.
                if activated?.processIdentifier != ProcessInfo.processInfo.processIdentifier || !self.isModalCurrentlyPresented {
                    self.presentGlobalLeftBar()
                }
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.reattachIfPinned()
            }
        }
    }

    private func presentGlobalLeftBar() {
        guard DFRBridge.shared.isAvailable else { return }
        DFRBridge.shared.setShowsCloseBoxWhenFrontMost(false)
        DFRBridge.shared.setControlStripPresence(identifier: Self.controlStripID, enabled: false)
        DFRBridge.shared.presentSystemModal(
            systemTouchBar,
            placement: 0,
            systemTrayIdentifier: Self.controlStripID
        )
        isModalCurrentlyPresented = true
    }

    private func dismissGlobalLeftBar() {
        guard DFRBridge.shared.isAvailable else { return }
        DFRBridge.shared.dismissSystemModal(systemTouchBar)
        DFRBridge.shared.setControlStripPresence(identifier: Self.controlStripID, enabled: false)
        isModalCurrentlyPresented = false
    }

    private func rebuildChipStack(_ stack: NSStackView, folded: Bool) {
        for sub in stack.arrangedSubviews {
            stack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if folded {
            let needsInputCount = currentSessions.filter { $0.status == .needsInput }.count
            let activeCount = currentSessions.filter { $0.status == .inProgress }.count
            let total = currentSessions.count
            let bgColor: NSColor
            let fgColor: NSColor
            let borderColor: NSColor
            let title: String

            if needsInputCount > 0 {
                title = "?\(needsInputCount) · \(total) agent\(total == 1 ? "" : "s")"
                bgColor = NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 1.0)
                fgColor = NSColor(srgbRed: 0.067, green: 0.094, blue: 0.153, alpha: 1.0)
                borderColor = bgColor
            } else if total > 0 {
                title = activeCount > 0
                    ? "\(activeCount) active · \(total) agent\(total == 1 ? "" : "s")"
                    : "\(total) agent\(total == 1 ? "" : "s")"
                bgColor = NSColor(srgbRed: 0.110, green: 0.122, blue: 0.149, alpha: 1.0)
                fgColor = NSColor(srgbRed: 0.976, green: 0.980, blue: 0.988, alpha: 1.0)
                borderColor = activeCount > 0
                    ? NSColor(srgbRed: 0.376, green: 0.647, blue: 0.980, alpha: 1.0)
                    : NSColor(srgbRed: 0.420, green: 0.447, blue: 0.502, alpha: 1.0)
            } else {
                title = "No agents"
                bgColor = NSColor(srgbRed: 0.110, green: 0.122, blue: 0.149, alpha: 1.0)
                fgColor = NSColor(srgbRed: 0.976, green: 0.980, blue: 0.988, alpha: 1.0)
                borderColor = NSColor(srgbRed: 0.420, green: 0.447, blue: 0.502, alpha: 1.0)
            }

            let summaryBtn = PaddedTouchBarButton(sessionID: nil, horizontalPadding: 12, iconSpacing: 8)
            summaryBtn.target = self
            summaryBtn.action = #selector(handleFoldToggleTap)
            summaryBtn.configure(
                title: title,
                icon: ProviderIcons.appBarNSImage(size: 16, color: fgColor, isTemplate: needsInputCount > 0),
                font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                backgroundColor: bgColor,
                foregroundColor: fgColor,
                borderColor: borderColor,
                borderWidth: 1.25
            )
            summaryBtn.setAccessibilityLabel("Expand AgentSpace list (\(title))")
            stack.addArrangedSubview(summaryBtn)
            return
        }

        if currentSessions.isEmpty {
            let fg = NSColor(srgbRed: 0.976, green: 0.980, blue: 0.988, alpha: 1.0)
            let emptyBtn = PaddedTouchBarButton(sessionID: nil, horizontalPadding: 13, iconSpacing: 8)
            emptyBtn.target = self
            emptyBtn.action = #selector(handleEmptyOpenTap)
            emptyBtn.configure(
                title: "No agents",
                icon: ProviderIcons.appBarNSImage(size: 16, color: fg, isTemplate: false),
                font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                backgroundColor: NSColor(srgbRed: 0.110, green: 0.122, blue: 0.149, alpha: 1.0),
                foregroundColor: fg,
                borderColor: NSColor(srgbRed: 0.420, green: 0.447, blue: 0.502, alpha: 1.0),
                borderWidth: 1.0
            )
            emptyBtn.setAccessibilityLabel("No active agents. Open AgentSpace")
            stack.addArrangedSubview(emptyBtn)
        } else {
            for session in currentSessions.prefix(8) {
                let chip = makeSessionChip(for: session)
                stack.addArrangedSubview(chip)
            }
        }
    }

    private func makeSessionChip(for session: AgentSession) -> NSButton {
        let labelText = "\(session.touchBarChipTitle)  \(session.status.symbolText) \(session.status.touchBarShortLabel)"

        let bgColor: NSColor
        let fgColor: NSColor
        let borderColor: NSColor
        let borderWidth: CGFloat

        switch session.status {
        case .needsInput:
            bgColor = NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 1.0)
            fgColor = NSColor(srgbRed: 0.067, green: 0.094, blue: 0.153, alpha: 1.0)
            borderColor = bgColor
            borderWidth = 1.5
        case .inProgress:
            bgColor = NSColor(srgbRed: 0.110, green: 0.122, blue: 0.149, alpha: 1.0)
            fgColor = NSColor(srgbRed: 0.976, green: 0.980, blue: 0.988, alpha: 1.0)
            borderColor = NSColor(srgbRed: 0.376, green: 0.647, blue: 0.980, alpha: 1.0)
            borderWidth = 1.5
        case .completed:
            bgColor = NSColor(srgbRed: 0.110, green: 0.122, blue: 0.149, alpha: 1.0)
            fgColor = NSColor(srgbRed: 0.976, green: 0.980, blue: 0.988, alpha: 1.0)
            borderColor = NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 1.0)
            borderWidth = 1.0
        case .error:
            bgColor = NSColor(srgbRed: 0.498, green: 0.114, blue: 0.114, alpha: 1.0)
            fgColor = NSColor(srgbRed: 0.996, green: 0.886, blue: 0.886, alpha: 1.0)
            borderColor = fgColor
            borderWidth = 1.25
        }

        // Colorful rounded brand tile keeps provider identity unmistakable across every chip status.
        let icon = ProviderIcons.brandBadgeImage(for: session.provider, size: 18)
        let button = PaddedTouchBarButton(sessionID: session.id, horizontalPadding: 11, iconSpacing: 7)
        button.target = self
        button.action = #selector(handleSessionChipTap(_:))
        button.configure(
            title: labelText,
            icon: icon,
            font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            backgroundColor: bgColor,
            foregroundColor: fgColor,
            borderColor: borderColor,
            borderWidth: borderWidth
        )
        button.setAccessibilityLabel("\(session.provider.displayName), \(session.effectiveTitle), \(session.status.label). Click to switch to terminal.")
        return button
    }

    @objc private func handleFoldToggleTap() {
        toggleListFolded()
    }

    @objc private func handleEmptyOpenTap() {
        onOpenInspector?()
    }

    @objc private func handleSessionChipTap(_ sender: PaddedTouchBarButton) {
        guard let id = sender.sessionID else { return }
        onSelectSession?(id)
    }
}

private final class PaddedTouchBarButtonCell: NSButtonCell {
    var horizontalPadding: CGFloat = 12
    var iconSpacing: CGFloat = 7

    override var cellSize: NSSize {
        let iconW = image?.size.width ?? 0
        let textW = attributedTitle.length > 0 ? ceil(attributedTitle.size().width) : 0
        let gap = (iconW > 0 && textW > 0) ? iconSpacing : 0
        let totalW = horizontalPadding * 2 + iconW + gap + textW
        let minW: CGFloat = textW > 0 ? 42 : 34
        return NSSize(width: max(minW, totalW), height: 30)
    }

    override func imageRect(forBounds rect: NSRect) -> NSRect {
        guard let img = image else { return .zero }
        let s = img.size
        let textW = attributedTitle.length > 0 ? ceil(attributedTitle.size().width) : 0
        let x: CGFloat = textW > 0 ? (rect.minX + horizontalPadding) : round(rect.midX - s.width / 2)
        let y = round(rect.midY - s.height / 2)
        return NSRect(x: x, y: y, width: s.width, height: s.height)
    }

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        let textSize = attributedTitle.size()
        guard textSize.width > 0 else { return .zero }
        let iconW = image?.size.width ?? 0
        let startX = iconW > 0 ? (rect.minX + horizontalPadding + iconW + iconSpacing) : (rect.minX + horizontalPadding)
        let availW = max(0, rect.maxX - horizontalPadding - startX)
        let y = round(rect.midY - textSize.height / 2)
        return NSRect(x: startX, y: y, width: availW, height: ceil(textSize.height))
    }
}

private final class PaddedTouchBarButton: NSButton {
    let sessionID: String?

    init(sessionID: String?, horizontalPadding: CGFloat, iconSpacing: CGFloat) {
        self.sessionID = sessionID
        super.init(frame: NSRect(x: 0, y: 0, width: 80, height: 30))

        let customCell = PaddedTouchBarButtonCell(textCell: "")
        customCell.horizontalPadding = horizontalPadding
        customCell.iconSpacing = iconSpacing
        customCell.isBordered = false
        customCell.highlightsBy = [.changeGrayCellMask]
        self.cell = customCell

        self.isBordered = false
        self.wantsLayer = true
        self.layer?.cornerRadius = 6
        self.translatesAutoresizingMaskIntoConstraints = false
        self.heightAnchor.constraint(equalToConstant: 30).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unused")
    }

    override var intrinsicContentSize: NSSize {
        cell?.cellSize ?? NSSize(width: 80, height: 30)
    }

    func configure(
        title: String,
        icon: NSImage?,
        font: NSFont,
        backgroundColor: NSColor,
        foregroundColor: NSColor,
        borderColor: NSColor,
        borderWidth: CGFloat
    ) {
        self.layer?.backgroundColor = backgroundColor.cgColor
        self.layer?.borderColor = borderColor.cgColor
        self.layer?.borderWidth = borderWidth

        if let icon = icon {
            self.image = icon
            self.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        } else {
            self.image = nil
            self.imagePosition = .noImage
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = icon == nil ? .center : .left
        paragraph.lineBreakMode = .byTruncatingTail

        self.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .foregroundColor: foregroundColor,
                .font: font,
                .paragraphStyle: paragraph
            ]
        )
        self.invalidateIntrinsicContentSize()
    }
}
