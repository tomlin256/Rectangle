/// LearningDataWindow.swift

import SwiftUI

/// What Auto-Rectangle has learned from, as it is stored: every observation in the log, and the state of
/// the learning model. It shows the learner as it was at the last `refresh()` and changes nothing.
@Observable
final class LearningDataModel {
    struct Row: Identifiable, Equatable {
        /// The observation's place in the log, counted from the oldest.
        let id: Int
        let time: String
        let application: String
        let bundleId: String
        let kind: String
        /// The position with the most weight: where the window rested, or for a decline or a move away
        /// the position that was turned down.
        let restedAt: String
        let weights: String
        let arrangement: String
    }

    struct Application: Identifiable, Equatable {
        /// The bundle identifier.
        let id: String
        let name: String
    }

    /// The bundle identifier of the only application whose rows show; nil for every application.
    var filter: String? {
        didSet {
            if filter != oldValue { applyFilter() }
        }
    }

    /// The observations of `filter`, newest first.
    private(set) var rows: [Row] = []
    /// Every application in the log, by name.
    private(set) var applications: [Application] = []
    /// How many observations the log holds.
    private(set) var total = 0
    /// The id of the learning model in use; empty while there is no learner.
    private(set) var modelId = ""
    /// The model's state as indented JSON with sorted keys, or as it is stored when it is not JSON.
    private(set) var stateText = ""
    /// Why there is nothing to show, when there is nothing.
    private(set) var problem: String?

    @ObservationIgnored private var allRows: [Row] = []
    @ObservationIgnored private let data: () throws -> AutoRectangle.LearningData?
    @ObservationIgnored private let positions: () -> PositionMap?
    @ObservationIgnored private let applicationName: (String) -> String
    @ObservationIgnored private let files: () -> [URL]
    @ObservationIgnored private let reveal: ([URL]) -> Void
    @ObservationIgnored private let formatter: DateFormatter

    init(data: @escaping () throws -> AutoRectangle.LearningData? = { try AutoRectangle.shared.learningData() },
         positions: @escaping () -> PositionMap? = { PositionMap.current() },
         applicationName: @escaping (String) -> String = AutoRectangle.applicationName,
         files: @escaping () -> [URL] = { AutoRectangle.shared.writtenFiles() },
         reveal: @escaping ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
         timeZone: TimeZone = .current) {
        self.data = data
        self.positions = positions
        self.applicationName = applicationName
        self.files = files
        self.reveal = reveal
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        refresh()
    }

    /// How many rows show, of how many there are.
    var countText: String {
        String(localized: "\(rows.count) of \(total) observations")
    }

    /// Reads the learner again. A filter on an application that is no longer in the log is taken off.
    func refresh() {
        let read: AutoRectangle.LearningData?
        do {
            read = try data()
            problem = read == nil ? String(localized: "Auto-Rectangle has no data in memory. Set it to learn first.") : nil
        } catch {
            read = nil
            problem = (error as? CustomStringConvertible)?.description ?? error.localizedDescription
        }
        let map = positions()
        var names: [String: String] = [:]
        allRows = (read?.observations ?? []).enumerated().reversed().map { index, observation in
            let bundleId = observation.context.bundleId
            let name = names[bundleId] ?? applicationName(bundleId)
            names[bundleId] = name
            return Row(id: index, time: formatter.string(from: observation.context.time), application: name, bundleId: bundleId,
                       kind: Self.name(of: observation.kind), restedAt: Self.restedAt(observation, in: map),
                       weights: Self.weights(of: observation), arrangement: observation.context.arrangement)
        }
        applications = names.map { Application(id: $0.key, name: $0.value) }
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
        total = allRows.count
        modelId = read?.modelId ?? ""
        stateText = read.map { Self.indented($0.state) } ?? ""
        if let filter, names[filter] == nil {
            self.filter = nil
        }
        applyFilter()
    }

    private func applyFilter() {
        rows = filter.map { bundleId in allRows.filter { $0.bundleId == bundleId } } ?? allRows
    }

