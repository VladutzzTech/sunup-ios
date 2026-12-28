import SwiftUI

enum About {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    static let releases = URL(string: "https://github.com/VladutzzTech/sunup-ios/releases")!
    static let issues = URL(string: "https://github.com/VladutzzTech/sunup-ios/issues")!
}

/// The game's settings Sunup shows, read from and written to the game's own files.
@MainActor
final class SettingsModel: ObservableObject {
    /// 260 is the game's own value for no limit.
    static let rates = [30, 60, 120, 260]
    @Published var fps = 120 { didSet { if fps != oldValue { option("maxFps", "\(fps)") } } }
    @Published var resolution = 100.0
    @Published var sensitivity = 1.0
    @Published var buttonSize = 1.0
    @Published var leftHanded = false { didSet { if leftHanded != oldValue { touch("left_handed", leftHanded) } } }
    @Published var autoJump = false { didSet { if autoJump != oldValue { option("autoJump", "\(autoJump)") } } }
    @Published var problem: String?
    @Published private(set) var storage: [(String, Int64)] = []
    @Published private(set) var free: Int64 = 0
    /// Before the first start, the game still has to pick settings for this device.
    @Published private(set) var played = GameFiles.played
    private var loading = false
    private static var touchFile: URL { GameFiles.home.appendingPathComponent("touch-controls.json") }

    func load() {
        loading = true
        problem = nil
        played = GameFiles.played
        defer { loading = false }
        do {
            let options = try GameFiles.options()
            fps = options["maxFps"].flatMap(Int.init) ?? 120
            autoJump = options["autoJump"] == "true"
            resolution = try GameFiles.graphics()["resolutionScale"].flatMap(Double.init) ?? 100
            let touch = try Self.touchSettings()
            sensitivity = (touch["sensitivity"] as? NSNumber)?.doubleValue ?? 1
            buttonSize = (touch["button_scale"] as? NSNumber)?.doubleValue ?? 1
            leftHanded = (touch["left_handed"] as? NSNumber)?.boolValue ?? false
        } catch { problem = "The game's settings can't be read: \(error.localizedDescription)" }
    }

    func saveResolution() {
        write {
            var file = try GameFiles.graphics()
            file["resolutionScale"] = "\(Int(self.resolution.rounded()))"
            try file.save()
        }
    }

    func saveTouch() {
        touch("sensitivity", sensitivity)
        touch("button_scale", buttonSize)
    }

    func measure() async {
        let home = GameFiles.home
        let sizes = await Task.detached { () -> [(String, Int64)] in
            let groups = [
                ("Game files", ["resources"]), ("Worlds", ["saves"]),
                ("Add-ons", ["horizon-mods", "resourcepacks", "shaderpacks"]),
            ]
            var list = groups.map { name, folders in
                (name, folders.reduce(Int64(0)) { $0 + GameFiles.size(home.appendingPathComponent($1)) })
            }
            let rest = GameFiles.size(home) - list.reduce(0) { $0 + $1.1 }
            list.append(("Caches, logs and other", max(rest, 0)))
            return list
        }.value
        guard !Task.isCancelled else { return }
        storage = sizes
        free = GameFiles.free
    }

    private func option(_ key: String, _ value: String) {
        write {
            var file = try GameFiles.options()
            file[key] = value
            try file.save()
        }
    }

    private func touch(_ key: String, _ value: Any) {
        write {
            var settings = try Self.touchSettings()
            settings[key] = value
            try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
                .write(to: Self.touchFile, options: .atomic)
        }
    }

    private func write(_ change: () throws -> Void) {
        guard !loading else { return }
        do { try change(); problem = nil } catch { problem = "The setting wasn't saved: \(error.localizedDescription)" }
    }

