import Foundation

/// The game's own settings files, edited in place: lines this app doesn't know stay as they are.
/// Only used before the game starts, since the game writes the same files while it runs.
struct LineFile {
    let url: URL
    private(set) var lines: [String]

    /// A missing file is empty; one that can't be read throws, so it is never overwritten.
    init(_ url: URL) throws {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { lines = []; return }
        lines = try String(contentsOf: url, encoding: .utf8)
            .split(whereSeparator: \.isNewline).map(String.init)
    }

    subscript(key: String) -> String? {
        get {
            lines.last { $0.hasPrefix(key + ":") }.map { String($0.dropFirst(key.count + 1)) }
        }
        set {
            let old = lines.firstIndex { $0.hasPrefix(key + ":") }
            lines.removeAll { $0.hasPrefix(key + ":") }
            if let newValue { lines.insert("\(key):\(newValue)", at: min(old ?? lines.count, lines.count)) }
        }
    }

    func save() throws {
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
    }
}

enum GameFiles {
    static let home = Game.documents
    static var saves: URL { home.appendingPathComponent("saves", isDirectory: true) }

    /// The game picks settings that suit the device when it first starts, and only if there is no
    /// options.txt yet. So Sunup never creates that file, and leaves the resolution alone until then.
    static var played: Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent("options.txt").path)
    }

    static func options() throws -> LineFile {
        try LineFile(home.appendingPathComponent("options.txt"))
    }

    static func graphics() throws -> LineFile {
        try LineFile(home.appendingPathComponent("horizon-graphics.txt"))
    }

    static func modList() throws -> LineFile {
        try LineFile(home.appendingPathComponent("horizon-mods.txt"))
    }

    static var worlds: [String] {
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: saves.path)) ?? []
        return folders.filter {
            FileManager.default.fileExists(atPath: saves.appendingPathComponent("\($0)/level.dat").path)
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The space a file or folder takes. Slow for the game files: call it off the main thread.
    static func size(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func one(_ url: URL) -> Int64 {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true
            else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        else { return one(url) }
        return files.reduce(one(url)) { $0 + (($1 as? URL).map(one) ?? 0) }
    }

    static var free: Int64 {
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}
