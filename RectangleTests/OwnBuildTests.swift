/// OwnBuildTests.swift

import XCTest
@testable import Rectangle

/// This fork's own build, compiled with OWN_BUILD, never updates itself. The fork's gate builds the
/// tests with OWN_BUILD, so a run without it fails here rather than skipping these tests unseen.
final class OwnBuildTests: XCTestCase {

#if OWN_BUILD
    func testTheAppDelegateStartsNoUpdater() {
        XCTAssertNil(AppDelegate.instance.updaterController)
    }

    func testTheUpdateMenuItemIsHidden() throws {
        let item = try XCTUnwrap(AppDelegate.instance.updatesMenuItem)
        XCTAssertTrue(item.isHidden)
    }

    func testCheckingForUpdatesDoesNothingWithoutAnUpdater() {
        AppDelegate.instance.checkForUpdates(self)
        AppDelegate.instance.checkAutoCheckForUpdates()
        XCTAssertNil(AppDelegate.instance.updaterController)
    }
#else
    func testTheGateBuildsWithOwnBuild() {
        XCTFail("Build the tests with SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG OWN_BUILD', as the fork's gate does")
    }
#endif
}
