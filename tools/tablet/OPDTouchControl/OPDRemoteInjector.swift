// SPDX-License-Identifier: BSD-2-Clause-Patent
// OPDRemoteInjector — phone-as-keyboard injection bridge.
//
// Plans → the already-proven virtual-HID path (docs/PHONE_KEYBOARD_DESIGN.md §1):
//   - .typeText: NSPasteboard + Cmd+V over Feature Report 7 (end-to-end proof:
//     scripts/pad_ui.py copy_text, pbcopy + Cmd+V).
//   - .keyPress / .clearAll: OPDTouchBridge.sendKeyStateMods / clearAllKeys,
//     press-hold-release mirroring OPDMultiTouchKeyView drainNextQuickTap
//     (6 ms hold + 4 ms gap) so remote taps behave exactly like on-screen taps.
// Runs on its own serial queue; OPDTouchBridge dispatches Feature-Report writes
// to _hidIoQueue internally (thread-safe from any queue).

import Foundation
import AppKit

public final class OPDRemoteInjector {
    private let bridge: OPDTouchBridge
    private let queue = DispatchQueue(label: "com.opd.remote.injector")

    public init(bridge: OPDTouchBridge) {
        self.bridge = bridge
    }

    public func execute(_ plans: [OPDRemoteInjectionPlan]) {
        guard !plans.isEmpty else { return }
        queue.async { self.run(plans) }
    }

    private func run(_ plans: [OPDRemoteInjectionPlan]) {
        for plan in plans {
            switch plan {
            case .typeText(let text): typeText(text)
            case .keyPress(let mods, let usage): tap(mods: mods, usage: usage)
            case .clearAll: _ = bridge.clearAllKeys()
            }
        }
    }

    private func typeText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        tap(mods: 0x08, usage: 0x19) // Cmd+V
    }

    private func tap(mods: UInt8, usage: UInt8) {
        sendKeyState(mods: mods, keys: [usage])
        Thread.sleep(forTimeInterval: 0.006) // hold (drainNextQuickTap: 6 ms)
        _ = bridge.clearAllKeys()
        Thread.sleep(forTimeInterval: 0.004) // gap  (drainNextQuickTap: 4 ms)
    }

    private func sendKeyState(mods: UInt8, keys: [UInt8]) {
        keys.withUnsafeBufferPointer { ptr in
            _ = bridge.sendKeyStateMods(mods, keys: ptr.baseAddress, count: UInt32(ptr.count))
        }
    }
}