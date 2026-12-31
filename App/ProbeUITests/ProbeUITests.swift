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

    func test1CopyNone() { copyAll("none") }
    func test2CopyLater() { copyAll("later") }
    func test3CopyPresent() { copyAll("present") }
    func test4CopyOwn() { copyAll("own") }

    /// Long press, Select All, then see whether Copy comes back by itself or only after tapping the selection.
    private func copyAll(_ how: String) {
        let app = launch(["-probeCopy", how])
        point(app, 0.4, 0.66).press(forDuration: 1.2)
        sleep(1)
        app.menuItems["全选"].firstMatch.tap()
        usleep(700_000); shot("copy-\(how)-1")
        sleep(2); shot("copy-\(how)-2")
        let copy = app.menuItems["拷贝"].firstMatch
        var log = "by itself: \(copy.exists)\n"
        for tap in 1...3 where !copy.exists {
            point(app, 0.4, 0.66).tap()
            sleep(2); shot("copy-\(how)-tap\(tap)")
            log += "after tap \(tap): \(copy.exists)\n"
        }
        note("copy-\(how)", log + app.debugDescription)
        guard copy.exists else { return XCTFail("no Copy after Select All (\(how))") }
        copy.tap()
        sleep(1); shot("copy-\(how)-done")
    }
}
