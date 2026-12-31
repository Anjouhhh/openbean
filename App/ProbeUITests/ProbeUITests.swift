import XCTest

/// Throwaway: long-press, copy, flick, status-bar tap, cancel, reopen and send on the confirmation page.
final class ProbeUITests: XCTestCase {
    private var out: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["PROBE_OUT"] ?? NSTemporaryDirectory()) }

    override func setUp() { continueAfterFailure = true }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-tab", "recordings", "-library", "title:Q4", "-aiDemo", "confirm"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["发送到 api.example.com"].waitForExistence(timeout: 60), "confirmation page opened")
        sleep(1)
        return app
    }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: out.appendingPathComponent("ui-\(name).png"))
    }

    private func note(_ name: String, _ text: String) {
        try? Data(text.utf8).write(to: out.appendingPathComponent("ui-\(name).txt"))
    }

    private func point(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func menu(_ app: XCUIApplication, _ name: String) {
        sleep(1)
        shot(name)
        let items = app.menuItems.allElementsBoundByIndex.map(\.label)
        note(name, "menuItems: \(items)\n\n\(app.debugDescription)")
    }

    private func item(_ app: XCUIApplication, _ labels: [String]) -> XCUIElement? {
        for label in labels {
            for query in [app.menuItems, app.buttons, app.staticTexts] where query[label].firstMatch.exists {
                return query[label].firstMatch
            }
        }
        return nil
    }

    func test1MenuOnInstructions() {
        let app = launch()
        point(app, 0.4, 0.40).press(forDuration: 1.2)
        menu(app, "menu-instructions")
    }

    func test2MenuOnRequest() {
        let app = launch(["-probeRequest", "YES", "-probeBottom", "YES"])
        point(app, 0.5, 0.5).press(forDuration: 1.2)
        menu(app, "menu-request")
    }

    /// Real touches through SpringBoard: reading a 65k-character page as test elements takes longer than XCTest allows.
    private func flicks(_ name: String, _ extra: [String], wait: UInt32) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-tab", "recordings", "-library", "title:Q4", "-aiDemo", "confirm"] + extra
        app.launch()
        sleep(wait)
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ y: CGFloat) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)) }
        shot("\(name)-0")
        for i in 1...5 {
            at(0.72).press(forDuration: 0.01, thenDragTo: at(0.18), withVelocity: .fast, thenHoldForDuration: 0)
            shot("\(name)-down-\(i)")
        }
        screen.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.025)).tap()
        usleep(100_000); shot("\(name)-top-0")
        sleep(2); shot("\(name)-top-1")
        for i in 1...3 { at(0.72).press(forDuration: 0.01, thenDragTo: at(0.18), withVelocity: .fast, thenHoldForDuration: 0); if i == 3 { shot("\(name)-again") } }
        at(0.25).press(forDuration: 0.01, thenDragTo: at(0.72), withVelocity: .fast, thenHoldForDuration: 0)
        shot("\(name)-back")
    }

    func test3FlickNormal() { flicks("flick", [], wait: 8) }
    func test5FlickLong() { flicks("flicklong", ["-probeLong", "YES"], wait: 10) }

    func test4CancelReopenSend() {
        let app = launch()
        app.buttons["先不发"].firstMatch.tap()
        sleep(1); shot("flow-1-cancelled")
        XCTAssertFalse(app.buttons["发送到 api.example.com"].exists, "cancel closes the page")
        let review = app.buttons["检查发送内容"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 10), "compose page offers the check again")
        review.tap()
        let send = app.buttons["发送到 api.example.com"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 20), "page opens again")
        sleep(1); shot("flow-2-reopened")
        app.swipeUp(); sleep(1); shot("flow-3-scrolled")
        for _ in 0..<12 where !app.buttons["查看完整请求"].isHittable { app.swipeUp(velocity: .fast) }
        app.buttons["查看完整请求"].firstMatch.tap()
        sleep(1); shot("flow-4-request-open")
        send.tap()
        usleep(300_000); shot("flow-5-sending")
        sleep(3); shot("flow-6-result")
        XCTAssertFalse(send.exists, "the page is gone after sending")
    }

    func test9CopyAll() {
        let app = launch()
        point(app, 0.4, 0.66).press(forDuration: 1.2)
        menu(app, "menu-transcript")
        guard let all = item(app, ["全选", "Select All"]) else { return XCTFail("no Select All in the menu") }
        all.tap()
        menu(app, "menu-all-selected")
        guard let copy = item(app, ["拷贝", "复制", "Copy"]) else { return XCTFail("no Copy in the menu") }
        copy.tap()
        sleep(1); shot("copied")
    }
}
