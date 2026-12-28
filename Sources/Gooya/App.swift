import AVFoundation
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private let keys = KeyWatcher()
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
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
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Gooya", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        livePanel = makeLivePanel()
        model.onPhase = { [weak self] phase, level in
            self?.draw(phase, level)
            self?.showLivePanel(phase != .ready)
        }
        draw(.ready, 0)
        startKey()
        // The global monitor only works once Accessibility is granted, so restart it when that happens.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, Accessibility.isTrusted else { return }
                if !self.model.trusted {
                    self.model.trusted = true
                    self.startKey()
                }
                timer.invalidate()
            }
        }
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        open()
    }

    private func startKey() {
        let model = model
        keys.start(
            key: { MainActor.assumeIsolated { model.talkKey } },
            onTalk: { down in MainActor.assumeIsolated { model.talkKeyChanged(down: down) } },
            onKeyDown: { code in MainActor.assumeIsolated { model.keyPressed(code) } })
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
        livePanel.setFrameTopLeftPoint(NSPoint(x: x, y: bar.frame.minY - 6))
        livePanel.orderFrontRegardless()
    }

    @objc private func open() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: RootView(model: model)))
            window.title = "Gooya"
            window.styleMask.insert(.fullSizeContentView)
            window.setContentSize(NSSize(width: 860, height: 580))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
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