    /// Writes the files as the learner is now and shows them in the Finder.
    func showFiles() {
        let urls = files()
        if !urls.isEmpty { reveal(urls) }
    }

    static func name(of kind: PlacementObservation.Kind) -> String {
        switch kind {
        case .placedByHand: return String(localized: "Placed by hand")
        case .accepted: return String(localized: "Accepted")
        case .declined: return String(localized: "Declined")
        case .movedAway: return String(localized: "Moved away")
        }
    }

    /// The position of the observation with the most weight: as `map` names it when the observation was
    /// made in the map's arrangement and the map has the position, else its id; "Nowhere" when no position
    /// has half the observation.
    static func restedAt(_ observation: PlacementObservation, in map: PositionMap?) -> String {
        guard let id = observation.restingPosition() else { return String(localized: "Nowhere") }
        guard let map, map.arrangement == observation.context.arrangement, let entry = map.entry(withId: id) else { return id }
        return map.name(of: entry)
    }

    /// Each position's id and weight, the largest weight first and equal weights by id.
    static func weights(of observation: PlacementObservation) -> String {
        observation.weights.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
            .map { "\($0.key) \(String(format: "%.2f", $0.value))" }
            .joined(separator: ", ")
    }

    /// `state` as indented JSON with sorted keys; as text, unchanged, when it is not JSON.
    static func indented(_ state: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: state),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
            return String(decoding: state, as: UTF8.self)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

/// The observation log as a table and the model's state as text, with nothing to edit.
struct LearningDataView: View {
    @Bindable var model: LearningDataModel

    var body: some View {
        VStack(alignment: .leading) {
            if let problem = model.problem {
                Text(problem).foregroundStyle(.red)
            }
            TabView {
                observations.tabItem { Text("Observations") }
                state.tabItem { Text("Model") }
            }
            HStack {
                Button("Refresh") { model.refresh() }
                Spacer()
                Button("Show Files in Finder") { model.showFiles() }
                    .disabled(model.modelId.isEmpty)
            }
        }
        .padding()
        .frame(minWidth: 720, minHeight: 360)
    }

    private var observations: some View {
        VStack(alignment: .leading) {
            HStack {
                Picker("Application", selection: $model.filter) {
                    Text("All Applications").tag(String?.none)
                    ForEach(model.applications) { application in
                        Text(application.name).tag(String?.some(application.id))
                    }
                }
                .frame(maxWidth: 320)
                Spacer()
                Text(model.countText).foregroundStyle(.secondary)
            }
            Table(model.rows) {
                TableColumn("Time", value: \.time).width(min: 130, ideal: 140)
                TableColumn("Application") { row in
                    Text(row.application).help(row.bundleId)
                }
                TableColumn("Kind", value: \.kind).width(min: 80, ideal: 100)
                TableColumn("Rested At", value: \.restedAt)
                TableColumn("Weights", value: \.weights)
                TableColumn("Arrangement", value: \.arrangement).width(min: 90, ideal: 100)
            }
        }
        .padding(.top, 8)
    }

    private var state: some View {
        VStack(alignment: .leading) {
            Text(model.modelId.isEmpty ? String(localized: "No learning model") : String(localized: "Learning model: \(model.modelId)"))
            ScrollView {
                Text(model.stateText)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 8)
    }
}

/// The one window that shows Auto-Rectangle's data. It belongs to no other window, so it stays open
/// when the settings window closes.
final class LearningDataWindow {
    static let shared = LearningDataWindow()

    private(set) var window: NSWindow?
    private(set) var model: LearningDataModel?
    private let makeModel: () -> LearningDataModel

    init(makeModel: @escaping () -> LearningDataModel = { LearningDataModel() }) {
        self.makeModel = makeModel
    }

    /// Brings the window forward with the learner as it is now, making the window the first time.
    func show() {
        if let model {
            model.refresh()
        } else {
            let model = makeModel()
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 520),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = String(localized: "Auto-Rectangle Data")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: LearningDataView(model: model))
            window.center()
            self.model = model
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
