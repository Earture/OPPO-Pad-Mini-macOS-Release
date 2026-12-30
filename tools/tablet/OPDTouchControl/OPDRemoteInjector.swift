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

    /// M10: bounded backlog cap (see `execute`).
    public static let maxQueuedPlans = 64
    private var queuedPlans = 0
    private var droppedBatches = 0

    public init(bridge: OPDTouchBridge) {
        self.bridge = bridge
    }

public func execute(_ plans: [OPDRemoteInjectionPlan]) {
        guard !plans.isEmpty else { return }
        queue.async {
            // M10 (audit item 3): bounded backlog. Remote typing is best-effort
            // real-time input — when the bridge is slow, dropping the incoming
            // batch beats building an unbounded backlog that types stale text
            // seconds later (the page keeps its own serial queue, M12).
            guard self.queuedPlans + plans.count <= Self.maxQueuedPlans else {
                self.droppedBatches += 1
                opdKbdPerfLog("[remote-inject] drop queued=\(self.queuedPlans) incoming=\(plans.count) droppedTotal=\(self.droppedBatches)")
                return
            }
            self.queuedPlans += plans.count
            self.run(plans)
            self.queuedPlans -= plans.count
        }
    }

    /// M10: block until everything already queued has been injected — the store
    /// shutdown path drains the server's `.clear` release before the HID bridge
    /// goes down.
    public func drain() {
        queue.sync {}
    }

    private func run(_ plans: [OPDRemoteInjectionPlan]) {
        // M14 (audit item 6): remote typing must not clobber the tablet's
        // clipboard. Snapshot it once per batch; after the last text write,
        // restore it only when nobody wrote the pasteboard in between
        // (changeCount guard — a newer user copy wins).
        let pb = NSPasteboard.general
        let snapshot = OPDClipboardPolicy.snapshot(
            types: (pb.types ?? []).map(\.rawValue),
            dataFor: { t in pb.data(forType: NSPasteboard.PasteboardType(t)) })
        var ourWriteCount = 0
        for plan in plans {
            switch plan {
            case .typeText(let text): ourWriteCount = typeText(text)
            case .keyPress(let mods, let usage): tap(mods: mods, usage: usage)
            case .clearAll: _ = bridge.clearAllKeys()
            }
        }
        if OPDClipboardPolicy.shouldRestore(ourWriteCount: ourWriteCount, afterCount: pb.changeCount) {
            // M16: the paste already settled inside typeText (see
            // OPDClipboardPolicy.pasteSettleDelay) — restore straight away.
            restore(snapshot, into: pb)
        }
    }

    /// M14: returns the pasteboard changeCount right after the typed-text write
    /// (0 = write failed); the batch-level restore guards on it. The Cmd+V tap is
    /// consumed asynchronously by the target app — settle here (inside typeText)
    /// so the next key tap, the next chunk's overwrite, and the end-of-batch
    /// restore all wait for the paste to land (M16 live acceptance).
    private func typeText(_ text: String) -> Int {
        let pb = NSPasteboard.general
        pb.clearContents()
        guard pb.setString(text, forType: .string) else { return 0 }
        tap(mods: 0x08, usage: 0x19) // Cmd+V
        Thread.sleep(forTimeInterval: OPDClipboardPolicy.pasteSettleDelay)
        return pb.changeCount
    }

    /// M14: put the captured clipboard back (empty snapshot = clear, restoring
    /// the original empty state after typing into an empty clipboard).
    private func restore(_ snapshot: OPDClipboardSnapshot, into pb: NSPasteboard) {
        pb.clearContents()
        for (typeName, data) in snapshot.entries {
            pb.setData(data, forType: NSPasteboard.PasteboardType(typeName))
        }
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