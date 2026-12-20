/// SettingsEditorTests.swift

import SwiftUI
import XCTest
@testable import Rectangle

#if OWN_BUILD
/// The settings editor's values and catalog, with the catalog checked against the source it copies.
final class SettingValueTests: XCTestCase {

    private func value(_ kind: SettingKind, default defaultValue: CodableDefault = CodableDefault()) -> SettingValue {
        SettingValue(kind: kind, defaultValue: defaultValue)
    }

    private func parsed(_ value: SettingValue, _ text: String) -> CodableDefault? {
        try? value.parse(text).get()
    }

    private func error(_ value: SettingValue, _ text: String) -> SettingParseError? {
        if case .failure(let error) = value.parse(text) { return error }
        return nil
    }

    func testBoolAcceptsTrueAndFalseOnly() {
        let bool = value(.bool)
        XCTAssertEqual(parsed(bool, " TRUE ")?.bool, true)
        XCTAssertEqual(parsed(bool, "false")?.bool, false)
        XCTAssertEqual(error(bool, "1"), .notBool)
        XCTAssertEqual(error(bool, ""), .notBool)
    }

    func testOptionalBoolMapsToStoredInts() {
        let optional = value(.optionalBool)
        XCTAssertEqual(parsed(optional, "unset")?.int, 0)
        XCTAssertEqual(parsed(optional, "")?.int, 0)
        XCTAssertEqual(parsed(optional, "true")?.int, 1)
        XCTAssertEqual(parsed(optional, "false")?.int, 2)
        XCTAssertEqual(error(optional, "2"), .notOptionalBool)
    }

    func testIntAcceptsWholeNumbersOnly() {
        let int = value(.int, default: CodableDefault(int: 0))
        XCTAssertEqual(parsed(int, "-3")?.int, -3)
        XCTAssertEqual(parsed(int, "0")?.int, 0)
        XCTAssertEqual(error(int, "1.5"), .notInteger)
        XCTAssertEqual(error(int, "x"), .notInteger)
    }

    func testPositiveIntRejectsZero() {
        let positive = value(.positiveInt, default: CodableDefault(int: 3))
        XCTAssertEqual(parsed(positive, "1")?.int, 1)
        XCTAssertEqual(error(positive, "0"), .notPositive)
        XCTAssertEqual(error(positive, "-2"), .notPositive)
    }

    func testZeroRejectedWhenDefaultNonZero() {
        XCTAssertEqual(error(value(.float, default: CodableDefault(float: 5)), "0"), .zeroReadsAsDefault)
        XCTAssertEqual(error(value(.int, default: CodableDefault(int: 250)), "0"), .zeroReadsAsDefault)
        XCTAssertEqual(parsed(value(.float, default: CodableDefault(float: 0)), "0")?.float, 0)
        XCTAssertEqual(parsed(value(.double, default: CodableDefault(double: 2)), "0")?.double, 0)
    }

    func testFloatAndDoubleRejectNonNumbers() {
        XCTAssertEqual(parsed(value(.float), "2.5")?.float, 2.5)
        XCTAssertEqual(parsed(value(.double), "-1")?.double, -1)
        XCTAssertEqual(error(value(.float), "abc"), .notNumber)
        XCTAssertEqual(error(value(.double), "inf"), .notNumber)
        XCTAssertEqual(error(value(.double), "nan"), .notNumber)
    }

    func testStringKeepsTextAndEmptyIsNoValue() {
        XCTAssertEqual(parsed(value(.string), " a b ")?.string, " a b ")
        XCTAssertNil(parsed(value(.string), "")?.string)
    }

