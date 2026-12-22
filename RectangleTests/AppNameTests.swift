/// AppNameTests.swift

import XCTest
@testable import Rectangle

/// Text that is written in the code names the app as its bundle does.
final class AppNameTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AppNameTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testTheNameIsTheOneInTheInfoPlist() throws {
        let contents = folder.appendingPathComponent("Renamed.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "Zectangle"], format: .xml, options: 0)
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        let bundle = try XCTUnwrap(Bundle(url: contents.deletingLastPathComponent()))
        XCTAssertEqual(bundle.appName, "Zectangle")
    }

    func testTheLogWindowNamesTheApp() {
        XCTAssertEqual(LogWindowController.freshController().window?.title, "\(Bundle.main.appName) Logging")
    }

    func testARunningRectangleIsAConflictForABuildWithAnotherIdentifier() {
        XCTAssertEqual(AppDelegate.conflictingApp(running: ["com.apple.finder", "com.knollsoft.Rectangle"],
                                                  own: "io.github.tomlin256.zectangle"), "Rectangle")
    }

    func testTheAppIsNoConflictForItself() {
        XCTAssertNil(AppDelegate.conflictingApp(running: ["com.knollsoft.Rectangle"], own: "com.knollsoft.Rectangle"))
        XCTAssertNil(AppDelegate.conflictingApp(running: ["io.github.tomlin256.zectangle", "com.apple.finder"],
                                                own: "io.github.tomlin256.zectangle"))
    }

    func testTheOtherWindowManagersAreStillConflicts() {
        XCTAssertEqual(AppDelegate.conflictingApp(running: ["com.crowdcafe.windowmagnet"], own: nil), "Magnet")
    }
}
