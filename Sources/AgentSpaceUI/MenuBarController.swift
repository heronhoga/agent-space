import AgentCore
import AppKit
import Foundation

@MainActor
public final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    public var onOpenInspector: (() -> Void)?
    public var onSelectSession: ((String) -> Void)?
    public var onToggleTouchBarOverlay: (() -> Void)?
    public var onToggleLaunchAtLogin: (() -> Void)?
    public var onRefresh: (() -> Void)?
    public var onAbout: (() -> Void)?
    public var onQuit: (() -> Void)?

    private var sessions: [AgentSession] = []
    private var isOverlayPinned: Bool = true
    private var isLaunchAtLoginEnabled: Bool = false

    public override init() {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configureButton()
        rebuildMenu()
    }

    public func update(sessions: [AgentSession], isOverlayPinned: Bool, isLaunchAtLoginEnabled: Bool) {
        self.sessions = sessions
        self.isOverlayPinned = isOverlayPinned
        self.isLaunchAtLoginEnabled = isLaunchAtLoginEnabled
        updateStatusButtonTitle()
        rebuildMenu()
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.image = ProviderIcons.appBarNSImage(size: 16, isTemplate: true)
        button.imagePosition = .imageLeading
        button.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        button.title = ""
        button.setAccessibilityLabel("AgentSpace status menu")
        statusItem.menu = menu
    }

    private func updateStatusButtonTitle() {
        guard let button = statusItem.button else { return }
        let needsInput = sessions.filter { $0.status == .needsInput }.count
        let running = sessions.filter { $0.status == .inProgress }.count

        if needsInput > 0 {
            button.imagePosition = .imageLeading
            button.title = " ?\(needsInput)"
        } else if running > 0 {
            button.imagePosition = .imageLeading
            button.title = " \(running)"
        } else {
            button.imagePosition = .imageOnly
            button.title = ""
        }
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let openItem = NSMenuItem(title: "Open Inspector", action: #selector(handleOpen), keyEquivalent: "i")
        openItem.target = self
        menu.addItem(openItem)

        let pinTitle = isOverlayPinned ? "Yield Touch Bar" : "Pin Left Touch Bar"
        let toggleBarItem = NSMenuItem(title: pinTitle, action: #selector(handleToggleBar), keyEquivalent: "t")
        toggleBarItem.target = self
        menu.addItem(toggleBarItem)

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(handleToggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = isLaunchAtLoginEnabled ? .on : .off
        menu.addItem(loginItem)

        let scanItem = NSMenuItem(title: "Refresh", action: #selector(handleRefresh), keyEquivalent: "r")
        scanItem.target = self
        menu.addItem(scanItem)

        menu.addItem(.separator())

        if sessions.isEmpty {
            let emptyItem = NSMenuItem(title: "No running agents", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for session in sessions.prefix(10) {
                let branchPart = session.shortBranchLabel.map { " (\($0))" } ?? ""
                let line = "\(session.effectiveTitle)\(branchPart) · \(session.status.label)"
                let item = NSMenuItem(title: line, action: #selector(handleSelectSession(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = session.id
                item.image = ProviderIcons.brandBadgeImage(for: session.provider, size: 16)
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let aboutItem = NSMenuItem(
            title: "About AgentSpace (\(AppVersion.current.shortDisplay))",
            action: #selector(handleAbout),
            keyEquivalent: ""
        )
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(title: "Quit", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func handleOpen() {
        onOpenInspector?()
    }

    @objc private func handleToggleBar() {
        onToggleTouchBarOverlay?()
    }

    @objc private func handleToggleLaunchAtLogin() {
        onToggleLaunchAtLogin?()
    }

    @objc private func handleRefresh() {
        onRefresh?()
    }

    @objc private func handleSelectSession(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onSelectSession?(id)
    }

    @objc private func handleAbout() {
        onAbout?()
    }

    @objc private func handleQuit() {
        onQuit?()
    }
}
