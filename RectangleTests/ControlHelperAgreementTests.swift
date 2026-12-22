/// ControlHelperAgreementTests.swift

import XCTest
@testable import Rectangle

/// The helper in `mcp/` is a package of its own, so what it must share with the app is compared as source.
final class ControlHelperAgreementTests: XCTestCase {

    private func matches(_ pattern: String, in file: String) throws -> [String] {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("mcp/Sources/ZectangleMCP/\(file)")
        let text = try String(contentsOf: source, encoding: .utf8)
        return try NSRegularExpression(pattern: pattern).matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { String(text[Range($0.range(at: 1), in: text)!]) }
    }

    func testTheHelperOffersTheToolsTheAppAnswers() throws {
        XCTAssertEqual(try matches(#"Tool\(name: "(\w+)""#, in: "Tools.swift"), ControlRequestHandler.Tool.allCases.map(\.rawValue))
    }

    func testTheHelperSpeaksTheAppsVersion() throws {
        XCTAssertEqual(try matches(#"static let version = (\d+)"#, in: "AppConnection.swift"), ["\(ControlRequestHandler.version)"])
    }

    func testTheHelperStatesTheAppsLimitOnABatch() throws {
        XCTAssertEqual(try matches(#""maxItems": (\d+)"#, in: "Tools.swift"), ["\(WindowControl.batchLimit)"])
    }
}
