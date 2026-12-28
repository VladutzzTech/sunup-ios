import CryptoKit
import Foundation

struct AddOnError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum AddOnKind: String, Codable, CaseIterable, Identifiable {
    case mod, resourcepack, shader, datapack
    var id: String { rawValue }

    var title: String {
        switch self {
        case .mod: return "Mods"
        case .resourcepack: return "Resource packs"
        case .shader: return "Shaders"
        case .datapack: return "Data packs"
        }
    }

    var note: String {
        switch self {
        case .mod: return "Horizon can't run Java code. Sunup converts a mod's blocks, items and recipes, and tells you if nothing would work."
        case .resourcepack:
            return GameFiles.played ? "New packs are turned on the next time you play."
                : "Play once first. After that, new packs are turned on for you."
        case .shader: return "Experimental on iPhone, and slower. Turn one on under Installed."
        case .datapack: return "Goes into one world. Horizon runs only part of what some packs do."
        }
    }

    var loaders: [String] {
        switch self {
        case .mod: return ["fabric", "neoforge", "forge", "quilt"]
        case .resourcepack: return ["minecraft"]
        case .shader: return ["iris", "optifine"]
        case .datapack: return ["datapack"]
        }
    }
}

struct Project: Decodable, Identifiable {
    let id: String
    let title: String
    let description: String
    let author: String
    let downloads: Int
    let icon: String?

    enum CodingKeys: String, CodingKey {
        case id = "project_id", title, description, author, downloads, icon = "icon_url"
    }
}

/// Modrinth's public API: https://docs.modrinth.com
enum Modrinth {
    static let game = "26.4.1"
    static let page = 20

    struct Results: Decodable {
        let hits: [Project]
        let total: Int
        enum CodingKeys: String, CodingKey { case hits, total = "total_hits" }
    }

    struct Version: Decodable {
        let id: String
        let files: [File]
        struct File: Decodable {
            let url: URL
            let filename: String
            let primary: Bool
            let size: Int64
            let hashes: Hashes
        }
        struct Hashes: Decodable { let sha512: String }
    }

    static func search(_ text: String, kind: AddOnKind, from offset: Int) async throws -> Results {
        var facets = [["project_type:\(kind.rawValue)"], ["versions:\(game)"]]
        if kind == .shader { facets.append(kind.loaders.map { "categories:\($0)" }) }
        return try await get("search", [
            "query": text, "facets": try json(facets), "offset": "\(offset)", "limit": "\(page)",
            "index": text.isEmpty ? "downloads" : "relevance",
        ])
    }

    static func newest(_ project: String, kind: AddOnKind) async throws -> Version.File {
        let versions: [Version] = try await get("project/\(project)/version", [
            "game_versions": try json([game]), "loaders": try json(kind.loaders),
        ])
        guard let files = versions.first?.files, let file = files.first(where: \.primary) ?? files.first
        else { throw AddOnError("There is no version for Minecraft \(game).") }
        return file
    }

