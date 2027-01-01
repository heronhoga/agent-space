import AgentCore
import AppKit
import Combine
import SwiftUI

@MainActor
public final class InspectorWindow: NSWindow {
    public weak var touchBarSource: TouchBarController?
    public weak var store: AppStore?

    public override func makeTouchBar() -> NSTouchBar? {
        // Keep the global systemTouchBar continuously active when pinned so sliding
        // between Spaces never triggers a windowTouchBar -> systemTouchBar blink.
        if touchBarSource?.isGlobalOverlayPinned == true {
            return nil
        }
        return touchBarSource?.makeWindowTouchBar()
    }

    public override func keyDown(with event: NSEvent) {
        // Support Up and Down arrow navigation across sessions when not editing a text field.
        if !(firstResponder is NSTextView) {
            if event.keyCode == 126 {
                store?.selectAdjacentSession(offset: -1)
                return
            } else if event.keyCode == 125 {
                store?.selectAdjacentSession(offset: 1)
                return
            }
        }
        super.keyDown(with: event)
    }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    public let store: AppStore
    public let touchBarController = TouchBarController()
    public var menuBarController: MenuBarController?
    public var window: InspectorWindow?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var isRelaunchOnLoginDisabled = false
    private var cancellables: Set<AnyCancellable> = []

    /// Overridable terminal-focus action (defaults to `store.goToTerminal(for:)`).
    public var terminalFocusAction: ((AgentSession) -> Void)?

    public nonisolated static let showInspectorNotification = Notification.Name("com.hoga.agentspace.showInspector")
    public nonisolated static let reattachTouchBarNotification = Notification.Name("com.hoga.agentspace.reattachTouchBar")

    public convenience override init() {
        self.init(store: AppStore())
    }

    public init(store: AppStore) {
        self.store = store
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        DistributedNotificationCenter.default().addObserver(
            forName: Self.showInspectorNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.presentInspectorWindow(selectingSessionID: nil)
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Self.reattachTouchBarNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.touchBarController.reattachIfPinned()
            }
        }
        NSApp.setActivationPolicy(.regular)
        syncRelaunchOnLoginPolicy(launchAtLoginEnabled: store.isLaunchAtLoginEnabled)
        setupMainMenu()

        let menuBar = MenuBarController()
        self.menuBarController = menuBar

        wireCallbacks(menuBar: menuBar)
        setupWindow()

        let forceAttach = CommandLine.arguments.contains("--attach-touchbar")
        if forceAttach && !store.isGlobalTouchBarPinned {
            store.isGlobalTouchBarPinned = true
        }

        menuBar.update(
            sessions: store.sessions,
            isOverlayPinned: store.isGlobalTouchBarPinned,
            isLaunchAtLoginEnabled: store.isLaunchAtLoginEnabled
        )

        touchBarController.start(initiallyPinned: store.isGlobalTouchBarPinned)
        store.startMonitoring()

