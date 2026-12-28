// SPDX-License-Identifier: Apache-2.0

import CoreAudio
import Foundation

/// Manages installation, version checks, and removal of the embedded CoreAudio HAL
/// `OpenBeanMic.driver` bundle into `/Library/Audio/Plug-Ins/HAL/`.
enum VirtualMicDriverInstaller {
    static let inputUID = "dev.openbean.mic.input"
    static let bridgeUID = "dev.openbean.mic.bridge"
    static let installedURL = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/OpenBeanMic.driver")

    static var bundledURL: URL {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/Audio/OpenBeanMic.driver")
    }

    enum Status: Equatable, Sendable {
        case notInstalled
        case needsUpdate(installed: String, bundled: String)
        case installedPendingReload
        case ready(version: String)
        case bundleMissing

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    enum InstallerError: LocalizedError {
        case bundleMissing
        case cancelled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .bundleMissing:
                return String(localized: "The bundled OpenBeanMic driver could not be found inside OpenBean.")
            case .cancelled:
                return String(localized: "Administrator permission was cancelled.")
            case let .failed(msg):
                return msg
            }
        }
    }

    static func findDeviceID(uid: String) -> AudioDeviceID? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var cfUID = uid as CFString
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = withUnsafePointer(to: &cfUID) { uidPtr in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                UInt32(MemoryLayout<CFString>.size),
                uidPtr,
                &size,
                &deviceID
            )
        }
        guard status == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        return deviceID
    }

    static func bundleVersion(at url: URL) -> String? {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL) as? [String: Any] else { return nil }
        let short = (dict["CFBundleShortVersionString"] as? String) ?? ""
        let build = (dict["CFBundleVersion"] as? String) ?? ""
        if short.isEmpty && build.isEmpty { return nil }
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    static func currentStatus() -> Status {
        let fm = FileManager.default
        let bundledExists = fm.fileExists(atPath: bundledURL.path)
        let installedExists = fm.fileExists(atPath: installedURL.path)

        if !installedExists {
            return bundledExists ? .notInstalled : .bundleMissing
        }

        let installedVer = bundleVersion(at: installedURL) ?? "0"
        if bundledExists, let bundledVer = bundleVersion(at: bundledURL), bundledVer != installedVer {
            return .needsUpdate(installed: installedVer, bundled: bundledVer)
        }

        if findDeviceID(uid: inputUID) != nil && findDeviceID(uid: bridgeUID) != nil {
            return .ready(version: installedVer)
        }
        return .installedPendingReload
    }

    /// Copies `OpenBeanMic.driver` into `/Library/Audio/Plug-Ins/HAL/`, sets `root:wheel` ownership,
    /// restarts `coreaudiod`, and polls CoreAudio until both devices register (up to 5 s).
    static func install() async throws {
        guard FileManager.default.fileExists(atPath: bundledURL.path) else {
            throw InstallerError.bundleMissing
        }
        let src = shellQuote(bundledURL.path)
        let dst = shellQuote(installedURL.path)
        let parent = shellQuote(installedURL.deletingLastPathComponent().path)
        let cmd = "mkdir -p \(parent) && rm -rf \(dst) && ditto \(src) \(dst) && chown -R root:wheel \(dst) && chmod -R go-w \(dst) && (xattr -dr com.apple.quarantine \(dst) 2>/dev/null || true) && (launchctl kickstart -kp system/com.apple.audio.coreaudiod || killall -9 coreaudiod)"
        try await runPrivileged(cmd)

        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            if findDeviceID(uid: inputUID) != nil && findDeviceID(uid: bridgeUID) != nil {
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// Removes `OpenBeanMic.driver` from `/Library/Audio/Plug-Ins/HAL/` and restarts `coreaudiod`.
    static func uninstall() async throws {
        let dst = shellQuote(installedURL.path)
        let cmd = "rm -rf \(dst) && (launchctl kickstart -kp system/com.apple.audio.coreaudiod || killall -9 coreaudiod)"
        try await runPrivileged(cmd)

        let deadline = Date().addingTimeInterval(4.0)
        while Date() < deadline {
            if findDeviceID(uid: inputUID) == nil && findDeviceID(uid: bridgeUID) == nil {
                return
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func runPrivileged(_ shellCommand: String) async throws {
        let escaped = appleScriptEscape(shellCommand)
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", script]
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        cont.resume()
                    } else {
                        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if errText.contains("-128") || errText.localizedCaseInsensitiveContains("User canceled") {
                            cont.resume(throwing: InstallerError.cancelled)
                        } else {
                            let msg = errText.isEmpty ? "Failed to update audio driver (exit \(proc.terminationStatus))." : errText
                            cont.resume(throwing: InstallerError.failed(msg))
                        }
                    }
                } catch {
                    cont.resume(throwing: InstallerError.failed(error.localizedDescription))
                }
            }
        }
    }
}
