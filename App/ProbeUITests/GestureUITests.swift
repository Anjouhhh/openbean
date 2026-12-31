import UIKit
import XCTest

/// Throwaway: which gestures leave the recording page, with each way of blocking them.
/// Nothing is asserted; every result is a row in gestures.tsv.
final class GestureUITests: XCTestCase {
    private var out: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["PROBE_OUT"] ?? NSTemporaryDirectory()) }

    override func setUp() { continueAfterFailure = true }

    func testG1ReadyNone() { matrix("ready", "none") }
    func testG2UnsavedNone() { matrix("unsaved", "none") }
    func testG3UnsavedNil() { matrix("unsaved", "nil") }
    func testG4UnsavedDismiss() { matrix("unsaved", "dismiss") }
    func testG5UnsavedGestures() { matrix("unsaved", "gestures") }
    func testG6ReadyPlain() { matrix("ready", "plain") }
    func testG7UnsavedPlain() { matrix("unsaved", "plain") }

    private func segment(_ app: XCUIApplication) -> XCUIElement { app.buttons["我的 AI"].firstMatch }

    private func open(_ state: String, _ how: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-tab", "recordings", "-library", "title:Q4", "-aiDemo", state, "-probeGuard", how]
        app.launch()
        _ = segment(app).waitForExistence(timeout: 60)
        sleep(2)
        return app
    }

    private func matrix(_ state: String, _ how: String) {
        func drag(_ app: XCUIApplication, _ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ v: CGFloat) {
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y0))
            let b = app.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1))
            a.press(forDuration: 0, thenDragTo: b, withVelocity: XCUIGestureVelocity(rawValue: v), thenHoldForDuration: 0)
        }
        let moves: [(String, (XCUIApplication) -> Void)] = [
            ("edge-slow", { drag($0, 0.003, 0.5, 0.9, 0.5, 300) }),
            ("edge-fast", { drag($0, 0.003, 0.5, 0.9, 0.5, 1500) }),
            ("edge-title", { drag($0, 0.003, 0.17, 0.9, 0.17, 800) }),
            ("edge-plain", { $0.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).press(forDuration: 0.1, thenDragTo: $0.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))) }),
            ("middle-slow", { drag($0, 0.25, 0.55, 0.95, 0.55, 300) }),
            ("middle-fast", { drag($0, 0.25, 0.55, 0.95, 0.55, 1500) }),
            ("swipe-right", { $0.swipeRight(velocity: .fast) }),
            ("down", { drag($0, 0.5, 0.3, 0.5, 0.92, 1200) }),
            ("swipe-down", { $0.swipeDown(velocity: .fast) }),
            ("pinch", { $0.pinch(withScale: 0.3, velocity: -3) }),
        ]
        var app = open(state, how)
        for (name, move) in moves {
            if !segment(app).exists { app = open(state, how) }
            let start = Date()
            move(app)
            sleep(2)
            let left = !segment(app).exists
            row("\(state)\t\(how)\t\(name)\t\(left ? "LEFT" : "stayed")\t\(stamp(start))")
            shot("gesture-\(state)-\(how)-\(name)")
            if left {
                let card = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Q4 路线图评审")).firstMatch
                if card.waitForExistence(timeout: 5) { card.tap(); _ = segment(app).waitForExistence(timeout: 10); sleep(2) }
            }
        }
    }

    private func stamp(_ d: Date) -> String { String(format: "%.2f", d.timeIntervalSince1970.truncatingRemainder(dividingBy: 100_000)) }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.6)?.write(to: out.appendingPathComponent("\(name).jpg"))
    }

    private func row(_ text: String) {
        let f = out.appendingPathComponent("gestures.tsv")
        let before = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        try? (before + text + "\n").write(to: f, atomically: true, encoding: .utf8)
    }
}
