/// SettingsEditorModel.swift

#if OWN_BUILD
import Foundation
import Observation

/// The settings editor's rows, and the edits and resets it makes, for a list of catalog entries.
///
/// A change goes through `Default.load(from:)`, as Import does, so the `Defaults` object and the stored value move
/// together; it then posts `.configImported`, which makes the rest of the app read `Defaults` again.
/// The `Default` classes always write `UserDefaults.standard`; `userDefaults` is where the model reads whether a key
/// is set and removes it on reset, and is `.standard` outside tests.
@Observable
final class SettingsEditorModel {
    struct Row: Identifiable, Equatable {
        let key: String
        let kindName: String
        let value: String
        let defaultValue: String
        let isSet: Bool
        let needsRestart: Bool
        /// For an enum setting, its raw values and case names, such as `0 = horizontal, 1 = vertical`.
        let enumCases: String

        var id: String { key }
    }

    private(set) var rows: [Row] = []
    var search = ""
    /// The last refused edit's message, by key; cleared by a later accepted edit or a reset.
    private(set) var errors: [String: String] = [:]
    /// A setting read only at launch has been changed or reset through this model.
    private(set) var restartNeeded = false

    var visibleRows: [Row] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? rows : rows.filter { $0.key.localizedCaseInsensitiveContains(query) }
    }

    @ObservationIgnored private let entries: [SettingEntry]
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let notificationCenter: NotificationCenter
    @ObservationIgnored private var importObserver: NSObjectProtocol?

    init(entries: [SettingEntry] = SettingsCatalog.entries,
         userDefaults: UserDefaults = .standard,
         notificationCenter: NotificationCenter = .default) {
        self.entries = entries
        self.userDefaults = userDefaults
        self.notificationCenter = notificationCenter
        reload()
        importObserver = Notification.Name.configImported.onPost(center: notificationCenter) { [weak self] _ in
            self?.reload()
        }
    }

    deinit {
        if let importObserver { notificationCenter.removeObserver(importObserver) }
    }

    func reload() {
        rows = entries.map { entry in
            Row(key: entry.key,
                kindName: entry.kind.name,
                value: entry.value.format(entry.setting.toCodable()),
                defaultValue: entry.value.format(entry.defaultValue),
                isSet: userDefaults.object(forKey: entry.key) != nil,
                needsRestart: entry.needsRestart,
                enumCases: entry.kind.enumCases.map { "\($0.raw) = \($0.name)" }.joined(separator: ", "))
        }
    }

    /// Sets `key` to `text` if it parses as the setting's kind; otherwise records and returns why not,
    /// changing nothing.
    @discardableResult
    func apply(_ text: String, to key: String) -> SettingParseError? {
        guard let entry = entry(for: key) else { return nil }
        switch entry.value.parse(text) {
        case .failure(let error):
            errors[key] = error.message
            return error
        case .success(let value):
            entry.setting.load(from: value)
            changed(entry)
            return nil
        }
    }

    /// Restores the setting's default and removes its key, so it reads as never set.
    func reset(_ key: String) {
        guard let entry = entry(for: key) else { return }
        entry.setting.load(from: entry.defaultValue)
        userDefaults.removeObject(forKey: key)
        changed(entry)
    }

    private func entry(for key: String) -> SettingEntry? {
        entries.first { $0.key == key }
    }

    private func changed(_ entry: SettingEntry) {
        errors[entry.key] = nil
        if entry.needsRestart { restartNeeded = true }
        // The `.configImported` observer reloads the rows.
        Notification.Name.configImported.post(center: notificationCenter)
        entry.extraNotification?.post(center: notificationCenter)
    }
}
#endif
