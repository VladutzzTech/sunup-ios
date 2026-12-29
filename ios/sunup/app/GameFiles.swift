import Compression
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

    /// The world played last, for the start screen.
    static var lastPlayed: (name: String, when: String)? {
        let all = worlds.compactMap { folder -> (name: String, date: Date)? in
            let file = saves.appendingPathComponent("\(folder)/level.dat")
            guard let level = (try? Data(contentsOf: file)).flatMap(unzip),
                  let time = field("LastPlayed", type: 4, in: level, { _ in 8 }) else { return nil }
            let milliseconds = time.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let name = field("LevelName", type: 8, in: level) { Int($0[0]) << 8 | Int($0[1]) }
                .flatMap { String(bytes: $0, encoding: .utf8) }
            return (name ?? folder, Date(timeIntervalSince1970: Double(milliseconds) / 1000))
        }
        guard let last = all.max(by: { $0.date < $1.date }) else { return nil }
        let words = RelativeDateTimeFormatter()
        words.dateTimeStyle = .named
        let days = Calendar.current.dateComponents(
            [.day], from: Calendar.current.startOfDay(for: last.date), to: Calendar.current.startOfDay(for: .now))
        return (last.name, words.localizedString(from: DateComponents(day: -max(days.day ?? 0, 0))))
    }

    /// The value after a tag's name in NBT. `length` reads a string's two length bytes, or gives a fixed size.
    private static func field(_ name: String, type: UInt8, in level: Data, _ length: ([UInt8]) -> Int) -> [UInt8]? {
        guard let tag = level.range(of: Data([type, 0, UInt8(name.utf8.count)]) + Data(name.utf8)) else { return nil }
        let rest = [UInt8](level[tag.upperBound...])
        guard rest.count >= 2 else { return nil }
        let start = type == 8 ? 2 : 0, count = length(rest)
        return rest.count >= start + count ? Array(rest[start..<start + count]) : nil
    }

    /// level.dat is gzip with a plain 10-byte header. Anything else, or over 4 MB, gives nil.
    private static func unzip(_ file: Data) -> Data? {
        guard file.count > 18, file.prefix(4) == Data([0x1F, 0x8B, 8, 0]) else { return nil }
        let body = [UInt8](file.dropFirst(10))
        var out = [UInt8](repeating: 0, count: 4 << 20)
        let count = compression_decode_buffer(&out, out.count, body, body.count, nil, COMPRESSION_ZLIB)
        return count > 0 && count < out.count ? Data(out.prefix(count)) : nil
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
