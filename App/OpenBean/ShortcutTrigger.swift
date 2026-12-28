// SPDX-License-Identifier: Apache-2.0

import AppKit
import Carbon.HIToolbox
import Foundation

/// Synthesizes global keyboard shortcuts for external Mac voice input apps
/// (e.g. Doubao Input Method, WeType, macOS Dictation). Requires Accessibility permission.
enum ShortcutTrigger {
    static var hasPermission: Bool {
        Typist.trusted || CGPreflightPostEventAccess()
    }

    @discardableResult
    static func fire(_ shortcut: ExternalVoiceShortcut) -> Bool {
        guard hasPermission else {
            Log.write("外部语音快捷键未发送：缺少辅助功能权限")
            return false
        }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }

        switch shortcut {
        case .optionSpace:
            postKey(source: source, keyCode: CGKeyCode(kVK_Space), flags: .maskAlternate)
        case .controlSpace:
            postKey(source: source, keyCode: CGKeyCode(kVK_Space), flags: .maskControl)
        case .commandShiftSpace:
            postKey(source: source, keyCode: CGKeyCode(kVK_Space), flags: [.maskCommand, .maskShift])
        case .leftOptionCommand:
            postModifierChord(source: source, keys: [CGKeyCode(kVK_Option), CGKeyCode(kVK_Command)], flags: [.maskAlternate, .maskCommand])
        case .fnKey:
            postKey(source: source, keyCode: CGKeyCode(kVK_Function), flags: .maskSecondaryFn)
        }
        Log.write("已触发外部语音快捷键：\(shortcut.label)")
        return true
    }

    private static func postKey(source: CGEventSource, keyCode: CGKeyCode, flags: CGEventFlags) {
        if let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        usleep(25_000)
        if let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
            up.flags = []
            up.post(tap: .cghidEventTap)
        }
    }

    private static func postModifierChord(source: CGEventSource, keys: [CGKeyCode], flags: CGEventFlags) {
        for key in keys {
            if let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true) {
                down.flags = flags
                down.post(tap: .cghidEventTap)
            }
        }
        usleep(60_000)
        for key in keys.reversed() {
            if let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) {
                up.flags = []
                up.post(tap: .cghidEventTap)
            }
        }
    }
}