        if forceAttach {
            // Re-attach once ControlStrip/TouchBarServer finish initializing after login.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.touchBarController.reattachIfPinned()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.touchBarController.reattachIfPinned()
            }
        }

        if !CommandLine.arguments.contains("--background") {
            presentInspectorWindow(selectingSessionID: nil)
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            presentInspectorWindow(selectingSessionID: nil)
        }
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the menu bar and on the Touch Bar after the inspector window closes.
        false
    }

    private func wireCallbacks(menuBar: MenuBarController) {
        store.onSessionsUpdated = { [weak self] sessions in
            guard let self = self else { return }
            self.touchBarController.update(sessions: sessions)
            self.menuBarController?.update(
                sessions: sessions,
                isOverlayPinned: self.store.isGlobalTouchBarPinned,
                isLaunchAtLoginEnabled: self.store.isLaunchAtLoginEnabled
            )
        }

        store.onPinToggleRequested = { [weak self] pinned in
            guard let self = self else { return }
            self.touchBarController.setGlobalOverlayPinned(pinned)
            self.window?.touchBar = nil
            self.menuBarController?.update(
                sessions: self.store.sessions,
                isOverlayPinned: pinned,
                isLaunchAtLoginEnabled: self.store.isLaunchAtLoginEnabled
            )
        }

        touchBarController.onSelectSession = { [weak self] sessionID in
            self?.focusTerminalFromTouchBar(sessionID: sessionID)
        }

        touchBarController.onOpenInspector = { [weak self] in
            self?.presentInspectorWindow(selectingSessionID: nil)
        }

        touchBarController.onPinStateChanged = { [weak self] pinned in
            guard let self = self else { return }
            self.store.syncPinStateFromTouchBar(pinned)
            self.menuBarController?.update(
                sessions: self.store.sessions,
                isOverlayPinned: pinned,
                isLaunchAtLoginEnabled: self.store.isLaunchAtLoginEnabled
            )
        }

        menuBar.onOpenInspector = { [weak self] in
            self?.presentInspectorWindow(selectingSessionID: nil)
        }

        menuBar.onSelectSession = { [weak self] sessionID in
            self?.presentInspectorWindow(selectingSessionID: sessionID)
        }

        menuBar.onToggleTouchBarOverlay = { [weak self] in
            self?.store.toggleGlobalTouchBar()
        }

        menuBar.onToggleLaunchAtLogin = { [weak self] in
            self?.store.toggleLaunchAtLogin()
        }

        menuBar.onRefresh = { [weak self] in
            self?.store.refreshNow(userInitiated: true)
        }

        menuBar.onAbout = { [weak self] in
            self?.showAboutPanel()
        }

        menuBar.onQuit = {
            NSApp.terminate(nil)
        }

        store.$isLaunchAtLoginEnabled
            .sink { [weak self] enabled in
                guard let self = self else { return }
                self.syncRelaunchOnLoginPolicy(launchAtLoginEnabled: enabled)
                self.launchAtLoginMenuItem?.state = enabled ? .on : .off
                self.menuBarController?.update(
                    sessions: self.store.sessions,
                    isOverlayPinned: self.store.isGlobalTouchBarPinned,
                    isLaunchAtLoginEnabled: enabled
                )
            }
            .store(in: &cancellables)

        store.$themeMode
            .sink { [weak self] mode in
                self?.applyWindowAppearance(mode)
            }
            .store(in: &cancellables)
    }

    public func setupWindow() {
        let contentView = InspectorWindowView(store: store)
        let hosting = NSHostingController(rootView: contentView)

        let win = InspectorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "AgentSpace"
        win.subtitle = AppVersion.current.shortDisplay
        win.contentViewController = hosting
        win.touchBarSource = touchBarController
        win.store = store
        win.delegate = self
        win.isReleasedWhenClosed = false
        win.center()
        win.setFrameAutosaveName("AgentSpaceInspectorWindow")
        self.window = win
        applyWindowAppearance(store.themeMode)
    }

    private func applyWindowAppearance(_ mode: AppThemeMode) {
        let appearanceName: NSAppearance.Name = (mode == .dark) ? .darkAqua : .aqua
        window?.appearance = NSAppearance(named: appearanceName)
    }

    private func syncRelaunchOnLoginPolicy(launchAtLoginEnabled: Bool) {
        // When Launch at Login (launchd LaunchAgent) is enabled, opt out of macOS Resume
        // ("Reopen windows when logging back in") so loginwindow doesn't spawn a second instance on reboot.
        if launchAtLoginEnabled && !isRelaunchOnLoginDisabled {
            NSApp.disableRelaunchOnLogin()
            isRelaunchOnLoginDisabled = true
        } else if !launchAtLoginEnabled && isRelaunchOnLoginDisabled {
            NSApp.enableRelaunchOnLogin()
            isRelaunchOnLoginDisabled = false
        }
    }

    public func focusTerminalFromTouchBar(sessionID: String) {
        store.selectSession(id: sessionID)
        guard let session = store.sessions.first(where: { $0.id == sessionID }) else {
            return
        }
        if let customAction = terminalFocusAction {
            customAction(session)
        } else {
            store.goToTerminal(for: session)
        }
        if store.isGlobalTouchBarPinned {
            touchBarController.reattachIfPinned()
        }
    }

    public func presentInspectorWindow(selectingSessionID sessionID: String?) {
        if window == nil {
            setupWindow()
        }
        if let id = sessionID {
            store.selectSession(id: id)
        }
        guard let win = window else { return }
        if !store.isGlobalTouchBarPinned {
            win.touchBar = nil
        }
        if win.isMiniaturized {
            win.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        if store.isGlobalTouchBarPinned {
            touchBarController.reattachIfPinned()
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        let aboutItem = NSMenuItem(title: "About AgentSpace", action: #selector(showAboutPanelFromMenu), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Configure Lifecycle Hooks...", action: #selector(openHooksFromMenu), keyEquivalent: ",")
        let loginMenuItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLoginFromMenu), keyEquivalent: "")
        loginMenuItem.target = self
        loginMenuItem.state = store.isLaunchAtLoginEnabled ? .on : .off
        appMenu.addItem(loginMenuItem)
        self.launchAtLoginMenuItem = loginMenuItem
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide AgentSpace", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit AgentSpace", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "Session")
        fileMenu.addItem(withTitle: "Show Inspector Window", action: #selector(showInspectorFromMenu), keyEquivalent: "1")
        fileMenu.addItem(withTitle: "Scan Local Agents Now", action: #selector(scanNowFromMenu), keyEquivalent: "r")
        fileMenu.addItem(withTitle: "Toggle Left Touch Bar Overlay", action: #selector(toggleTouchBarFromMenu), keyEquivalent: "t")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Toggle Light / Dark Theme", action: #selector(toggleThemeFromMenu), keyEquivalent: "l")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Increase Text Size", action: #selector(zoomInFromMenu), keyEquivalent: "=")
        viewMenu.addItem(withTitle: "Decrease Text Size", action: #selector(zoomOutFromMenu), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "Actual Text Size (100%)", action: #selector(zoomResetFromMenu), keyEquivalent: "0")
        viewMenuItem.submenu = viewMenu

        NSApp.mainMenu = mainMenu
    }

    public func showAboutPanel() {
        let version = AppVersion.current
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "AgentSpace",
            .applicationVersion: version.shortVersion,
            .version: version.buildNumber
        ])
    }

    @objc private func showAboutPanelFromMenu() {
        showAboutPanel()
    }

    @objc private func showInspectorFromMenu() {
        presentInspectorWindow(selectingSessionID: nil)
    }

    @objc private func openHooksFromMenu() {
        presentInspectorWindow(selectingSessionID: nil)
        store.refreshHookStatuses()
        store.isHooksSheetPresented = true
    }

    @objc private func scanNowFromMenu() {
        store.refreshNow(userInitiated: true)
    }

    @objc private func toggleTouchBarFromMenu() {
        store.toggleGlobalTouchBar()
    }

    @objc private func toggleLaunchAtLoginFromMenu() {
        store.toggleLaunchAtLogin()
    }

    @objc private func toggleThemeFromMenu() {
        store.toggleTheme()
    }

    @objc private func zoomInFromMenu() {
        store.stepZoom(up: true)
    }

    @objc private func zoomOutFromMenu() {
        store.stepZoom(up: false)
    }

    @objc private func zoomResetFromMenu() {
        store.resetZoom()
    }
}
