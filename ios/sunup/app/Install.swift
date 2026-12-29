import CryptoKit
import UIKit

@_silgen_name("sunup_assemble")
private func sunup_assemble(
    _ facts: UnsafePointer<CChar>, _ jar: UnsafePointer<CChar>, _ index: UnsafePointer<CChar>,
    _ store: UnsafePointer<CChar>, _ out: UnsafePointer<CChar>
) -> UnsafeMutablePointer<CChar>?
@_silgen_name("sunup_free")
private func sunup_free(_ text: UnsafeMutablePointer<CChar>?)

struct InstallError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Downloads Minecraft from Mojang's own servers and builds the game files on this device. Call it only
/// for an account that owns Java Edition. What is already downloaded is kept, so a stopped install goes on.
enum GameInstall {
    enum Step { case downloading(Int64, of: Int64), building }

    /// Tables computed from the game, the same for every player (docs/prepare-without-java.md).
    /// build.sh adds them; a build without them can't install the game.
    static let tables = Bundle.main.url(forResource: "facts", withExtension: "zip")
    /// Shown before the install: the download, and the space needed while it is built.
    static let download = "530 MB"
    private static let space: Int64 = 1_300_000_000

    private static let versions = URL(string: "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json")!
    private static let work = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("install", isDirectory: true)
    /// Small enough that a slow connection finishes each one, and a dropped one loses little.
    private static let piece: Int64 = 256 << 10
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 60
        return URLSession(configuration: settings)
    }()

    private struct Versions: Decodable {
        struct Entry: Decodable { let id: String; let url: URL; let sha1: String }
        let versions: [Entry]
    }
    private struct Remote: Decodable { let url: URL; let sha1: String; let size: Int64 }
    private struct Version: Decodable {
        struct Downloads: Decodable { let client: Remote }
        let assetIndex: Remote
        let downloads: Downloads
    }
    private struct Index: Decodable {
        struct Object: Decodable { let hash: String; let size: Int64 }
        let objects: [String: Object]
    }

    static func run(_ report: @escaping @MainActor (Step) -> Void) async throws {
        guard let tables else {
            throw InstallError(message: "This build of Sunup can't install Minecraft.")
        }
        let files = FileManager.default
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        try keepOutOfBackups(work)
        guard GameFiles.free + GameFiles.size(work) > space else {
            throw InstallError(message: "Not enough space. Free up about 1.3 GB, then try again.")
        }
        await report(.downloading(0, of: 0))

        let list = try JSONDecoder().decode(Versions.self, from: try await fetch(versions))
        guard let entry = list.versions.first(where: { $0.id == Modrinth.game }) else {
            throw InstallError(message: "Mojang no longer lists Minecraft \(Modrinth.game).")
        }
        let version = try JSONDecoder().decode(Version.self, from: try await fetch(entry.url, sha1: entry.sha1))
        let indexData = try await fetch(version.assetIndex.url, sha1: version.assetIndex.sha1)
        let index = work.appendingPathComponent("index.json")
        try indexData.write(to: index, options: .atomic)
        // The launcher's icons are in the list too; the game doesn't read them.
        let objects = try JSONDecoder().decode(Index.self, from: indexData).objects
            .filter { !$0.key.hasPrefix("icons/") }
        guard objects.allSatisfy({ name, object in
            !name.hasPrefix("/") && !name.split(separator: "/").contains("..")
                && object.hash.count == 40 && object.hash.allSatisfy(\.isHexDigit)
        }) else { throw InstallError(message: "Mojang's list of files can't be read.") }

        let store = work.appendingPathComponent("store", isDirectory: true)
        func stored(_ hash: String) -> URL { store.appendingPathComponent("objects/\(hash.prefix(2))/\(hash)") }
        let client = version.downloads.client
        let jar = work.appendingPathComponent("client.jar")
        // Two names can share one file.
        let sizes = Dictionary(objects.values.map { ($0.hash, $0.size) }, uniquingKeysWith: { a, _ in a })
        // The biggest first, so the last seconds aren't spent on one file.
        var waiting = [(client.url, jar, client.sha1, client.size)]
        waiting += sizes.sorted { $0.value > $1.value }.map { hash, size in
            (URL(string: "https://resources.download.minecraft.net/\(hash.prefix(2))/\(hash)")!,
             stored(hash), hash, size)
        }
        let count = Count(total: waiting.reduce(0) { $0 + $1.3 }, report: report)
        try await withThrowingTaskGroup(of: Int64.self) { group in
            // Too much at once starves on a slow connection until it all times out, so what is asked for
            // at one time stays under 1.5 MB: six pieces of big files, or many small files.
            var next = 0, asked: Int64 = 0, running = 0
            while next < waiting.count || running > 0 {
                while next < waiting.count, running < 32, asked + min(waiting[next].3, piece) <= 6 * piece {
                    let (url, file, sha1, size) = waiting[next]
                    next += 1; running += 1; asked += min(size, piece)
                    group.addTask {
                        try await save(url, to: file, sha1: sha1, size: size, count)
                        return min(size, piece)
                    }
                }
                if let finished = try await group.next() { asked -= finished; running -= 1 }
            }
        }

        await report(.building)
        let built = work.appendingPathComponent("resources", isDirectory: true)
        try? files.removeItem(at: built)
        for (name, object) in objects where name.hasPrefix("minecraft/sounds") {
            let target = built.appendingPathComponent("assets/\(name)")
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            // On one volume this is a clone, so it takes no more space.
            try files.copyItem(at: stored(object.hash), to: target)
        }
        try Task.checkCancellation()
        if let error = sunup_assemble(tables.path, jar.path, index.path, store.path, built.path) {
            defer { sunup_free(error) }
            throw InstallError(message: "The game files can't be built: \(String(cString: error))")
        }
        try Task.checkCancellation()
        // An empty folder may be there already. One with files in it is never replaced.
        guard !Game.hasFiles else { throw InstallError(message: "There are game files on this device already.") }
        if files.fileExists(atPath: Game.resources.path) { try files.removeItem(at: Game.resources) }
        try files.moveItem(at: built, to: Game.resources)
        try? keepOutOfBackups(Game.resources)
        try? files.removeItem(at: work)
    }

    /// It can all be downloaded again.
    private static func keepOutOfBackups(_ folder: URL) throws {
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    /// The bytes that are here, told to the screen once for every megabyte.
    private actor Count {
        private var done: Int64 = 0, shown: Int64 = -1
        private let total: Int64, report: @MainActor (Step) -> Void
        init(total: Int64, report: @escaping @MainActor (Step) -> Void) { (self.total, self.report) = (total, report) }

        func add(_ bytes: Int64) async {
            done += bytes
            guard done / 1_000_000 != shown else { return }
            shown = done / 1_000_000
            await report(.downloading(done, of: total))
        }
    }

    private static func save(_ url: URL, to file: URL, sha1: String, size: Int64, _ count: Count) async throws {
        let files = FileManager.default
        func length(_ file: URL) -> Int64? {
            (try? files.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value
        }
        // Named so only after its check, so the right size means the right file.
        if length(file) == size { return await count.add(size) }
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard size > piece else {
            try await fetch(url, sha1: sha1).write(to: file, options: .atomic)
            return await count.add(size)
        }
        let part = file.appendingPathExtension("part")
        var have = length(part) ?? 0
        if have > size { try files.removeItem(at: part); have = 0 }
        if have == 0 { try Data().write(to: part) }
        await count.add(have)
        let handle = try FileHandle(forWritingTo: part)
        defer { try? handle.close() }
        try handle.seekToEnd()
        while have < size {
            let data = try await fetch(url, bytes: have..<min(have + piece, size))
            try handle.write(contentsOf: data)
            have += Int64(data.count)
            await count.add(Int64(data.count))
        }
        guard hash(try Data(contentsOf: part, options: .mappedIfSafe)) == sha1 else {
            try files.removeItem(at: part)
            throw InstallError(message: "A file from Mojang arrived damaged. Try again.")
        }
        try? files.removeItem(at: file)
        try files.moveItem(at: part, to: file)
    }

    private static func hash(_ data: Data) -> String {
        Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Tries again after a dropped connection, and waits while Sunup isn't on screen: iOS stops downloads then.
    private static func fetch(_ url: URL, sha1: String? = nil, bytes: Range<Int64>? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        if let bytes { request.setValue("bytes=\(bytes.lowerBound)-\(bytes.upperBound - 1)", forHTTPHeaderField: "Range") }
        var tries = 0
        while true {
            try Task.checkCancellation()
            do {
                let (data, response) = try await session.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == (bytes == nil ? 200 : 206),
                      bytes == nil || data.count == bytes?.count else { throw URLError(.badServerResponse) }
                if let sha1, hash(data) != sha1 { throw URLError(.cannotDecodeRawData) }
                return data
            } catch {
                try Task.checkCancellation()
                if await UIApplication.shared.applicationState == .active { tries += 1 }
                if tries == 8 {
                    throw InstallError(message: "The download stopped: \(error.localizedDescription) "
                        + "Try again and it goes on from there.")
                }
                try await Task.sleep(nanoseconds: UInt64(max(tries, 1)) * 1_000_000_000)
            }
        }
    }
}
