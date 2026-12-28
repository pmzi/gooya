import AppKit
import InputLink
import InputMethodKit

/// Gooya's input method. It is a palette, like Apple's Dictation: it stays selected next to the keyboard
/// layout, and only inserts the text Gooya sends. It never receives keys.
@objc(GooyaInputController)
final class GooyaInputController: IMKInputController {
    /// The session of the focused text field.
    static weak var current: GooyaInputController?

    override func activateServer(_ sender: Any!) { Self.current = self }

    override func deactivateServer(_ sender: Any!) {
        if Self.current === self { Self.current = nil }
    }

    override func recognizedEvents(_ sender: Any!) -> Int { 0 }
    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool { false }
}

/// Where the cursor is and how long the text is. Shows whether text arrived, without reading it.
private struct Position: Equatable, CustomStringConvertible {
    let selection: NSRange
    let length: Int

    init(_ client: IMKTextInput) { (selection, length) = (client.selectedRange(), client.length()) }

    /// What a session without a text field reports.
    var isDead: Bool { selection.location == NSNotFound && (length == NSNotFound || length >= Int(Int32.max)) }
    var description: String { "\(selection.location)+\(selection.length)/\(length)" }
}

/// Return would run the line in a terminal.
private let terminals = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
                         "org.alacritty", "com.github.wez.wezterm", "dev.warp.Warp-Stable"]

private func answer(_ request: InputLink.Request) -> InputLink.Reply {
    guard let client = GooyaInputController.current?.client() else { return .init(.noField, trace: "no session") }
    let app = client.bundleIdentifier()
    let before = Position(client)
    guard !before.isDead else { return .init(.noField, app: app, trace: "dead session \(before)") }
    if let expected = request.app, expected != app { return .init(.otherApp, app: app) }
    guard var text = request.text, !text.isEmpty else { return .init(.done, app: app, trace: "\(before)") }
    if let app, terminals.contains(app) { text = text.replacingOccurrences(of: "\n", with: " ") }
    client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    // Not every field reports a change, so an unchanged one is no error.
    var after = Position(client)
    let end = Date.now.addingTimeInterval(0.1)
    while after == before, Date.now < end {
        Thread.sleep(forTimeInterval: 0.005)
        after = Position(client)
    }
    return .init(.done, app: app, trace: "\(before) -> \(after)")
}

let server = IMKServer(name: InputLink.inputID + "_Connection", bundleIdentifier: InputLink.inputID)
Thread.detachNewThread {
    InputLink.serve { request in DispatchQueue.main.sync { answer(request) } }
}
NSApplication.shared.run()
