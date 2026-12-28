import Foundation

@_silgen_name("sunup_convert_mod")
private func sunup_convert_mod(_ jar: UnsafePointer<CChar>, _ out: UnsafePointer<CChar>)
    -> UnsafeMutablePointer<CChar>?
@_silgen_name("sunup_mods")
private func sunup_mods(_ home: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
@_silgen_name("sunup_free")
private func sunup_free(_ text: UnsafeMutablePointer<CChar>?)

/// A mod the game would find, whether Sunup added it or not.
struct FoundMod: Decodable {
    let path: String
    let id: String
    let namespaces: [String]

    static func all(in home: URL) throws -> [FoundMod] {
        guard let text = sunup_mods(home.path) else { throw AddOnError("Your mods folder can't be read.") }
        defer { sunup_free(text) }
        return try JSONDecoder().decode([FoundMod].self, from: Data(String(cString: text).utf8))
    }
}

/// What Horizon's converter found in a Java mod.
struct ModCheck: Decodable {
    let modId: String
    let verdict: String
    let summary: String
    let skipped: [String]
    let depends: [String]
    let namespaces: [String]

    enum CodingKeys: String, CodingKey {
        case modId = "mod_id", verdict, summary, skipped, depends, namespaces
    }

    /// Converts what it can of `jar` into `out`/carry. Takes seconds: call it off the main thread.
    static func run(jar: URL, out: URL) throws -> ModCheck {
        guard let text = sunup_convert_mod(jar.path, out.path) else {
            throw AddOnError("The mod converter gave no answer.")
        }
        defer { sunup_free(text) }
        let data = Data(String(cString: text).utf8)
        if let failed = try? JSONDecoder().decode([String: String].self, from: data),
           let error = failed["error"] {
            throw AddOnError("This mod can't be converted: \(error)")
        }
        return try JSONDecoder().decode(ModCheck.self, from: data)
    }
}
