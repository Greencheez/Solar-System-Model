//
//  Solar_System_ModelUITests.swift
//  Solar System ModelUITests
//
//  Created by Asher Ciobo on 29/03/2026.
//

import XCTest

final class Solar_System_ModelUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testArchiveHeaderStaysFixedWhenSidebarCollapses() throws {
        let app = XCUIApplication()
        app.launch()

        let archiveButton = app.buttons["Object Archive"]
        XCTAssertTrue(archiveButton.waitForExistence(timeout: 15))
        archiveButton.click()

        let closeButton = app.buttons["Close Object Archive"]
        let hideSidebarButton = app.buttons["Hide archive sidebar"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5))
        XCTAssertTrue(hideSidebarButton.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch
        XCTAssertTrue(window.exists)
        XCTAssertGreaterThan(closeButton.frame.midX, window.frame.midX)
        let headerY = closeButton.frame.minY

        hideSidebarButton.click()
        let showSidebarButton = app.buttons["Show archive sidebar"]
        XCTAssertTrue(showSidebarButton.waitForExistence(timeout: 5))
        XCTAssertEqual(closeButton.frame.minY, headerY, accuracy: 1)

        showSidebarButton.click()
        XCTAssertTrue(hideSidebarButton.waitForExistence(timeout: 5))
        XCTAssertEqual(closeButton.frame.minY, headerY, accuracy: 1)

        closeButton.click()
        XCTAssertFalse(closeButton.waitForExistence(timeout: 2))
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
