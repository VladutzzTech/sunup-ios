import SwiftUI

enum About {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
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
    @ObservedObject var updates: UpdateModel
    @Environment(\.openURL) private var openURL
    @State private var showLogs = false

    var body: some View {
        Form {
            if let problem = model.problem {
                Text(problem).font(.callout).foregroundStyle(Ink.alert).listRowBackground(Color.clear)
            }
            Group { video; controls; storage; about }.listRowBackground(Ink.row)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Ink.ember)
        .onAppear { model.load() }
        .task { await model.measure() }
        .sheet(isPresented: $showLogs) { LogsView() }
    }

    private var video: some View {
        section("Video", note: videoNote) {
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

    private var videoNote: String? {
        guard model.played else { return "Play once first. The game picks these for your device." }
        let most = UIScreen.main.maximumFramesPerSecond
        return most < 120 ? "This screen shows at most \(most) fps." : nil
    }

    private var controls: some View {
        section("Controls") {
            slider("Look sensitivity", value: $model.sensitivity, in: 0.3...2, step: 0.1,
                   shown: model.sensitivity.formatted(.percent.precision(.fractionLength(0))), save: model.saveTouch)
            slider("Button size", value: $model.buttonSize, in: 0.5...1.5, step: 0.1,
                   shown: model.buttonSize.formatted(.percent.precision(.fractionLength(0))), save: model.saveTouch)
            Toggle("Left-handed layout", isOn: $model.leftHanded)
            Toggle("Auto-jump", isOn: $model.autoJump)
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
            line("Launcher version") { Text("\(About.version) (\(About.build))").foregroundStyle(.secondary) }
            update
            line("Minecraft: Java Edition") { Text(Modrinth.game).foregroundStyle(.secondary) }
            link("Release notes", "arrow.up.right") { openURL(About.releases) }
            link("Logs", "chevron.right") { showLogs = true }
            link("Report a problem", "arrow.up.right") { openURL(About.issues) }
        }
    }

    @ViewBuilder private var update: some View {
        switch updates.state {
        case .ready(let release):
            link("Update to \(release.version) (\(release.buildVersion))", "arrow.down.app") {
                Task { await updates.install() }
            }
        case .checking: line("Checking for updates…") { ProgressView() }
        case .unknown: link("Check for updates", "arrow.clockwise", action: check)
        case .current: link("Up to date. Check again", "arrow.clockwise", action: check)
        case .failed: link("Couldn't check for updates. Try again", "arrow.clockwise", action: check)
        }
    }

    private func check() { Task { await updates.check() } }

    private func section(_ title: String, note: String? = nil, @ViewBuilder rows: () -> some View) -> some View {
        Section { rows() } header: { Text(title) } footer: { if let note { Text(note) } }
    }

    private func line(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(spacing: 16) { Text(title); Spacer(minLength: 0); value() }
    }

    private func amount(_ bytes: Int64) -> some View {
        Text(bytes.formatted(.byteCount(style: .file))).foregroundStyle(.secondary).monospacedDigit()
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
                        shown: String, save: @escaping () -> Void) -> some View {
        line(title) {
            Slider(value: value, in: range, step: step) { Text(title) } onEditingChanged: { if !$0 { save() } }
                .frame(maxWidth: 260).accessibilityValue(shown)
            Text(shown).foregroundStyle(.secondary).monospacedDigit().frame(width: 56, alignment: .trailing)
        }
    }

    private func link(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            line(title) { Image(systemName: icon).foregroundStyle(.secondary) }.contentShape(Rectangle())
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
                    Text("Logs can hold private details like your player name. Check them before you share.")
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
        else { return "No log yet." }
        defer { try? file.close() }
        try? file.seek(toOffset: size > 65536 ? size - 65536 : 0)
        return String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self)
    }
}
