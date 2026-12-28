import AVFoundation
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private let fnKey = FnKey()
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var levels = [Float](repeating: 0, count: 14)

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Goya", action: #selector(open), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Goya", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        model.onPhase = { [weak self] phase, level in self?.draw(phase, level) }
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
        fnKey.start { [weak self] down in
            MainActor.assumeIsolated { down ? self?.model.press() : self?.model.release() }
        }
    }

    @objc private func open() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: RootView(model: model)))
            window.title = "Goya"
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
            let name = phase == .working ? "ellipsis" : "waveform"
            button.image = NSImage(systemSymbolName: name, accessibilityDescription: "Goya")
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