    /// Downloads into `folder` and checks the file's size and SHA-512.
    static func download(_ file: Version.File, into folder: URL) async throws -> URL {
        guard file.url.scheme == "https", file.url.host == "cdn.modrinth.com" else {
            throw AddOnError("The download isn't on Modrinth's own server, so it was not opened.")
        }
        guard file.size <= 512 << 20 else { throw AddOnError("This file is over 512 MB.") }
        // Converting and unpacking need room beside the download.
        guard GameFiles.free > file.size * 3 + 200 << 20 else {
            throw AddOnError("There isn't enough free space on this device.")
        }
        let (temporary, response) = try await URLSession.shared.download(for: request(file.url))
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw AddOnError("Modrinth could not send the file. Try again.")
        }
        let digest = try sha512(temporary)
        guard digest == file.hashes.sha512.lowercased() else {
            throw AddOnError("The download doesn't match its checksum, so it was thrown away. Try again.")
        }
        let target = folder.appendingPathComponent("download")
        try FileManager.default.moveItem(at: temporary, to: target)
        return target
    }

    static func sha512(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA512()
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func json(_ value: some Encodable) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("sunup-ios/\(About.version)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func get<T: Decodable>(_ path: String, _ query: [String: String]) async throws -> T {
        var parts = URLComponents(string: "https://api.modrinth.com/v2/\(path)")!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents leaves "+" alone, which servers read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let (data, response) = try await URLSession.shared.data(for: request(parts.url!))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw AddOnError("Modrinth isn't answering right now. Try again.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// An add-on Sunup installed, kept in sunup-addons.json.
struct Installed: Codable, Identifiable, Equatable {
    let project: String
    let title: String
    let kind: AddOnKind
    /// The file's name, or a mod's ID.
    let name: String
    var world: String?
    var note: String?
    var id: String { "\(kind.rawValue)/\(world ?? "")/\(name)" }

    var url: URL {
        let home = GameFiles.home
        switch kind {
        case .mod: return home.appendingPathComponent("horizon-mods/\(name)")
        case .resourcepack: return home.appendingPathComponent("resourcepacks/\(name)")
        case .shader: return home.appendingPathComponent("shaderpacks/\(name)")
        case .datapack: return GameFiles.saves.appendingPathComponent("\(world ?? "")/datapacks/\(name)")
        }
    }
}

/// Installing, switching and removing, on the game's own files.
enum AddOnStore {
    private static var record: URL { GameFiles.home.appendingPathComponent("sunup-addons.json") }

    static func load() throws -> [Installed] {
        guard FileManager.default.fileExists(atPath: record.path) else { return [] }
        return try JSONDecoder().decode([Installed].self, from: Data(contentsOf: record))
            .filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    private static func save(_ list: [Installed]) throws {
        try JSONEncoder().encode(list).write(to: record, options: .atomic)
    }

    static func install(_ project: Project, kind: AddOnKind, world: String?) async throws -> Installed {
        let file = try await Modrinth.newest(project.id, kind: kind)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("addon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let download = try await Modrinth.download(file, into: work)
        try Task.checkCancellation()

        var list = try load()
        let item: Installed, source: URL
        var namespaces: [String] = []
        if kind == .mod {
            let jar = work.appendingPathComponent("mod.jar")
            try FileManager.default.moveItem(at: download, to: jar)
            let out = work.appendingPathComponent("out")
            let check = try ModCheck.run(jar: jar, out: out)
            guard check.verdict != "no" else {
                throw AddOnError("\(project.title) doesn't run in Horizon. \(check.summary)")
            }
            guard check.modId.range(of: "^[a-z0-9_]{1,64}$", options: .regularExpression) != nil else {
                throw AddOnError("This mod's ID can't be used in Horizon.")
            }
            var notes = check.skipped
            if !check.depends.isEmpty { notes.append("Asks for: " + check.depends.joined(separator: ", ")) }
            let left = notes.prefix(6).joined(separator: "\n")
            item = Installed(project: project.id, title: project.title, kind: kind, name: check.modId,
                             note: check.verdict == "works" && left.isEmpty ? nil : "Works in part. " + left)
            source = out.appendingPathComponent("carry")
            namespaces = check.namespaces + [check.modId]
        } else {
            let name = try safeName(file.filename)
            item = Installed(project: project.id, title: project.title, kind: kind, name: name,
                             world: kind == .datapack ? world : nil)
            source = download
        }
        try Task.checkCancellation()

        let old = list.first { $0.project == item.project && $0.kind == kind && $0.world == item.world }
        if let other = list.first(where: { $0.id == item.id && $0.project != item.project }) {
            throw AddOnError("\(item.title) uses the same name as \(other.title). Remove that one first.")
        }
        if kind == .mod { try refuseClash(item, old: old, namespaces: namespaces) }
        // Something else already there, such as a pack copied in by hand, is never replaced.
        if FileManager.default.fileExists(atPath: item.url.path), !list.contains(where: { $0.id == item.id }) {
            throw AddOnError("\(item.name) is already in that folder and wasn't added by Sunup.")
        }
        let wasOn = old.map(isOn)
        try FileManager.default.createDirectory(
            at: item.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: item.url.path) {
            _ = try FileManager.default.replaceItemAt(item.url, withItemAt: source)
        } else {
            try FileManager.default.moveItem(at: source, to: item.url)
        }
        // Recorded at once, so a failure further down leaves nothing the player can't remove.
        list.removeAll { $0.id == item.id }
        list.append(item)
        try save(list)
        // A shader can be too much for a phone, so the player turns it on.
        if kind != .resourcepack || GameFiles.played { try set(item, on: wasOn ?? (kind != .shader)) }
        if let old, old.id != item.id {
            try set(old, on: false)
            try FileManager.default.removeItem(at: old.url)
            try save(list.filter { $0.id != old.id })
        }
        return item
    }

    /// The game drops one of two mods that share a namespace, and doesn't start at all with two of
    /// the same ID, so such a mod is refused here, also next to one copied in by hand.
    private static func refuseClash(_ item: Installed, old: Installed?, namespaces: [String]) throws {
        let own = [item.url, old?.url].compactMap { $0?.resolvingSymlinksInPath().path }
        let other = try FoundMod.all(in: GameFiles.home).first { found in
            !own.contains(URL(fileURLWithPath: found.path).resolvingSymlinksInPath().path)
                && found.namespaces.contains(where: namespaces.contains)
        }
        guard let other else { return }
        let title = try load().first { $0.kind == .mod && $0.name == other.id }?.title
            ?? URL(fileURLWithPath: other.path).lastPathComponent
        throw AddOnError("\(item.title) can't be used together with \(title). Remove that one first.")
    }

    static func remove(_ item: Installed) throws {
        try set(item, on: false)
        try FileManager.default.removeItem(at: item.url)
        try save(try load().filter { $0.id != item.id })
    }

    static func isOn(_ item: Installed) -> Bool {
        switch item.kind {
        case .mod: return (try? GameFiles.modList())?["mod.\(item.name)"] == "true"
        case .resourcepack: return (try? resourcePacks().1.contains("file/\(item.name)")) ?? false
        case .shader: return (try? GameFiles.graphics())?["pickedShaderPack"] == item.name
        case .datapack: return true
        }
    }

    static func set(_ item: Installed, on: Bool) throws {
        switch item.kind {
        case .mod:
            var file = try GameFiles.modList()
            file["mod.\(item.name)"] = on ? "true" : nil
            try file.save()
        case .resourcepack:
            guard GameFiles.played else {
                if on { throw AddOnError("Play once first, then turn this pack on.") }
                return
            }
            var (file, packs) = try resourcePacks()
            packs.removeAll { $0 == "file/\(item.name)" }
            if on { packs.append("file/\(item.name)") }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            file["resourcePacks"] = String(decoding: try encoder.encode(packs), as: UTF8.self)
            try file.save()
        case .shader:
            var file = try GameFiles.graphics()
            if on {
                file["pickedShaderPack"] = item.name
            } else if file["pickedShaderPack"] == item.name {
                file["pickedShaderPack"] = ""
            } else { return }
            try file.save()
        case .datapack:
            // The world itself keeps which of its packs are on.
            break
        }
    }

    private static func resourcePacks() throws -> (LineFile, [String]) {
        let file = try GameFiles.options()
        let packs = try file["resourcePacks"].map { try JSONDecoder().decode([String].self, from: Data($0.utf8)) }
        return (file, packs ?? [])
    }

    static func safeName(_ name: String) throws -> String {
        guard name.lowercased().hasSuffix(".zip"), !name.hasPrefix("."), name.utf8.count <= 200,
              !name.contains(where: { $0 == "/" || $0 == "\\" || $0 == ":" || $0.isNewline })
        else { throw AddOnError("The file's name can't be used: \(name)") }
        return name
    }
}

@MainActor
final class AddOnsModel: ObservableObject {
    @Published var kind = AddOnKind.resourcepack
    @Published var text = ""
    @Published var showInstalled = false
    @Published private(set) var results: [Project] = []
    @Published private(set) var more = false
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    @Published private(set) var installed: [Installed] = []
    @Published private(set) var on: Set<String> = []
    @Published private(set) var installing: Project?
    @Published var message: String?
    private var work: Task<Installed, Error>?
    /// Which search a reply belongs to, so a late one can't land in the next list.
    private var round = 0

    func refresh() {
        do {
            installed = try AddOnStore.load()
            on = Set(installed.filter(AddOnStore.isOn).map(\.id))
        } catch { message = "Your add-on list can't be read: \(error.localizedDescription)" }
    }

    /// Runs again, and drops the last search, whenever the kind or the text changes.
    func search() async {
        round += 1
        results = []; more = false; problem = nil; loading = true
        // Waits for a pause in the typing.
        if !text.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
        guard !Task.isCancelled else { return }
        await load()
    }

    func load() async {
        let round = round
        loading = true; problem = nil
        do {
            let found = try await Modrinth.search(text, kind: kind, from: results.count)
            guard !Task.isCancelled, round == self.round else { return }
            let known = Set(results.map(\.id))
            results += found.hits.filter { !known.contains($0.id) }
            more = !found.hits.isEmpty && results.count < found.total
        } catch {
            guard !Task.isCancelled, round == self.round else { return }
            problem = error.localizedDescription
        }
        loading = false
    }

    func has(_ project: Project) -> Bool {
        installed.contains { $0.project == project.id && $0.kind == kind && kind != .datapack }
    }

    func install(_ project: Project, world: String? = nil) {
        guard installing == nil else { return }
        let kind = kind
        installing = project
        let work = Task.detached { try await AddOnStore.install(project, kind: kind, world: world) }
        self.work = work
        Task {
            do {
                let item = try await work.value
                message = item.note.map { "\(item.title) is installed.\n\n\($0)" }
            } catch {
                if !work.isCancelled { message = error.localizedDescription }
            }
            installing = nil
            refresh()
        }
    }

    /// Stops the download. Once files are being moved into place, the install finishes instead.
    func cancel() { work?.cancel() }

    func set(_ item: Installed, on: Bool) {
        do { try AddOnStore.set(item, on: on) } catch { message = error.localizedDescription }
        refresh()
    }

    func remove(_ item: Installed) {
        do { try AddOnStore.remove(item) } catch { message = error.localizedDescription }
        refresh()
    }
}
