import AVFoundation
import Carbon
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private lazy var service = DictationService(model: model)
    private lazy var dictation = Dictation(model: model)
    private lazy var escape = HotKey(kVK_Escape) { [weak self] in self?.model.cancel() }
    private let stopItem = NSMenuItem(title: "Stop and Copy Text", action: #selector(stop), keyEquivalent: "")
    private let updateItem = NSMenuItem(title: "", action: #selector(showUpdate), keyEquivalent: "")
    private var statusItem: NSStatusItem!
    private let terminated = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    private var window: NSWindow?
    private var isPrompting = false
    private var whatsNew: NSWindow?
    private var livePanel: NSPanel!
    private var levels = [Float](repeating: 0, count: 14)

    private let icon: NSImage? = {
        let image = Bundle.main.image(forResource: "menubar.svg")
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        image?.accessibilityDescription = "Gooya"
        return image
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Gooya", action: #selector(open), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Today's Recap", action: #selector(showRecap), keyEquivalent: "").target = self
        stopItem.target = self
        stopItem.isHidden = true
        menu.addItem(stopItem)
        updateItem.target = self
        updateItem.isHidden = true
        menu.addItem(updateItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Gooya", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        livePanel = makeLivePanel()
        model.onLevel = { [weak self] level in self?.draw(.listening, level) }
        model.onPhase = { [weak self] phase in
            self?.draw(phase, 0)
            self?.showLivePanel(phase != .ready)
            self?.escape.isEnabled = phase == .listening
            self?.stopItem.isHidden = phase != .listening
        }
        model.onBlocked = { [weak self] in self?.open() }
        model.onUpdate = { [weak self] update in
            self?.updateItem.title = update.map { "Update to \($0.version)…" } ?? ""
            self?.updateItem.isHidden = update == nil
        }
        model.checkForUpdates()
        draw(.ready, 0)
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.refreshSystemState()
                self?.model.checkForUpdates()
                self?.promptForUpdate()
            }
        }
        NSApp.mainMenu = makeMainMenu()
        NSApp.servicesProvider = service
        NSUpdateDynamicServices()
        model.applySingleKey()
        model.onInput = { [weak self] ready in self?.dictation.isEnabled = ready }
        dictation.isEnabled = model.input == .ready
        model.onShortcut = { [weak self] in self?.dictation.applyShortcut() }
        Task {
            do { try await InputMethod.update() } catch { model.message = error.localizedDescription }
            model.refreshInput()
        }
        // Keyboards that reconnect after sleep may have lost the remap.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.model.applySingleKey() }
        }
        // Quit normally when killed, so the key gets its own job back.
        signal(SIGTERM, SIG_IGN)
        terminated.setEventHandler { NSApp.terminate(nil) }
        terminated.resume()
        model.refreshSystemState()
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        open()
        showChangelog()
    }

    func applicationWillTerminate(_ notification: Notification) { SingleKey.use(nil) }

    /// Quit in the Dock closes the window and leaves Gooya in the menu bar. Every other quit, such as
    /// from the menu bar, ⌘Q or logging out, goes through.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEQuitApplication,
              let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value,
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock"
        else { return .terminateNow }
        window?.close()
        NSApp.setActivationPolicy(.accessory)
        return .terminateCancel
    }

    /// Clicking the Dock icon brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        open()
        return false
    }

    /// Text fields need the Edit menu for ⌘C and ⌘V to work.
    private func makeMainMenu() -> NSMenu {
        let app = NSMenu()
        app.addItem(withTitle: "Hide Gooya", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Gooya", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let main = NSMenu()
        for menu in [app, edit, window] { main.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu }
        return main
    }

    /// A panel that never takes focus, so the text still goes to the app the user is typing in.
    private func makeLivePanel() -> NSPanel {
        let host = NSHostingController(rootView: LiveView(model: model))
        host.sizingOptions = .preferredContentSize
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentViewController = host
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    private func showLivePanel(_ visible: Bool) {
        guard visible else { return livePanel.orderOut(nil) }
        guard let bar = statusItem.button?.window, let screen = bar.screen ?? NSScreen.main else { return }
        let x = min(max(bar.frame.midX - 170, screen.frame.minX + 8), screen.frame.maxX - 348)
        // Stay put while visible: the icon changes width as the phase changes.
        guard !livePanel.isVisible else { return }
        livePanel.setFrameTopLeftPoint(NSPoint(x: x, y: bar.frame.minY - 6))
        livePanel.orderFrontRegardless()
    }

    @objc private func showUpdate() {
        if let page = model.update?.page { NSWorkspace.shared.open(page) }
    }

    /// Asks once per version, and waits while the user is dictating.
    private func promptForUpdate() {
        guard let update = model.update, update.version != model.promptedVersion, model.phase == .ready, !isPrompting else { return }
        alert("Gooya \(update.version) is available",
              "You have \(Update.installedVersion). Download the new version and drag it to Applications.",
              buttons: ["Download", "Later"]) { [weak self] choice in
            if choice == .alertFirstButtonReturn { NSWorkspace.shared.open(update.page) }
            self?.model.promptedVersion = update.version
        }
    }

    private func showChangelog() {
        guard let changes = model.takeChangelog() else { return }
        let view = WhatsNewView(version: Update.installedVersion, changes: changes) { [weak self] in self?.whatsNew?.close() }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "What's New"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.center()
        whatsNew = window
        window.makeKeyAndOrderFront(nil)
    }

    private func alert(_ title: String, _ text: String, buttons: [String],
                       then: @escaping @MainActor (NSApplication.ModalResponse) -> Void = { _ in }) {
        isPrompting = true
        // A modal alert started from a dispatch block would stall the main queue until it closes.
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                let alert = NSAlert()
                alert.messageText = title
                alert.informativeText = text
                buttons.forEach { alert.addButton(withTitle: $0) }
                NSApp.activate(ignoringOtherApps: true)
                then(alert.runModal())
                self?.isPrompting = false
            }
        }
    }

    /// For when the user left the text field, where the shortcut can't reach Gooya.
    @objc private func stop() { model.finish() }

    @objc private func showRecap() {
        model.showToday()
        open()
    }

    @objc private func open() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: RootView(model: model)))
            window.title = "Gooya"
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.setContentSize(NSSize(width: 860, height: 580))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func draw(_ phase: Phase, _ level: Float) {
        guard let button = statusItem.button else { return }
        guard phase == .listening else {
            levels = levels.map { _ in 0 }
            button.image = phase == .working
                ? NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Gooya is writing") : icon
            return
        }
        levels = Array(levels.dropFirst()) + [level]
        let bars = levels
        let image = NSImage(size: NSSize(width: 72, height: 18), flipped: false) { rect in
            NSColor(red: 1, green: 0x47 / 255, blue: 0x57 / 255, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).fill()
            NSColor.white.setFill()
            for (index, value) in bars.enumerated() {
                let height = 3 + CGFloat(value) * 11
                let bar = NSRect(x: 9 + CGFloat(index) * 4, y: (18 - height) / 2, width: 2, height: height)
                NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        image.isTemplate = false
        button.image = image
    }
}
