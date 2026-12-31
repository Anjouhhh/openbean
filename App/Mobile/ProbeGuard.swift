import SwiftUI
import UIKit

extension Probe {
    static func value(_ k: String) -> String { UserDefaults.standard.string(forKey: k) ?? "" }

    static func log(_ text: String) {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("probe-guard.txt")
        let line = String(format: "%.2f ", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 100_000)) + text + "\n"
        if let h = try? FileHandle(forWritingTo: f) {
            _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: f)
        }
    }
}

/// Throwaway: lists the gestures around the recording page, logs which one begins, and tries ways to switch them off.
struct ProbeGuard: UIViewControllerRepresentable {
    let blocked: Bool

    func makeCoordinator() -> Watcher { Watcher() }
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let watcher = context.coordinator
        let blocked = blocked
        Task { @MainActor in
            for _ in 0..<30 {
                if controller.parent?.navigationController != nil { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let nav = controller.parent?.navigationController else { Probe.log("no navigation controller"); return }
            var page: UIViewController = controller
            while let up = page.parent, up !== nav { page = up }
            watcher.dump("before", blocked, page, nav)
            watcher.apply(blocked, page, nav)
            try? await Task.sleep(for: .seconds(1))
            watcher.dump("after", blocked, page, nav)
        }
    }

    @MainActor
    final class Watcher: NSObject {
        private var kept: UIViewController.Transition?
        private var seen = Set<ObjectIdentifier>()

        func apply(_ blocked: Bool, _ page: UIViewController, _ nav: UINavigationController) {
            switch Probe.value("probeGuard") {
            case "nil":
                if blocked {
                    if let now = page.preferredTransition { kept = now }
                    page.preferredTransition = nil
                } else if let kept, page.preferredTransition == nil {
                    page.preferredTransition = kept
                }
            case "gestures":
                for g in page.view.gestureRecognizers ?? [] {
                    let name = String(describing: type(of: g))
                    if ["_UIParallaxTransitionPanGestureRecognizer", "_UIContentSwipeDismissGestureRecognizer",
                        "_UISwipeDownGestureRecognizer", "_UITransformGestureRecognizer"].contains(name) { g.isEnabled = !blocked }
                }
            default: break
            }
        }

        func dump(_ when: String, _ blocked: Bool, _ page: UIViewController, _ nav: UINavigationController) {
            var text = "\(when) guard=\(Probe.value("probeGuard")) blocked=\(blocked) page=\(type(of: page)) transition=\(String(describing: page.preferredTransition)) hidesBack=\(page.navigationItem.hidesBackButton)\n"
            text += "  edge pop enabled=\(nav.interactivePopGestureRecognizer?.isEnabled ?? false) content pop enabled=\(nav.interactiveContentPopGestureRecognizer?.isEnabled ?? false)\n"
            let places: [(String, UIView?)] = [("page", page.view), ("nav", nav.view), ("container", page.view.superview), ("outer", page.view.superview?.superview)]
            for (name, view) in places {
                for g in view?.gestureRecognizers ?? [] {
                    text += "  \(name): \(type(of: g)) super=\(String(describing: g.superclass)) enabled=\(g.isEnabled) delegate=\(g.delegate.map { String(describing: type(of: $0)) } ?? "nil") name=\(g.name ?? "")\n"
                    if seen.insert(ObjectIdentifier(g)).inserted { g.addTarget(self, action: #selector(fired(_:))) }
                }
            }
            Probe.log(text)
        }

        @objc func fired(_ g: UIGestureRecognizer) {
            guard g.state != .changed else { return }
            Probe.log("GESTURE \(type(of: g)) state=\(g.state.rawValue)")
        }
    }
}
