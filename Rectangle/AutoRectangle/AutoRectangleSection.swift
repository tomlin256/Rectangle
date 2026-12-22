/// AutoRectangleSection.swift

import SwiftUI
import UniformTypeIdentifiers

/// Auto-Zones' setting and what it has learned, for the Snap Areas pane.
@Observable
final class AutoRectangleSettingsModel {
    struct Row: Identifiable, Equatable {
        /// The bundle identifier.
        let id: String
        let application: String
        let detail: String
    }

    /// Written to `autoRectangle` when it changes, and taken up at once.
    var setting: AutoRectangleSetting {
        didSet {
            guard oldValue != setting, !reloading else { return }
            write(setting)
            auto.reload()
            refresh()
        }
    }

    /// One row for each application in the observation log, by name.
    private(set) var rows: [Row] = []
    /// Why nothing is being learned, when something stands in the way.
    private(set) var problem: String?
    private(set) var isLearning = false
    /// Whether there is a learner whose observations and model can be shown.
    private(set) var canShowData = false
    /// What went wrong with the last export or import; nil when it went well.
    private(set) var transferProblem: String?

    @ObservationIgnored private let auto: AutoRectangle
    @ObservationIgnored private let read: () -> AutoRectangleSetting
    @ObservationIgnored private let write: (AutoRectangleSetting) -> Void
    @ObservationIgnored private let positions: () -> PositionMap?
    @ObservationIgnored private let applicationName: (String) -> String
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private var reloading = false
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(auto: AutoRectangle = .shared,
         read: @escaping () -> AutoRectangleSetting = { Defaults.autoRectangle.value },
         write: @escaping (AutoRectangleSetting) -> Void = { Defaults.autoRectangle.value = $0 },
         positions: @escaping () -> PositionMap? = { PositionMap.current() },
         applicationName: @escaping (String) -> String = AutoRectangle.applicationName,
         center: NotificationCenter = .default) {
        self.auto = auto
        self.read = read
        self.write = write
        self.positions = positions
        self.applicationName = applicationName
        self.center = center
        setting = read()
        observer = Notification.Name.configImported.onPost(center: center) { [weak self] _ in self?.syncDefaults() }
        refresh()
    }

    deinit {
        if let observer { center.removeObserver(observer) }
    }

    /// Re-reads the setting, as after an import.
    func syncDefaults() {
        reloading = true
        setting = read()
        reloading = false
        refresh()
    }

    /// Reads again what has been learned, as when the pane appears.
    func refresh() {
        problem = auto.problem
        isLearning = auto.isLearning
        canShowData = auto.learner != nil
        let map = positions()
        rows = auto.learned(in: map).map { learned in
            Row(id: learned.bundleId, application: applicationName(learned.bundleId), detail: Self.detail(of: learned, in: map))
        }.sorted { ($0.application.lowercased(), $0.id) < ($1.application.lowercased(), $1.id) }
    }

    /// The likeliest position, how likely, and how many windows that rests on.
    static func detail(of learned: AutoRectangle.Learned, in map: PositionMap?) -> String {
        guard let map, let position = learned.position else {
            return String(localized: "Nothing learned with these displays and this snap mode")
        }
        let percent = Int((learned.probability * 100).rounded())
        let windows = Int(learned.evidence.rounded())
        return String(localized: "\(map.name(of: position)) · \(percent)% · \(windows) windows")
    }

    func forget(_ row: Row) {
        auto.forget(bundleId: row.id)
        refresh()
    }

    func forgetAll() {
        auto.forget(bundleId: nil)
        refresh()
    }

    func exportLearned(to url: URL) {
        transfer { try auto.exportLearned().write(to: url, options: .atomic) }
    }

    func importLearned(from url: URL) {
        transfer { try auto.importLearned(try Data(contentsOf: url)) }
        refresh()
    }

    private func transfer(_ body: () throws -> Void) {
        do {
            try body()
            transferProblem = nil
        } catch {
            transferProblem = (error as? CustomStringConvertible)?.description ?? error.localizedDescription
        }
    }

    /// Asks where to save what was learned, and exports it there.
    func chooseExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Auto-Zones.json"
        if panel.runModal() == .OK, let url = panel.url { exportLearned(to: url) }
    }

    /// Asks for a file that `chooseExport` saved, and imports it.
    func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { importLearned(from: url) }
    }
}

/// The Auto-Zones section of the Snap Areas pane.
struct AutoRectangleSection: View {
    /// Whether the active mode snaps from the areas along the screen's edges. Only in such a mode does a drag
    /// get the learned position offered, which the footer then mentions.
    let usesSnapAreas: Bool
    @State private var model = AutoRectangleSettingsModel()

    var body: some View {
        Section {
            Picker("Auto-Zones", selection: $model.setting) {
                Text("Off").tag(AutoRectangleSetting.off)
                Text("Learn only").tag(AutoRectangleSetting.learnOnly)
                Text("Ask").tag(AutoRectangleSetting.ask)
                Text("Always").tag(AutoRectangleSetting.always)
            }
            if let problem = model.problem {
                Text(problem).foregroundStyle(.red)
            }
            ForEach(model.rows) { row in
                HStack {
                    VStack(alignment: .leading) {
                        Text(row.application)
                        Text(row.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Forget") { model.forget(row) }
                }
            }
            HStack {
                Button("Forget All") { model.forgetAll() }
                    .disabled(model.rows.isEmpty)
                Spacer()
                Button("Show Data…") { LearningDataWindow.shared.show() }
                    .disabled(!model.canShowData)
                Button("Export…") { model.chooseExport() }
                    .disabled(!model.isLearning)
                Button("Import…") { model.chooseImport() }
                    .disabled(!model.isLearning)
            }
            if let transferProblem = model.transferProblem {
                Text(transferProblem).foregroundStyle(.red)
            }
        } footer: {
            Text(Self.footer(usesSnapAreas: usesSnapAreas))
        }
        .onAppear { model.refresh() }
    }

    static func footer(usesSnapAreas: Bool) -> String {
        usesSnapAreas
            ? String(localized: "Learns where each application's windows come to rest. Ask offers that position for a new window, Always puts the window there, and both offer it while a window is dragged toward it. What is learned stays on this Mac.")
            : String(localized: "Learns where each application's windows come to rest. Ask offers that position for a new window, and Always puts the window there. What is learned stays on this Mac.")
    }
}