    private static func touchSettings() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: touchFile.path) else { return [:] }
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: touchFile))
        guard let settings = json as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        return settings
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @Environment(\.openURL) private var openURL
    @State private var showLogs = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageTitle("Settings")
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let problem = model.problem {
                        Text(problem).font(.callout).foregroundStyle(Ink.alert)
                    }
                    video
                    controls
                    storage
                    about
                }
                .padding(.bottom, 16)
            }
        }
        .tint(Ink.ember)
        .onAppear { model.load() }
        .task { await model.measure() }
        .sheet(isPresented: $showLogs) { LogsView() }
    }

    private var video: some View {
        section("Video", note: model.played ? "A lower resolution runs faster and uses less battery. Your screen shows at most \(UIScreen.main.maximumFramesPerSecond) fps."
                : "Play once first. The game then picks settings for this device, and you can change them here.") {
            Group {
            line("Frame rate") {
                Picker("Frame rate", selection: $model.fps) {
                    ForEach(SettingsModel.rates, id: \.self) { Text($0 == 260 ? "No limit" : "\($0)").tag($0) }
                }
                .pickerStyle(.segmented).frame(maxWidth: 300)
            }
            slider("Resolution", value: $model.resolution, in: 50...100, step: 5,
                   shown: "\(Int(model.resolution))%", save: model.saveResolution)
            }
            .disabled(!model.played).opacity(model.played ? 1 : 0.5)
        }
    }

    private var controls: some View {
        section("Controls") {
            slider("Look sensitivity", value: $model.sensitivity, in: 0.3...2, step: 0.1,
                   shown: model.sensitivity.formatted(.percent.precision(.fractionLength(0))), save: model.saveTouch)
            slider("Button size", value: $model.buttonSize, in: 0.5...1.5, step: 0.1,
                   shown: model.buttonSize.formatted(.percent.precision(.fractionLength(0))), save: model.saveTouch)
            Toggle("Left-handed layout", isOn: $model.leftHanded).frame(minHeight: 44)
            Toggle("Auto-jump", isOn: $model.autoJump).frame(minHeight: 44)
                .disabled(!model.played).opacity(model.played ? 1 : 0.5)
        }
    }

    private var storage: some View {
        section("Storage") {
            if model.storage.isEmpty {
                line("Measuring…") { ProgressView() }
            } else {
                ForEach(model.storage, id: \.0) { name, size in line(name) { amount(size) } }
                line("Total") { amount(model.storage.reduce(0) { $0 + $1.1 }) }.fontWeight(.semibold)
                line("Free on this device") { amount(model.free) }
            }
        }
    }

    private var about: some View {
        section("About", note: "Not an official Minecraft product. Not approved by or associated with Mojang or Microsoft.") {
            line("Launcher version") { Text(About.version).foregroundStyle(Ink.soft) }
            line("Minecraft: Java Edition") { Text(Modrinth.game).foregroundStyle(Ink.soft) }
            link("Release notes", "arrow.up.right") { openURL(About.releases) }
            link("Logs", "chevron.right") { showLogs = true }
            link("Report a problem", "arrow.up.right") { openURL(About.issues) }
        }
    }

    private func section(_ title: String, note: String? = nil, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 4, content: rows)
                .foregroundStyle(Ink.text)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Ink.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let note { Text(note).font(.footnote).foregroundStyle(Ink.soft) }
        }
    }

    private func line(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(spacing: 16) { Text(title); Spacer(minLength: 0); value() }.frame(minHeight: 44)
    }

    private func amount(_ bytes: Int64) -> some View {
        Text(bytes.formatted(.byteCount(style: .file))).foregroundStyle(Ink.soft).monospacedDigit()
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
                        shown: String, save: @escaping () -> Void) -> some View {
        line(title) {
            Slider(value: value, in: range, step: step) { Text(title) } onEditingChanged: { if !$0 { save() } }
                .frame(maxWidth: 240).accessibilityValue(shown)
            Text(shown).foregroundStyle(Ink.soft).monospacedDigit().frame(width: 56, alignment: .trailing)
        }
    }

    private func link(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            line(title) { Image(systemName: icon).foregroundStyle(Ink.soft) }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct LogsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var picked = "logs/latest.log"
    @State private var text = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Logs can hold private details, such as your player name. Read them before you share them.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(text).font(.caption.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .defaultScrollAnchor(.top)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .principal) {
                    Picker("Log", selection: $picked) {
                        Text("Game").tag("logs/latest.log")
                        Text("Startup").tag("stderr.log")
                    }
                    .pickerStyle(.segmented).frame(width: 220)
                }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: text).disabled(text.isEmpty) }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .task(id: picked) { text = Self.end(of: GameFiles.home.appendingPathComponent(picked)) }
    }

    /// The last 64 KB: enough to see what went wrong, and quick to show.
    private static func end(of url: URL) -> String {
        guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd(), size > 0
        else { return "Nothing here yet. Logs appear after you play." }
        defer { try? file.close() }
        try? file.seek(toOffset: size > 65536 ? size - 65536 : 0)
        return String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self)
    }
}