    func testJSONValidatesAgainstType() throws {
        let entry = SettingEntry.json(JSONDefault<[String]>(key: SettingsEditorTestKeys.fresh()))
        XCTAssertEqual(try entry.value.parse(#"["a","b"]"#).get().string, #"["a","b"]"#)
        XCTAssertNil(try entry.value.parse("  ").get().string)
        XCTAssertEqual(error(entry.value, #"{"a":1}"#), .invalidJSON)
        XCTAssertEqual(error(entry.value, "[1,2]"), .invalidJSON)
        XCTAssertEqual(error(entry.value, "[\"a\""), .invalidJSON)
    }

    func testSnapAreaJSONValidatesAgainstSnapAreaConfig() {
        let entry = SettingsCatalog.entries.first { $0.key == Defaults.landscapeSnapAreas.key }!
        // A dictionary keyed by an Int enum encodes as an array of alternating keys and values.
        XCTAssertNotNil(parsed(entry.value, "[]"))
        XCTAssertEqual(error(entry.value, #"{"x":1}"#), .invalidJSON)
    }

    func testIntEnumRejectsUnknownRaw() {
        let entry = SettingsCatalog.entries.first { $0.key == Defaults.cornerCycleExpansionAxis.key }!
        XCTAssertEqual(parsed(entry.value, "0")?.int, 0)
        guard case .unknownCase(let valid) = error(entry.value, "63") else {
            return XCTFail("63 names no CornerCycleExpansionMode")
        }
        XCTAssertTrue(valid.contains("0 (horizontal)"), valid)
        XCTAssertEqual(error(entry.value, "x"), .notInteger)
    }

    func testEnumCasesListsEveryCase() {
        let entry = SettingsCatalog.entries.first { $0.key == Defaults.subsequentExecutionMode.key }!
        XCTAssertEqual(entry.kind.enumCases.map(\.raw), [0, 1, 2, 3, 4, 5, 6])
        XCTAssertTrue(value(.int).kind.enumCases.isEmpty)
    }

    func testFormatRoundTrips() throws {
        let cases: [(SettingKind, CodableDefault, String)] = [
            (.bool, CodableDefault(bool: true), "true"),
            (.optionalBool, CodableDefault(int: 0), "unset"),
            (.optionalBool, CodableDefault(int: 1), "true"),
            (.optionalBool, CodableDefault(int: 2), "false"),
            (.int, CodableDefault(int: -4), "-4"),
            (.positiveInt, CodableDefault(int: 3), "3"),
            (.float, CodableDefault(float: 5), "5.0"),
            (.float, CodableDefault(float: 0.25), "0.25"),
            (.double, CodableDefault(double: -1), "-1.0"),
            (.string, CodableDefault(string: "x"), "x"),
            (.string, CodableDefault(string: nil), ""),
        ]
        for (kind, stored, text) in cases {
            let settingValue = value(kind)
            XCTAssertEqual(settingValue.format(stored), text, kind.name)
            let reparsed = try settingValue.parse(text).get()
            XCTAssertEqual(settingValue.format(reparsed), text, kind.name)
        }
    }
}

/// Keys no real setting uses, for settings the tests make.
enum SettingsEditorTestKeys {
    static let prefix = "ownBuild.settingsEditorTest."

    static func fresh() -> String { prefix + UUID().uuidString }

    static func removeAll() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

final class SettingsCatalogTests: XCTestCase {

    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()

    override func tearDown() {
        SettingsEditorTestKeys.removeAll()
        super.tearDown()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.repoRoot.appendingPathComponent(path), encoding: .utf8)
    }

    func testCatalogKeysUnique() {
        let keys = SettingsCatalog.entries.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count, "duplicate keys: \(keys.filter { k in keys.filter { $0 == k }.count > 1 })")
    }

    func testCatalogCoversDefaultsArray() {
        let catalogKeys = Set(SettingsCatalog.entries.map(\.key))
        let missing = Defaults.array.map(\.key).filter { !catalogKeys.contains($0) }
        XCTAssertEqual(missing, [])
    }

    func testStringEntriesAreNotJSON() {
        for entry in SettingsCatalog.entries {
            if case .string = entry.kind {
                XCTAssertFalse(String(describing: type(of: entry.setting)).hasPrefix("JSONDefault"),
                               "\(entry.key) is JSON; list it with .json")
            }
        }
    }

    func testHelperDefaultsMatchFreshSettings() {
        let bool = BoolDefault(key: SettingsEditorTestKeys.fresh())
        XCTAssertEqual(SettingEntry.bool(bool).defaultValue.bool, bool.enabled)
        let optional = OptionalBoolDefault(key: SettingsEditorTestKeys.fresh())
        XCTAssertEqual(SettingEntry.optionalBool(optional).defaultValue.int, optional.toCodable().int)
        let int = IntDefault(key: SettingsEditorTestKeys.fresh())
        XCTAssertEqual(SettingEntry.int(int).defaultValue.int, int.value)
        let float = FloatDefault(key: SettingsEditorTestKeys.fresh())
        XCTAssertEqual(SettingEntry.float(float).defaultValue.float, float.value)
        let double = DoubleDefault(key: SettingsEditorTestKeys.fresh())
        XCTAssertEqual(SettingEntry.double(double).defaultValue.double, double.value)
        let string = StringDefault(key: SettingsEditorTestKeys.fresh())
        XCTAssertEqual(SettingEntry.string(string).defaultValue.string, string.value)
        let json = JSONDefault<[String]>(key: SettingsEditorTestKeys.fresh())
        XCTAssertEqual(SettingEntry.json(json).defaultValue.string, json.value)
    }

    func testCatalogCoversEveryDeclaredDefault() throws {
        let declared = try declaredDefaults()
        let listed = try catalogLines()
        XCTAssertEqual(listed.count, SettingsCatalog.entries.count, "a catalog entry is not on one line of its own")
        XCTAssertEqual(Set(listed.map(\.name)).subtracting(declared.keys).sorted(), [], "listed but not declared")
        XCTAssertEqual(Set(declared.keys).subtracting(listed.map(\.name)).sorted(), [], "declared but not listed")
    }

    func testCatalogDefaultsMatchSource() throws {
        let declared = try declaredDefaults()
        for line in try catalogLines() {
            guard let source = declared[line.name] else { continue }
            XCTAssertEqual(line.defaultValue, source, "default of \(line.name)")
        }
    }

    /// A setting a long-lived object copies into a member when it is made is read only at launch.
    func testSettingsCapturedInMembersNeedRestart() throws {
        let restart = Set(SettingsCatalog.entries.filter(\.needsRestart).map(\.key))
        let namesToKeys = try catalogKeysByName()
        let capture = try NSRegularExpression(
            pattern: #"^    (?:(?:private|fileprivate|static|lazy) )*let [^{]*=.*\bDefaults\.(\w+)\."#,
            options: .anchorsMatchLines)
        var captured = Set<String>()
        let sources = Self.repoRoot.appendingPathComponent("Rectangle")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in capture.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                captured.insert(String(text[Range(match.range(at: 1), in: text)!]))
            }
        }
        XCTAssertFalse(captured.isEmpty, "the audit found no captures; its pattern is stale")
        for name in captured.sorted() {
            guard let key = namesToKeys[name] else { continue }
            XCTAssertTrue(restart.contains(key), "\(name) is copied into a member at launch; mark it restart: true")
        }
    }

    // MARK: - Source parsing

    /// `static let` settings declared on `Defaults`, by name, with their `defaultValue:` argument
    /// stripped of whitespace, or nil when the declaration gives none.
    private func declaredDefaults() throws -> [String: String?] {
        var result = [String: String?]()
        let declaration = try NSRegularExpression(pattern: #"static let (\w+) = [^(=\n]*\("#)
        let config = Self.repoRoot.appendingPathComponent("Rectangle")
        let files = FileManager.default.enumerator(at: config, includingPropertiesForKeys: nil)!
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            let isDefaults = file.lastPathComponent == "Defaults.swift"
            guard isDefaults || text.contains("extension Defaults {") else { continue }
            for match in declaration.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let name = String(text[Range(match.range(at: 1), in: text)!])
                let open = text.index(before: Range(match.range, in: text)!.upperBound)
                let arguments = topLevelArguments(text, openParen: open)
                let defaultValue = arguments.first { $0.hasPrefix("defaultValue:") }
                    .map { String($0.dropFirst("defaultValue:".count)) }
                result.updateValue(defaultValue, forKey: name)
            }
        }
        XCTAssertGreaterThan(result.count, 100, "Defaults.swift parsed to too few settings")
        return result
    }

    private struct CatalogLine {
        let name: String
        let defaultValue: String?
    }

    /// Each `.kind(Defaults.name, …),` line of `SettingsCatalog.swift`, with its unlabelled default argument.
    private func catalogLines() throws -> [CatalogLine] {
        let text = try source("Rectangle/SettingsEditor/SettingsCatalog.swift")
        let line = try NSRegularExpression(pattern: #"^\s*\.\w+\(Defaults\.(\w+)"#, options: .anchorsMatchLines)
        return line.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            let name = String(text[Range(match.range(at: 1), in: text)!])
            let start = Range(match.range, in: text)!.lowerBound
            let open = text[start...].firstIndex(of: "(")!
            let arguments = topLevelArguments(text, openParen: open).dropFirst()
            let unlabelled = arguments.filter { $0.range(of: #"^\w+:"#, options: .regularExpression) == nil }
            return CatalogLine(name: name, defaultValue: unlabelled.first)
        }
    }

    private func catalogKeysByName() throws -> [String: String] {
        let names = try catalogLines().map(\.name)
        let keys = SettingsCatalog.entries.map(\.key)
        XCTAssertEqual(names.count, keys.count)
        return Dictionary(zip(names, keys), uniquingKeysWith: { first, _ in first })
    }

    /// The arguments between `openParen` and its closing parenthesis, split at top-level commas,
    /// each stripped of whitespace.
    private func topLevelArguments(_ text: String, openParen: String.Index) -> [String] {
        var arguments = [String]()
        var current = ""
        var depth = 0
        var inString = false
        var index = text.index(after: openParen)
        while index < text.endIndex {
            let character = text[index]
            if inString {
                current.append(character)
                if character == "\"" { inString = false }
            } else {
                switch character {
                case "\"":
                    inString = true
                    current.append(character)
                case "(", "[", "{":
                    depth += 1
                    current.append(character)
                case ")", "]", "}":
                    if depth == 0 {
                        arguments.append(current)
                        return arguments.map { $0.filter { !$0.isWhitespace } }.filter { !$0.isEmpty }
                    }
                    depth -= 1
                    current.append(character)
                case "," where depth == 0:
                    arguments.append(current)
                    current = ""
                default:
                    current.append(character)
                }
            }
            index = text.index(after: index)
        }
        return []
    }
}

final class SettingsEditorModelTests: XCTestCase {
    private var center: NotificationCenter!
    private var posted: [Notification.Name] = []
    private var observers: [NSObjectProtocol] = []

    override func setUp() {
        super.setUp()
        center = NotificationCenter()
        posted = []
        observers = [Notification.Name.configImported, .defaultSnapAreas].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] in self?.posted.append($0.name) }
        }
    }

    override func tearDown() {
        observers.forEach(center.removeObserver)
        SettingsEditorTestKeys.removeAll()
        super.tearDown()
    }

    private func model(_ entries: [SettingEntry], userDefaults: UserDefaults = .standard) -> SettingsEditorModel {
        SettingsEditorModel(entries: entries, userDefaults: userDefaults, notificationCenter: center)
    }

    private func row(_ model: SettingsEditorModel, _ key: String) -> SettingsEditorModel.Row {
        model.rows.first { $0.key == key }!
    }

    func testEditorModelBuildsRowForEveryCatalogEntry() {
        let model = SettingsEditorModel(notificationCenter: center)
        XCTAssertEqual(model.rows.map(\.key), SettingsCatalog.entries.map(\.key))
        let margin = row(model, Defaults.snapEdgeMarginTop.key)
        XCTAssertTrue(margin.needsRestart)
        XCTAssertEqual(margin.defaultValue, "5.0")
        XCTAssertEqual(margin.kindName, "float")
        XCTAssertTrue(row(model, Defaults.blurAppearance.key).enumCases.hasPrefix("0 = system, 1 = light"))
    }

    func testIsSetReadsInjectedSuite() throws {
        let suiteName = SettingsEditorTestKeys.fresh()
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }
        let setting = BoolDefault(key: SettingsEditorTestKeys.fresh())
        XCTAssertFalse(row(model([.bool(setting)], userDefaults: suite), setting.key).isSet)
        suite.set(true, forKey: setting.key)
        XCTAssertTrue(row(model([.bool(setting)], userDefaults: suite), setting.key).isSet)
    }

