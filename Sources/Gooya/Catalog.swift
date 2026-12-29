import CryptoKit
import Foundation

struct GooyaError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Language: Identifiable, Hashable, Decodable {
    let id: String
    let name: String
    /// The code the models know this language by, when it isn't the id.
    let code: String?
}

/// One downloadable TinyASR model. Several languages can share it.
struct Pack: Identifiable, Decodable {
    let id: String
    let bytes: Int
    let sha256: String
    let languages: [Language]

    /// Shipped inside the app.
    var isBundled: Bool { FileManager.default.fileExists(atPath: Pack.bundled.appendingPathComponent("\(id).tzf").path) }
    var downloadedFile: URL { Pack.downloads.appendingPathComponent("\(id).tzf") }
    var file: URL { isBundled ? Pack.bundled.appendingPathComponent("\(id).tzf") : downloadedFile }
    var isInstalled: Bool { FileManager.default.fileExists(atPath: file.path) }

    static let bundled = Bundle.main.resourceURL!.appendingPathComponent("models")
    static let downloads = URL.applicationSupportDirectory.appendingPathComponent("Gooya/models")
}

struct Catalog: Decodable {
    let baseURL: URL
    let packs: [Pack]

    static let shared: Catalog = {
        let url = Bundle.main.url(forResource: "catalog", withExtension: "json")!
        return try! JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }()

    func pack(for language: String) -> Pack? {
        packs.first { $0.languages.contains { $0.id == language } }
    }

    func language(_ id: String) -> Language? {
        packs.lazy.flatMap(\.languages).first { $0.id == id }
    }

    /// What TinyASR and the language detector call the language `id`.
    func code(_ id: String) -> String { language(id)?.code ?? id }

    var installedLanguages: [Language] { packs.filter(\.isInstalled).flatMap(\.languages) }

    /// Downloads a pack, checks it against the catalog's SHA-256 and unpacks it.
    func install(_ pack: Pack) async throws {
        let (archive, response) = try await URLSession.shared.download(from: baseURL.appendingPathComponent("\(pack.id).tzf.gz"))
        defer { try? FileManager.default.removeItem(at: archive) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw GooyaError("The download failed. Try again.") }
        let digest = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe))
        guard digest.map({ String(format: "%02x", $0) }).joined() == pack.sha256 else {
            throw GooyaError("The download was damaged. Try again.")
        }
        try FileManager.default.createDirectory(at: Pack.downloads, withIntermediateDirectories: true)
        let partial = Pack.downloads.appendingPathComponent("\(pack.id).partial")
        FileManager.default.createFile(atPath: partial.path, contents: nil)
        let output = try FileHandle(forWritingTo: partial)
        let gunzip = Process()
        gunzip.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        gunzip.arguments = ["-c"]
        gunzip.standardInput = try FileHandle(forReadingFrom: archive)
        gunzip.standardOutput = output
        try gunzip.run()
        gunzip.waitUntilExit()
        try output.close()
        guard gunzip.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: partial)
            throw GooyaError("The download could not be unpacked.")
        }
        try? FileManager.default.removeItem(at: pack.downloadedFile)
        try FileManager.default.moveItem(at: partial, to: pack.downloadedFile)
    }
}
