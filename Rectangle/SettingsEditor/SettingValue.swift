/// SettingValue.swift

#if OWN_BUILD
import Foundation

/// How the settings editor reads, checks and shows one setting's value as text.
enum SettingKind {
    case bool
    /// Stored as 0 (unset), 1 (on) or 2 (off); shown as `unset`, `true` or `false`.
    case optionalBool
    case int
    /// At least 1.
    case positiveInt
    case float
    case double
    case string
    /// A JSON document that `accepts` decodes into the setting's type; empty means no value.
    case json(accepts: (String) -> Bool)
    /// A raw value that `caseName` names; `nil` from it means the value names no case.
    case intEnum(caseName: (Int) -> String?)

    var name: String {
        switch self {
        case .bool: return "bool"
        case .optionalBool: return "optional bool"
        case .int: return "int"
        case .positiveInt: return "positive int"
        case .float: return "float"
        case .double: return "double"
        case .string: return "string"
        case .json: return "JSON"
        case .intEnum: return "enum"
        }
    }

    /// The raw values an enum setting accepts, with their case names; empty for other kinds.
    /// Probes the raw values 0 to 63, which holds every enum setting Rectangle has.
    var enumCases: [(raw: Int, name: String)] {
        guard case .intEnum(let caseName) = self else { return [] }
        return (0..<64).compactMap { raw in caseName(raw).map { (raw, $0) } }
    }
}

/// Why a text cannot be a setting's value.
enum SettingParseError: Error, Equatable {
    case notBool
    case notOptionalBool
    case notInteger
    case notNumber
    case notPositive
    /// The setting's class reads a stored 0 back as its default, which is not 0.
    case zeroReadsAsDefault
    case invalidJSON
    case unknownCase(valid: String)

    var message: String {
        switch self {
        case .notBool: return "Enter true or false."
        case .notOptionalBool: return "Enter unset, true or false."
        case .notInteger: return "Enter a whole number."
        case .notNumber: return "Enter a number."
        case .notPositive: return "Enter a whole number of at least 1."
        case .zeroReadsAsDefault: return "0 reads back as the default; use Reset instead."
        case .invalidJSON: return "The JSON does not match this setting's type."
        case .unknownCase(let valid): return "Enter one of: \(valid)."
        }
    }
}

/// Parses and formats values of one kind of setting, as `CodableDefault`, the form
/// `Default.load(from:)` and `Default.toCodable()` use.
struct SettingValue {
    let kind: SettingKind
    /// The setting's default, in the same form.
    let defaultValue: CodableDefault

    func parse(_ text: String) -> Result<CodableDefault, SettingParseError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .bool:
            switch trimmed.lowercased() {
            case "true": return .success(CodableDefault(bool: true))
            case "false": return .success(CodableDefault(bool: false))
            default: return .failure(.notBool)
            }
        case .optionalBool:
            switch trimmed.lowercased() {
            case "", "unset": return .success(CodableDefault(int: 0))
            case "true": return .success(CodableDefault(int: 1))
            case "false": return .success(CodableDefault(int: 2))
            default: return .failure(.notOptionalBool)
            }
        case .int:
            guard let int = Int(trimmed) else { return .failure(.notInteger) }
            if int == 0, (defaultValue.int ?? 0) != 0 { return .failure(.zeroReadsAsDefault) }
            return .success(CodableDefault(int: int))
        case .positiveInt:
            guard let int = Int(trimmed) else { return .failure(.notInteger) }
            guard int >= 1 else { return .failure(.notPositive) }
            return .success(CodableDefault(int: int))
        case .float:
            guard let float = Float(trimmed), float.isFinite else { return .failure(.notNumber) }
            if float == 0, (defaultValue.float ?? 0) != 0 { return .failure(.zeroReadsAsDefault) }
            return .success(CodableDefault(float: float))
        case .double:
            guard let double = Double(trimmed), double.isFinite else { return .failure(.notNumber) }
            return .success(CodableDefault(double: double))
        case .string:
            return .success(CodableDefault(string: text.isEmpty ? nil : text))
        case .json(let accepts):
            if trimmed.isEmpty { return .success(CodableDefault(string: nil)) }
            guard accepts(trimmed) else { return .failure(.invalidJSON) }
            return .success(CodableDefault(string: trimmed))
        case .intEnum(let caseName):
            guard let int = Int(trimmed) else { return .failure(.notInteger) }
            guard caseName(int) != nil else {
                let valid = kind.enumCases.map { "\($0.raw) (\($0.name))" }.joined(separator: ", ")
                return .failure(.unknownCase(valid: valid))
            }
            return .success(CodableDefault(int: int))
        }
    }

    func format(_ value: CodableDefault) -> String {
        switch kind {
        case .bool:
            return value.bool.map { String($0) } ?? ""
        case .optionalBool:
            switch value.int {
            case 1: return "true"
            case 2: return "false"
            default: return "unset"
            }
        case .int, .positiveInt, .intEnum:
            return value.int.map { String($0) } ?? ""
        case .float:
            return value.float.map { String($0) } ?? ""
        case .double:
            return value.double.map { String($0) } ?? ""
        case .string, .json:
            return value.string ?? ""
        }
    }
}
#endif