    func testApplyUpdatesObjectAndPostsConfigImported() {
        let setting = BoolDefault(key: SettingsEditorTestKeys.fresh())
        let model = model([.bool(setting)])
        XCTAssertNil(model.apply("true", to: setting.key))
        XCTAssertTrue(setting.enabled)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: setting.key))
        XCTAssertEqual(posted, [.configImported])
        XCTAssertEqual(row(model, setting.key).value, "true")
        XCTAssertTrue(row(model, setting.key).isSet)
        XCTAssertFalse(model.restartNeeded)
    }

    func testApplyInvalidLeavesValueUntouched() {
        let setting = FloatDefault(key: SettingsEditorTestKeys.fresh(), defaultValue: 5)
        let model = model([.float(setting, 5)])
        XCTAssertEqual(model.apply("abc", to: setting.key), .notNumber)
        XCTAssertEqual(model.apply("0", to: setting.key), .zeroReadsAsDefault)
        XCTAssertEqual(setting.value, 5)
        XCTAssertNil(UserDefaults.standard.object(forKey: setting.key))
        XCTAssertEqual(posted, [])
        XCTAssertEqual(model.errors[setting.key], SettingParseError.zeroReadsAsDefault.message)
        XCTAssertNil(model.apply("7", to: setting.key))
        XCTAssertNil(model.errors[setting.key])
    }

    func testResetRemovesKeyAndRestoresDefault() {
        let setting = FloatDefault(key: SettingsEditorTestKeys.fresh(), defaultValue: 5)
        let model = model([.float(setting, 5)])
        model.apply("7.5", to: setting.key)
        XCTAssertEqual(UserDefaults.standard.float(forKey: setting.key), 7.5)
        model.reset(setting.key)
        XCTAssertEqual(setting.value, 5)
        XCTAssertNil(UserDefaults.standard.object(forKey: setting.key))
        XCTAssertEqual(row(model, setting.key).value, "5.0")
        XCTAssertFalse(row(model, setting.key).isSet)
        XCTAssertEqual(posted, [.configImported, .configImported])
    }

    func testOptionalBoolResetToUnset() {
        let setting = OptionalBoolDefault(key: SettingsEditorTestKeys.fresh())
        let model = model([.optionalBool(setting)])
        model.apply("false", to: setting.key)
        XCTAssertEqual(setting.enabled, false)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: setting.key), 2)
        model.reset(setting.key)
        XCTAssertNil(setting.enabled)
        XCTAssertNil(UserDefaults.standard.object(forKey: setting.key))
        XCTAssertEqual(row(model, setting.key).value, "unset")
    }

    func testJSONResetRestoresFallback() {
        let setting = JSONDefault<[String]>(key: SettingsEditorTestKeys.fresh(), defaultValue: ["a"])
        let model = model([.json(setting, ["a"])])
        XCTAssertNil(model.apply(#"["b","c"]"#, to: setting.key))
        XCTAssertEqual(setting.typedValue, ["b", "c"])
        model.reset(setting.key)
        XCTAssertEqual(setting.typedValue, ["a"])
        XCTAssertNil(UserDefaults.standard.object(forKey: setting.key))
        XCTAssertEqual(row(model, setting.key).value, #"["a"]"#)
    }

    func testIntEnumApplyStoresRawValue() {
        let setting = IntEnumDefault<CornerCycleExpansionMode>(key: SettingsEditorTestKeys.fresh(), defaultValue: .horizontal)
        let model = model([.intEnum(setting, .horizontal)])
        XCTAssertNotNil(model.apply("63", to: setting.key))
        XCTAssertNil(model.apply("1", to: setting.key))
        XCTAssertEqual(setting.value.rawValue, 1)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: setting.key), 1)
    }

    func testExtraNotificationPostedAfterConfigImported() {
        let setting = JSONDefault<[String]>(key: SettingsEditorTestKeys.fresh())
        let model = model([.json(setting, extraNotification: .defaultSnapAreas)])
        model.apply(#"["x"]"#, to: setting.key)
        XCTAssertEqual(posted, [.configImported, .defaultSnapAreas])
    }

    func testRestartNeededOnlyAfterLaunchOnlyChange() {
        let plain = BoolDefault(key: SettingsEditorTestKeys.fresh())
        let launchOnly = FloatDefault(key: SettingsEditorTestKeys.fresh(), defaultValue: 5)
        let model = model([.bool(plain), .float(launchOnly, 5, restart: true)])
        model.apply("true", to: plain.key)
        XCTAssertFalse(model.restartNeeded)
        model.apply("nope", to: launchOnly.key)
        XCTAssertFalse(model.restartNeeded)
        model.reset(launchOnly.key)
        XCTAssertTrue(model.restartNeeded)
    }

    func testSearchFiltersByKey() {
        let model = SettingsEditorModel(notificationCenter: center)
        model.search = " SNAPEDGE "
        XCTAssertEqual(model.visibleRows.map(\.key),
                       ["snapEdgeMarginTop", "snapEdgeMarginBottom", "snapEdgeMarginLeft", "snapEdgeMarginRight"])
        model.search = ""
        XCTAssertEqual(model.visibleRows.count, SettingsCatalog.entries.count)
    }

    func testReloadsOnConfigImported() {
        let setting = IntDefault(key: SettingsEditorTestKeys.fresh())
        let model = model([.int(setting)])
        setting.value = 9
        XCTAssertEqual(row(model, setting.key).value, "0")
        Notification.Name.configImported.post(center: center)
        XCTAssertEqual(row(model, setting.key).value, "9")
    }

    func testUnknownKeyChangesNothing() {
        let model = model([])
        XCTAssertNil(model.apply("1", to: "noSuchKey"))
        model.reset("noSuchKey")
        XCTAssertEqual(posted, [])
    }
}

final class SettingsEditorViewTests: XCTestCase {

    func testViewHostsTheCatalog() {
        let model = SettingsEditorModel(notificationCenter: NotificationCenter())
        let host = NSHostingView(rootView: SettingsEditorView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(host.fittingSize.width, 760)
        XCTAssertGreaterThanOrEqual(host.fittingSize.height, 400)
    }

    func testWindowControllerHostsTheEditor() throws {
        let controller = SettingsEditorWindowController(model: SettingsEditorModel(notificationCenter: NotificationCenter()))
        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(window.title, "Rectangle Settings Editor")
        XCTAssertFalse(window.isReleasedWhenClosed)
        XCTAssertTrue(window.contentViewController is NSHostingController<SettingsEditorView>)
    }
}
#endif
