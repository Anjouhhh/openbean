import XCTest

/// Throwaway: leaving the recording page while an AI result is unsaved.
final class LeaveUITests: XCTestCase {
    private var out: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["PROBE_OUT"] ?? NSTemporaryDirectory()) }
    private let title = "AI 结果还没保存"
    private let message = "现在离开就没了。想再拿到，得把文字重新发一次。"

    override func setUp() { continueAfterFailure = true }

    private func launch(_ state: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-tab", "recordings", "-library", "title:Q4", "-aiDemo", state]
        app.launch()
        XCTAssertTrue(segment(app).waitForExistence(timeout: 60), "recording page opened")
        if state == "unsaved" {
            // a result saved by an earlier test may still be in the demo library
            let shown = app.buttons["保存到此录音"].waitForExistence(timeout: 10) || app.buttons["覆盖已保存结果"].exists
            XCTAssertTrue(shown, "unsaved result shown")
        }
        sleep(1)
        return app
    }

    private func segment(_ app: XCUIApplication) -> XCUIElement { app.buttons["我的 AI"].firstMatch }
    private func back(_ app: XCUIApplication) -> XCUIElement { app.navigationBars.buttons.element(boundBy: 0) }
    private func asked(_ app: XCUIApplication) -> Bool { app.staticTexts[title].waitForExistence(timeout: 3) }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: out.appendingPathComponent("leave-\(name).png"))
    }
    private func dump(_ app: XCUIApplication, _ name: String) {
        try? Data(app.debugDescription.utf8).write(to: out.appendingPathComponent("leave-\(name).txt"))
    }
    private func drag(_ app: XCUIApplication, from x: CGFloat) {
        func at(_ dx: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.45)) }
        at(x).press(forDuration: 0.05, thenDragTo: at(0.97), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(2)
    }
    private func left(_ app: XCUIApplication, _ why: String) {
        XCTAssertTrue(segment(app).waitForNonExistence(timeout: 5), why)
    }

    func test1BackAsksAndCancelKeeps() {
        let app = launch("unsaved")
        XCTAssertEqual(back(app).label, "返回")
        back(app).tap()
        XCTAssertTrue(asked(app), "back asks")
        XCTAssertTrue(app.staticTexts[message].exists, "message shown")
        XCTAssertTrue(app.buttons["保存并离开"].exists)
        XCTAssertTrue(app.buttons["不保存，直接离开"].exists)
        sleep(1); shot("1-asked"); dump(app, "1-asked")
        let cancel = app.buttons["取消"].firstMatch
        if cancel.exists && cancel.isHittable { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap() }
        sleep(1); shot("1-cancelled")
        XCTAssertFalse(app.staticTexts[title].exists, "question closed")
        XCTAssertTrue(app.buttons["保存到此录音"].exists, "result still there")
    }

    func test2SwipesNeverLoseTheResult() {
        let app = launch("unsaved")
        drag(app, from: 0.0); shot("2-edge")
        XCTAssertTrue(segment(app).exists, "edge swipe did not leave silently")
        if app.staticTexts[title].exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap(); sleep(1) }
        drag(app, from: 0.3); shot("2-middle")
        XCTAssertTrue(segment(app).exists, "swipe from the middle did not leave silently")
        XCTAssertTrue(app.buttons["保存到此录音"].exists, "result still there")
    }

    func test3AsksOnOtherSegmentsThenLeavesWithoutSaving() {
        let app = launch("unsaved")
        app.buttons["摘要"].firstMatch.tap(); sleep(1)
        back(app).tap()
        XCTAssertTrue(asked(app), "back asks on Summary too")
        shot("3-summary")
        app.buttons["不保存，直接离开"].firstMatch.tap()
        left(app, "left without saving"); sleep(1); shot("3-list")
        reopen(app)
        XCTAssertFalse(app.staticTexts["此录音已保存的结果"].exists, "nothing was saved")
        shot("3-reopened"); dump(app, "3-reopened")
    }

    func test4SaveAndLeaveThenReplace() {
        let app = launch("unsaved")
        back(app).tap(); XCTAssertTrue(asked(app))
        app.buttons["保存并离开"].firstMatch.tap()
        left(app, "left after saving")
        reopen(app) // the demo shows a fresh unsaved result every time the page opens, now above the saved one
        XCTAssertTrue(app.buttons["覆盖已保存结果"].waitForExistence(timeout: 5), "the first result was saved")
        back(app).tap(); XCTAssertTrue(asked(app))
        XCTAssertTrue(app.buttons["覆盖已保存结果并离开"].exists, "says it replaces the saved one")
        sleep(1); shot("4-replace"); dump(app, "4-replace")
        app.buttons["覆盖已保存结果并离开"].firstMatch.tap()
        left(app, "left after replacing")
    }

    func test5SavedOnThePageLeavesWithoutAsking() {
        let app = launch("unsaved")
        let save = app.buttons["保存到此录音"].exists ? app.buttons["保存到此录音"] : app.buttons["覆盖已保存结果"]
        save.firstMatch.tap(); sleep(1)
        XCTAssertTrue(back(app).exists); shot("5-saved")
        back(app).tap()
        left(app, "no question after saving")
    }

    func test6NothingUnsavedKeepsTheSystemGestures() {
        var app = launch("ready")
        shot("6-ready"); dump(app, "6-ready")
        back(app).tap(); left(app, "system back button")
        app = launch("ready")
        drag(app, from: 0.0); shot("6-edge"); left(app, "edge swipe goes back")
        app = launch("ready")
        drag(app, from: 0.3); shot("6-middle")
        try? Data("middle swipe left the page: \(!segment(app).exists)\n".utf8).write(to: out.appendingPathComponent("leave-6-middle.txt"))
    }

    private func reopen(_ app: XCUIApplication) {
        sleep(1)
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Q4 路线图评审")).firstMatch.tap()
        XCTAssertTrue(segment(app).waitForExistence(timeout: 10), "reopened")
        sleep(1)
    }
}
