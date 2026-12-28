import Foundation
import Security

/// How Gooya talks to its input method: one JSON request and one JSON reply per connection to a Unix socket.
/// Each side checks the other's code signature, so no other program can type through the input method or
/// receive what the user said.
public enum InputLink {
    public static let appID = "com.pmzi.gooya"
    public static let inputID = "com.pmzi.inputmethod.gooya"

    public struct Request: Codable, Sendable {
        /// Nil only asks which app is focused.
        public var text: String?
        /// Insert only while this app is focused.
        public var app: String?
        public init(text: String? = nil, app: String? = nil) { (self.text, self.app) = (text, app) }
    }

    public struct Reply: Codable, Sendable {
        public enum Status: String, Codable, Sendable { case done, noField, otherApp }
        public var status: Status
        public var app: String?
        /// For debugging: how the field changed. Never its content.
        public var trace: String?
        public init(_ status: Status, app: String? = nil, trace: String? = nil) {
            (self.status, self.app, self.trace) = (status, app, trace)
        }
    }

    /// The user's private temporary folder. Not `NSTemporaryDirectory`, which depends on the environment.
    private static var path: String {
        var buffer = [CChar](repeating: 0, count: 1024)
        confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        return String(cString: buffer) + inputID
    }

    private static func withAddress<T>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            target.copyBytes(from: Array(path.utf8).prefix(target.count - 1))
        }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func prepare(_ socket: Int32) {
        var on: Int32 = 1, limit = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Blocks for up to a few seconds. Nil when the input method is not running or not Gooya's.
    public static func send(_ request: Request) -> Reply? {
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { return nil }
        defer { close(socket) }
        prepare(socket)
        guard withAddress({ connect(socket, $0, $1) }) == 0, isTrusted(socket, as: inputID),
              let data = try? JSONEncoder().encode(request), write(data, to: socket) else { return nil }
        shutdown(socket, SHUT_WR)
        return try? JSONDecoder().decode(Reply.self, from: read(socket))
    }

    /// Answers requests one at a time, forever. Call it on a background thread.
    public static func serve(_ answer: (Request) -> Reply) {
        let listener = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        unlink(path)
        guard listener >= 0, withAddress({ bind(listener, $0, $1) }) == 0, listen(listener, 8) == 0 else { return }
        while true {
            let socket = accept(listener, nil, nil)
            guard socket >= 0 else { continue }
            defer { close(socket) }
            prepare(socket)
            guard isTrusted(socket, as: appID),
                  let request = try? JSONDecoder().decode(Request.self, from: read(socket)),
                  let data = try? JSONEncoder().encode(answer(request)) else { continue }
            _ = write(data, to: socket)
        }
    }

    private static func write(_ data: Data, to socket: Int32) -> Bool {
        var rest = data[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { Darwin.write(socket, $0.baseAddress, $0.count) }
            guard count > 0 else { return false }
            rest = rest.dropFirst(count)
        }
        return true
    }

    private static func read(_ socket: Int32) -> Data {
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < 1_000_000 {
            let count = Darwin.read(socket, &buffer, buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer[..<count])
        }
        return data
    }

    /// Whether the other end is signed by the same team, has the identifier `id`, and has the hardened
    /// runtime, which keeps other programs from loading code into it.
    private static func isTrusted(_ socket: Int32, as id: String) -> Bool {
        var token = audit_token_t(), size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard let team, getsockopt(socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0 else { return false }
        let attributes = [kSecGuestAttributeAudit: Data(bytes: &token, count: Int(size))] as CFDictionary
        var code: SecCode?, requirement: SecRequirement?
        let rule = "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"\(team)\""
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return false }
        let flags = information(code)?[kSecCodeInfoFlags as String] as? UInt32 ?? 0
        return SecCodeSignatureFlags(rawValue: flags).contains(.runtime)
    }

    private static let team: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        return information(code)?[kSecCodeInfoTeamIdentifier as String] as? String
    }()

    private static func information(_ code: SecCode) -> [String: Any]? {
        var file: SecStaticCode?, result: CFDictionary?
        guard SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &result) == errSecSuccess
        else { return nil }
        return result as? [String: Any]
    }
}
