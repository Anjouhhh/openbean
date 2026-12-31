import UIKit
import XCTest

/// Throwaway: which gestures leave the recording page, with the production blocker on and off.
/// Every result is a row in gestures.tsv, written before anything is asserted:
/// state, guard, how it was opened, move, LEFT/stayed, timestamp, run, unsaved result on screen, what the app saw.
final class GestureUITests: XCTestCase {
    private enum Opening: String { case card, search, programmatic }
    private enum Action { case nothing, save, discard }

    private struct Run {
        let name: String
        var state = "unsaved"
        var guardOn = true
        var opening = Opening.card
        var action = Action.nothing
        var guardText: String { guardOn ? "on" : "off" }
    }

    private typealias Move = (String, (XCUIApplication) -> Void)

    private var out: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["PROBE_OUT"] ?? NSTemporaryDirectory()) }
    private var stateFile: URL { out.appendingPathComponent("probe-state.txt") }
    private let title = "Q4 路线图评审"

    override func setUp() { continueAfterFailure = true }

    // A and B only record

    func testAReadyCard() {
        matrix(Run(name: "A", state: "ready"))
    }

    func testBUnsavedGuardOff() {
        matrix(Run(name: "B", guardOn: false))
    }

    func testCUnsavedStays() {
        let run = Run(name: "C")
        matrix(run) { app, move, left in
            XCTAssertFalse(left, "C \(move): left the page")
            XCTAssertTrue(self.resultShown(app), "C \(move): the unsaved result is gone")
        }
    }

    func testDSavedThenGestures() {
        matrix(Run(name: "D", action: .save))
    }

    func testEDiscardedThenGestures() {
        matrix(Run(name: "E", action: .discard))
    }

    func testFSearchStaysThenEdgeSwipeAfterSaving() {
        var run = Run(name: "F", opening: .search)
        var app = matrix(run) { app, move, left in
            XCTAssertFalse(left, "F \(move): left the page")
            XCTAssertTrue(self.resultShown(app), "F \(move): the unsaved result is gone")
        }
        if !segment(app).exists || !resultShown(app) { app = start(run) }
        run.action = .save
        act(run, app)
        let edge = moves[1] // edge-fast
        let left = perform(edge, run, app)
        XCTAssertTrue(left, "F: the edge swipe leaves once saved")
    }

    /// Opened by a push at launch, as the earlier probe did, to compare with A.
    func testGReadyProgrammatic() {
        matrix(Run(name: "G", state: "ready", opening: .programmatic))
    }

    /// Leaving a card-opened page through the question, for the recording and a look at the list afterwards.
    /// (LeaveUITests opens the page by a push at launch.)
    func testHLeaveFromCardBothWays() {
        let run = Run(name: "H")
        let app = start(run)
        let save = ["保存并离开", "覆盖已保存结果并离开"]
        let choices = [("save-and-leave", save), ("leave-without-saving", ["不保存，直接离开"]), ("saved-then-back", []),
                       ("leave-without-saving-2", ["不保存，直接离开"]), ("save-and-leave-2", save)]
        for (name, titles) in choices {
            if !segment(app).exists { open(run, app) }
            if titles.isEmpty { // the normal way out, to compare the animation with
                let onPage = app.buttons["保存到此录音"].exists ? app.buttons["保存到此录音"] : app.buttons["覆盖已保存结果"]
                onPage.firstMatch.tap(); sleep(3)
            }
            app.navigationBars.buttons["返回"].firstMatch.tap()
            if !titles.isEmpty {
                let button = app.buttons.matching(NSPredicate(format: "label IN %@", titles)).firstMatch
                if button.waitForExistence(timeout: 5) { sleep(1); button.tap() }
            }
            sleep(3)
            let left = !segment(app).exists
            let pop = lastPop()
            row(run, app, name, left ? "LEFT" : "stayed", stamp(Date()) + " " + pop)
            shot("list-after-\(name)")
            XCTAssertTrue(left, "H \(name): did not leave")
            XCTAssertTrue(pop.contains("transition=true"), "H \(name): left without the zoom transition: \(pop)")
        }
    }

    private func lastPop() -> String {
        let log = (try? String(contentsOf: out.appendingPathComponent("probe-guard.txt"), encoding: .utf8)) ?? ""
        return log.split(separator: "\n").last { $0.contains(" POP ") }.map(String.init) ?? "no pop"
    }

    // MARK: - steps

    private var moves: [Move] {
        func drag(_ app: XCUIApplication, _ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ v: CGFloat) {
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y0))
            let b = app.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1))
            a.press(forDuration: 0, thenDragTo: b, withVelocity: XCUIGestureVelocity(rawValue: v), thenHoldForDuration: 0)
        }
        return [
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
    }

    /// The ten moves. A page that was left is opened again and prepared the same way.
    @discardableResult
    private func matrix(_ run: Run, check: ((XCUIApplication, String, Bool) -> Void)? = nil) -> XCUIApplication {
        var app = start(run)
        act(run, app)
        for move in moves {
            if !segment(app).exists {
                if run.opening == .programmatic { app = start(run) } else { open(run, app) }
                act(run, app)
            }
            let left = perform(move, run, app)
            check?(app, move.0, left)
        }
        return app
    }

    private func perform(_ move: Move, _ run: Run, _ app: XCUIApplication) -> Bool {
        let began = stamp(Date())
        move.1(app)
        sleep(2)
        let left = !segment(app).exists
        row(run, app, move.0, left ? "LEFT" : "stayed", began)
        shot("gesture-\(run.name)-\(move.0)")
        return left
    }

    private func start(_ run: Run) -> XCUIApplication {
        try? FileManager.default.removeItem(at: stateFile)
        let app = XCUIApplication()
        var arguments = ["-demo", "YES", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-aiDemo", run.state]
        switch run.opening {
        case .card: arguments += ["-tab", "recordings"]
        case .search: arguments += ["-tab", "search", "-search", "Q4"]
        case .programmatic: arguments += ["-tab", "recordings", "-library", "title:Q4"]
        }
        if !run.guardOn { arguments += ["-probeGuard", "off"] }
        app.launchArguments = arguments
        app.launchEnvironment["PROBE_OUT"] = out.path
        app.launch()
        open(run, app)
        return app
    }

    /// The way a person does it: tap the card or the search result.
    private func open(_ run: Run, _ app: XCUIApplication) {
        if run.opening != .programmatic {
            let predicate = NSPredicate(format: "label CONTAINS %@", title)
            var link = app.buttons.matching(predicate).firstMatch
            if !link.waitForExistence(timeout: 30) { link = app.descendants(matching: .any).matching(predicate).firstMatch }
            if link.waitForExistence(timeout: 5) { sleep(1); link.tap() }
        }
        var ready = segment(app).waitForExistence(timeout: run.opening == .programmatic ? 60 : 15)
        if ready && run.state == "unsaved" {
            ready = app.buttons["保存到此录音"].waitForExistence(timeout: 10) || resultShown(app)
        }
        sleep(2)
        if !ready {
            row(run, app, "open", "FAILED", stamp(Date()))
            shot("open-failed-\(run.name)")
            try? Data(app.debugDescription.utf8).write(to: out.appendingPathComponent("open-failed-\(run.name).txt"))
            XCTFail("\(run.name): the recording page did not open")
        }
    }

    /// Saves or discards on the page, then checks that the zoom transition and its gestures are back.
    private func act(_ run: Run, _ app: XCUIApplication) {
        switch run.action {
        case .nothing:
            // the state at the start of the run, so the log and the table say what was being tested
            let expected = run.state == "unsaved" && run.guardOn
            let seen = waitForState(expected ? "transition=false zoom=0" : "unsaved=\(run.state == "unsaved")")
            row(run, app, "opened", "-", stamp(Date()))
            if expected { XCTAssertTrue(seen.contains("transition=false zoom=0"), "\(run.name): zoom gestures still there: \(seen)") }
            return
        case .save:
            let save = app.buttons["保存到此录音"].exists ? app.buttons["保存到此录音"] : app.buttons["覆盖已保存结果"]
            if save.firstMatch.exists { save.firstMatch.tap() }
        case .discard:
            let trash = app.buttons["丢掉这次的结果"].firstMatch
            if trash.exists { trash.tap() }
            let confirm = app.buttons["丢掉"].firstMatch
            if confirm.waitForExistence(timeout: 5) { confirm.tap() }
        }
        sleep(2)
        // opened from Search there is no transition to get back
        let zoomed = run.opening != .search
        let seen = waitForState(zoomed ? "unsaved=false transition=true zoom=3" : "unsaved=false")
        row(run, app, run.action == .save ? "saved" : "discarded", "-", stamp(Date()))
        shot("prepared-\(run.name)")
        XCTAssertFalse(resultShown(app), "\(run.name): the result is still unsaved")
        if zoomed {
            XCTAssertTrue(seen.contains("transition=true"), "\(run.name): transition not restored: \(seen)")
            XCTAssertFalse(seen.contains("zoom=0"), "\(run.name): zoom gestures not back: \(seen)")
        }
    }

    // MARK: - reading

    private func segment(_ app: XCUIApplication) -> XCUIElement { app.buttons["我的 AI"].firstMatch }
    private func resultShown(_ app: XCUIApplication) -> Bool {
        app.buttons["保存到此录音"].exists || app.buttons["覆盖已保存结果"].exists
    }
    private func appState() -> String { (try? String(contentsOf: stateFile, encoding: .utf8)) ?? "no state" }

    private func waitForState(_ wanted: String) -> String {
        for _ in 0..<20 where !appState().contains(wanted) { usleep(250_000) }
        return appState()
    }

    private func stamp(_ d: Date) -> String { String(format: "%.2f", d.timeIntervalSince1970.truncatingRemainder(dividingBy: 100_000)) }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.6)?.write(to: out.appendingPathComponent("\(name).jpg"))
    }

    private func row(_ run: Run, _ app: XCUIApplication, _ move: String, _ result: String, _ time: String) {
        let state = run.action == .nothing ? run.state : "\(run.state)>\(run.action == .save ? "saved" : "discarded")"
        let shown = segment(app).exists ? (resultShown(app) ? "unsaved-shown" : "no-unsaved") : "-"
        let text = [state, run.guardText, run.opening.rawValue, move, result, time, run.name, shown, appState()].joined(separator: "\t")
        let f = out.appendingPathComponent("gestures.tsv")
        let before = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        try? (before + text + "\n").write(to: f, atomically: true, encoding: .utf8)
    }
}
