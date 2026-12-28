import AppKit
import Carbon
import InputLink

/// Installs Gooya's input method, which inserts text into the focused field of any app. macOS asks the user
/// once, and no other permission is needed.
@MainActor
enum InputMethod {
    enum Status { case missing, disabled, unselected, ready }

    private static let bundled = Bundle.main.bundleURL.appending(path: "Contents/Library/Input Methods/GooyaInput.app")
    private static let installed = URL.libraryDirectory.appending(path: "Input Methods/GooyaInput.app")
    private static let queue = DispatchQueue(label: "com.pmzi.gooya.input")

    private static var source: TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: InputLink.inputID] as CFDictionary
        return (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first
    }

    static var status: Status {
        guard FileManager.default.fileExists(atPath: installed.path), let source else { return .missing }
        func isTrue(_ key: CFString) -> Bool {
            guard let value = TISGetInputSourceProperty(source, key) else { return false }
            return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue())
        }
        guard isTrue(kTISPropertyInputSourceIsEnabled) else { return .disabled }
        return isTrue(kTISPropertyInputSourceIsSelected) ? .ready : .unselected
    }

    static func select() {
        if let source { TISSelectInputSource(source) }
    }

    /// Installs the input method and opens the system's question about it.
    static func setUp() async throws {
        InputLink.trustThisApp()
        try copy()
        TISRegisterInputSource(installed as CFURL)
        // Rereads the list, as System Settings does after a change.
        DistributedNotificationCenter.default().postNotificationName(
            .init("AppleEnabledInputSourcesChangedNotification"), object: nil, userInfo: nil, deliverImmediately: true)
        // The question only appears when System Settings starts with it.
        let settings = ["com.apple.systempreferences", "com.apple.Keyboard-Settings.extension"]
            .flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
        settings.forEach { $0.terminate() }
        try await Task.sleep(for: .seconds(settings.isEmpty ? 0.4 : 1.5))
        dropStaleLists()
        guard let source else { throw GooyaError("macOS did not find Gooya's input method. Log out and in, then try again.") }
        TISEnableInputSource(source)
    }

    /// Replaces an installed input method from an earlier version.
    static func update() async throws {
        InputLink.trustThisApp()
        guard status != .missing, !FileManager.default.contentsEqual(atPath: bundled.path, andPath: installed.path) else { return }
        let wasReady = status == .ready
        try copy()
        let old = NSRunningApplication.runningApplications(withBundleIdentifier: InputLink.inputID)
        old.forEach { $0.forceTerminate() }
        guard wasReady, let source else { return }
        // Without this, open apps keep talking to the old process.
        TISDeselectInputSource(source)
        try await Task.sleep(for: .seconds(0.3))
        TISSelectInputSource(source)
    }

    private static func copy() throws {
        let files = FileManager.default
        try files.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
        let new = installed.deletingLastPathComponent().appending(path: ".GooyaInput.new")
        try? files.removeItem(at: new)
        try files.copyItem(at: bundled, to: new)
        try? files.removeItem(at: installed)
        try files.moveItem(at: new, to: installed)
    }

    /// Each sandboxed app caches the list of input methods, and macOS doesn't refresh those caches. An app
    /// with an old list ignores the new input method. Without a cache, the app writes a new one when it opens.
    private static func dropStaleLists() {
        var buffer = [CChar](repeating: 0, count: 1024)
        confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
        let caches = URL(filePath: String(cString: buffer)), files = FileManager.default
        for app in (try? files.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? [] {
            let list = app.appending(path: "com.apple.IntlDataCache.le.kbdx")
            guard let data = try? Data(contentsOf: list), data.range(of: Data((InputLink.inputID + "\0").utf8)) == nil else { continue }
            try? files.removeItem(at: list)
            try? files.removeItem(at: app.appending(path: "com.apple.IntlDataCache.le"))
        }
    }

    // MARK: Typing

    /// The bundle identifier of the app with the focused text field, or nil when there is none.
    static func focusedApp() async -> String? {
        let reply = await send(.init())
        return reply?.status == .done ? reply?.app : nil
    }

    /// Whether the text went in. Requests run in order.
    static func insert(_ text: String, into app: String?) async -> Bool {
        await send(.init(text: text, app: app))?.status == .done
    }

    private static func send(_ request: InputLink.Request) async -> InputLink.Reply? {
        await withCheckedContinuation { continuation in
            queue.async {
                let reply = InputLink.send(request)
                if UserDefaults.standard.bool(forKey: "debugInput") {
                    NSLog("input: %@ %@ %@", reply?.status.rawValue ?? "no answer", reply?.app ?? "-", reply?.trace ?? "-")
                }
                continuation.resume(returning: reply)
            }
        }
    }
}
