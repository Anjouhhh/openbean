import SwiftUI
import UIKit

/// Throwaway: launch arguments and files of the probe.
enum Probe {
    static func value(_ k: String) -> String { UserDefaults.standard.string(forKey: k) ?? "" }

    /// The UI test passes a folder on the Mac; without it the files stay in the app's tmp.
    static var directory: URL {
        ProcessInfo.processInfo.environment["PROBE_OUT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
    }

    static var stamp: String { String(format: "%.2f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 100_000)) }

    static func log(_ text: String) {
        let f = directory.appendingPathComponent("probe-guard.txt")
        let line = "\(stamp) \(text)\n"
        if let h = try? FileHandle(forWritingTo: f) {
            _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: f)
        }
    }
}

/// Throwaway: only watches. Logs the page's transition, the gestures around it and which one begins or ends.
struct ProbeGuard: UIViewControllerRepresentable {
    let unsaved: Bool

    func makeCoordinator() -> Watcher { Watcher() }
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = PopLogger()
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.watch(controller, unsaved: unsaved)
    }

    /// Logs whether the page has its zoom transition at the moment it starts to leave.
    final class PopLogger: UIViewController {
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            var page: UIViewController = self
            while let up = page.parent, !(up is UINavigationController) { page = up }
            Probe.log("POP transition=\(page.preferredTransition != nil) animated=\(animated)")
        }
    }

    @MainActor
    final class Watcher: NSObject {
        private var unsaved: Bool?
        private var dumpAt: Date?
        private var lastState = ""
        private var attached = false
        private var running = false
        private let seen = NSHashTable<UIGestureRecognizer>.weakObjects()

        func watch(_ controller: UIViewController, unsaved now: Bool) {
            if unsaved != now {
                unsaved = now
                dumpAt = Date().addingTimeInterval(1)
                Probe.log("unsaved=\(now)")
            }
            guard !running else { return }
            running = true
            // keeps looking, because UIKit installs recognizers later, e.g. when a transition comes back
            Task { @MainActor [weak controller] in
                while self.look(controller) { try? await Task.sleep(for: .milliseconds(250)) }
                self.running = false
            }
        }

        private func look(_ controller: UIViewController?) -> Bool {
            guard let controller else { return false }
            guard let nav = controller.parent?.navigationController else { return !attached }
            attached = true
            var page: UIViewController = controller
            while let up = page.parent, up !== nav { page = up }

            var zoom = 0
            var list = ""
            let places: [(String, UIView?)] = [("page", page.view), ("nav", nav.view), ("container", page.view.superview), ("outer", page.view.superview?.superview)]
            for (place, view) in places {
                for g in view?.gestureRecognizers ?? [] {
                    let line = "\(place): \(type(of: g)) enabled=\(g.isEnabled) name=\(g.name ?? "")"
                    list += "\n  " + line
                    if (g.name ?? "").hasPrefix("com.apple.UIKit.ZoomInteractiveDismiss") { zoom += 1 }
                    if !seen.contains(g) {
                        seen.add(g)
                        g.addTarget(self, action: #selector(fired(_:)))
                        Probe.log("NEW \(line)")
                    }
                }
            }

            let state = "unsaved=\(unsaved == true) transition=\(page.preferredTransition != nil) zoom=\(zoom)"
            if state != lastState {
                lastState = state
                Probe.log("STATE \(state)")
            }
            // only the page that is on top speaks for the current state
            if nav.viewControllers.last === page {
                try? Data(state.utf8).write(to: Probe.directory.appendingPathComponent("probe-state.txt"), options: .atomic)
            }
            if let at = dumpAt, Date() >= at {
                dumpAt = nil
                Probe.log("DUMP \(state) transition=\(String(describing: page.preferredTransition)) hidesBack=\(page.navigationItem.hidesBackButton) edgePop=\(nav.interactivePopGestureRecognizer?.isEnabled ?? false) contentPop=\(nav.interactiveContentPopGestureRecognizer?.isEnabled ?? false)\(list)")
            }
            return true
        }

        @objc func fired(_ g: UIGestureRecognizer) {
            guard g.state != .changed else { return }
            Probe.log("GESTURE \(type(of: g)) name=\(g.name ?? "") state=\(g.state.rawValue)")
        }
    }
}
