// SPDX-License-Identifier: BSD-2-Clause-Patent
// L1 Real-Source Swift Unit Test for tools/tablet/OPDTouchControl/OPDRemoteProto.swift.
// Compiles the production protocol source directly (zero copied-code tests).
//
// Independent authority for expected vectors:
//   - USB HID Usage Tables v1.22 (usb.org), Keyboard/Keypad page (0x07):
//     a=0x04, d=0x07, z=0x1D, 1=0x1E, 0=0x27, enter=0x28, escape=0x29,
//     backspace=0x2A, tab=0x2B, space=0x2C, home=0x4A, pageUp=0x4B,
//     forwardDelete=0x4C, end=0x4D, pageDown=0x4E,
//     rightArrow=0x4F, leftArrow=0x50, downArrow=0x51, upArrow=0x52.
//   - board/opd2515/package/Opd2515KbdProto.h:67-70: kModLCtrl=1<<0, kModLShift=1<<1,
//     kModLOpt=1<<2, kModLCmd=1<<3.
//
// Note: OPDRemoteProto's usage table mirrors OPDHidKey (Keyboard/OPDKeyboardLayout.swift:154+);
// parity is enforced by the HID-spec vectors below plus review (OPDKeyboardLayout drags an
// AppKit/AX dependency chain too heavy for a host unit test).

import Foundation

private var failures = 0
private var assertions = 0

private func check(_ cond: Bool, _ msg: String, file: String = #file, line: Int = #line) {
    assertions += 1
    if !cond {
        fputs("FAIL [\(file):\(line)] \(msg)\n", stderr)
        failures += 1
    }
}

private func data(_ json: String) -> Data { Data(json.utf8) }

// MARK: - Usage mapping vs independent authorities

private func testUsageMappingAgainstHIDSpec() {
    // USB HID Usage Tables v1.22, Keyboard/Keypad page (0x07).
    let spec: [(String, UInt8)] = [
        ("a", 0x04), ("d", 0x07), ("z", 0x1D),
        ("1", 0x1E), ("2", 0x1F), ("0", 0x27),
        ("enter", 0x28), ("escape", 0x29), ("backspace", 0x2A), ("tab", 0x2B), ("space", 0x2C),
        ("home", 0x4A), ("pageUp", 0x4B), ("forwardDelete", 0x4C), ("end", 0x4D), ("pageDown", 0x4E),
        ("rightArrow", 0x4F), ("leftArrow", 0x50), ("downArrow", 0x51), ("upArrow", 0x52),
    ]
    for (name, expected) in spec {
        check(OPDRemoteProto.usageToHIDCode(name) == expected,
              "usage \(name) must equal HID spec 0x\(String(expected, radix: 16))")
    }
    check(OPDRemoteProto.usageToHIDCode("zzz") == nil, "unknown usage fails closed")
}

private func testModifierBits() {
    // Opd2515KbdProto.h:67-70 (left-side modifiers).
    check(OPDRemoteProto.modifierBits(["cmd"]) == 0x08, "cmd = kModLCmd 0x08")
    check(OPDRemoteProto.modifierBits(["shift"]) == 0x02, "shift = kModLShift 0x02")
    check(OPDRemoteProto.modifierBits(["opt"]) == 0x04, "opt = kModLOpt 0x04")
    check(OPDRemoteProto.modifierBits(["ctrl"]) == 0x01, "ctrl = kModLCtrl 0x01")
    check(OPDRemoteProto.modifierBits(["cmd", "shift"]) == 0x0A, "cmd+shift = 0x0A")
    check(OPDRemoteProto.modifierBits([]) == 0, "empty mods = 0")
    check(OPDRemoteProto.modifierBits(["fn"]) == nil, "unknown modifier fails closed")
}

private func testPinValidation() {
    check(OPDRemoteProto.validatePin("1234"), "4-digit pin valid")
    check(OPDRemoteProto.validatePin("123456"), "6-digit pin valid")
    check(!OPDRemoteProto.validatePin("123"), "3-digit pin invalid")
    check(!OPDRemoteProto.validatePin("1234567"), "7-digit pin invalid")
    check(!OPDRemoteProto.validatePin("abcd"), "non-digit pin invalid")
    check(!OPDRemoteProto.validatePin(""), "empty pin invalid")
}

// MARK: - Decode (single-event envelope)

private func testDecodeSingleEvent() {
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"text","text":"hi"}"#))
            == .success([.text("hi")]), "text event")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"key","usage":"enter"}"#))
            == .success([.key("enter")]), "key event")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"combo","mods":["cmd"],"usage":"c"}"#))
            == .success([.combo(["cmd"], "c")]), "combo event")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"combo","mods":[],"usage":"c"}"#))
            == .success([.combo([], "c")]), "combo with empty mods")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"clear"}"#))
            == .success([.clear]), "clear event")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"hello","pageVersion":3}"#))
            == .success([.hello(pageVersion: 3)]), "hello event")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"ping"}"#))
            == .success([.ping]), "ping event")
    // CJK round-trip: final text must survive byte-exact (no key-code round trip).
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"text","text":"你好，世界 🎉"}"#))
            == .success([.text("你好，世界 🎉")]), "CJK preserved")
}

private func testDecodeErrors() {
    check(OPDRemoteProto.decode(data("{")) == .failure(.badJSON), "bad json")
    check(OPDRemoteProto.decode(data(#"{"v":2,"pin":"1234","type":"clear"}"#))
            == .failure(.unsupportedVersion(2)), "v=2 fail-closed")
    check(OPDRemoteProto.decode(data(#"{"pin":"1234","type":"clear"}"#))
            == .failure(.badVersion), "missing version fail-closed")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"123","type":"clear"}"#))
            == .failure(.badPin), "bad pin")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234"}"#))
            == .failure(.badEnvelope), "missing type")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"text"}"#))
            == .failure(.badEnvelope), "text without payload")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"foo"}"#))
            == .failure(.unknownType("foo")), "unknown type")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"key","usage":"fn"}"#))
            == .failure(.unknownUsage("fn")), "unknown usage in key event")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"combo","mods":["fn"],"usage":"c"}"#))
            == .failure(.unknownModifier("fn")), "unknown modifier in combo")
    let over = String(repeating: "x", count: 4097)
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"text","text":"\#(over)"}"#))
            == .failure(.oversizeText(4097)), "4097-byte text rejected")
    let ok = String(repeating: "x", count: 4096)
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"text","text":"\#(ok)"}"#))
            == .success([.text(ok)]), "4096-byte text accepted")
}

// MARK: - Decode (batch envelope)

private func testDecodeBatch() {
    let json = #"{"v":1,"pin":"1234","events":[{"type":"text","text":"a"},{"type":"key","usage":"enter"},{"type":"clear"}]}"#
    check(OPDRemoteProto.decode(data(json))
            == .success([.text("a"), .key("enter"), .clear]), "batch decodes in order")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","events":[]}"#))
            == .success([]), "empty batch ok")
    let pingEvent = #"{"type":"ping"}"#
    let many = #"{"v":1,"pin":"1234","events":["# + Array(repeating: pingEvent, count: 65).joined(separator: ",") + #"]}"#
    check(OPDRemoteProto.decode(data(many)) == .failure(.tooManyEvents(65)), "65 events rejected")
    let manyOk = #"{"v":1,"pin":"1234","events":["# + Array(repeating: pingEvent, count: 64).joined(separator: ",") + #"]}"#
    check(OPDRemoteProto.decode(data(manyOk)) == .success(Array(repeating: OPDRemoteEvent.ping, count: 64)), "64 events ok")
}

// MARK: - Phone ⇄ tablet mode toggle (local event)

private func testLocalToggle() {
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"local","active":false}"#))
            == .success([.local(active: false)]), "local:false hands the keyboard back to the tablet")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"local","active":true}"#))
            == .success([.local(active: true)]), "local:true re-arms phone typing")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"local"}"#))
            == .failure(.badEnvelope), "local without active fails closed")
    check(OPDRemoteProto.decode(data(#"{"v":1,"pin":"1234","type":"local","active":"yes"}"#))
            == .failure(.badEnvelope), "local with non-bool active fails closed")
}

// MARK: - Host stub for the server perf log
// (OPDRemoteServer.swift calls opdKbdPerfLog, defined on-device in
// OPDKeyboardPanel.swift; the host test compiles the server source without it.)
func opdKbdPerfLog(_ msg: String) {}

// MARK: - Settings port field formatting (spec vector)

private func testPortFormatting() {
    // The settings Port field binds an Int through SwiftUI `.number`, which
    // applies locale thousands grouping (en_US: 8765 → "8,765" — the reported
    // bug). The field must opt out with `.grouping(.never)` so the port reads
    // exactly as typed.
    check(IntegerFormatStyle<Int>.number.grouping(.never).format(8765) == "8765",
          "grouping(.never) renders the port without thousands separators")
}

// MARK: - mDNS URL port rendering (no locale grouping)

private func testMdnsURL() {
    // The settings mDNS line embedded `\(store.remotePort)` inside a Text literal;
    // LocalizedStringKey/localized interpolation groups integers (host probe,
    // macOS 26 SDK: `String(localized: "…:\(8765)/")` → `…:8,765/`), rendering
    // the port with a thousands separator and corrupting the URL (user-reported
    // 2026-12-30, after the M4 TextField fix). The plain-interpolation seam must
    // keep the port exact.
    check(OPDRemoteServer.mdnsURL(port: 8765) == "http://OPPO-Pad-Mini.local:8765/",
          "mDNS URL carries the port ungrouped")
    check(!OPDRemoteServer.mdnsURL(port: 8765).contains(","),
          "mDNS URL has no thousands separator")
}

// MARK: - /status focus token (phone buffer clear on field switch)

private func testStatusFocus() {
    // The phone page clears its buffer when the tablet switches input field:
    // /status carries the focus token. Red→Green: pre-M7 JSON had no `focus`.
    let data = OPDRemoteServer.statusJSON(ownerID: nil, ownerName: "", pageVersion: nil,
                                          manualAccept: false, accepted: false,
                                          localMode: false, tabletID: "29c7",
                                          focusToken: "501:7")
    let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    check(obj?["focus"] as? String == "501:7", "status JSON carries the focus token")
    check(obj?["tablet"] as? String == "29c7", "status JSON keeps the tablet bit")
    check(obj?["you"] is NSNull, "no owner → you stays null")
    let empty = OPDRemoteServer.statusJSON(ownerID: nil, ownerName: "", pageVersion: nil,
                                           manualAccept: false, accepted: false,
                                           localMode: false, tabletID: "29c7",
                                           focusToken: "")
    let obj2 = (try? JSONSerialization.jsonObject(with: empty)) as? [String: Any]
    check(obj2?["focus"] as? String == "", "empty token stays an empty string (page baseline)")
}

// MARK: - M18 long-poll /status (waiter table + held flag)

private func testStatusWaiters() {
    // Persistent keys: ObjectIdentifier does not retain its object, so the
    // test holds the key instances for the function's lifetime.
    final class Key {}
    let kA = Key(), kB = Key(), kC = Key(), kD = Key(), kE = Key()
    let kF = Key(), kG = Key(), kX = Key()
    // arm ×2 → fire: both handlers fire exactly once, table empties.
    var w = OPDStatusWaiters()
    var firedA = 0, firedB = 0
    w.arm(ObjectIdentifier(kA)) { firedA += 1 }
    w.arm(ObjectIdentifier(kB)) { firedB += 1 }
    check(w.count == 2, "two armed waiters")
    w.fire()
    check(firedA == 1 && firedB == 1, "fire drains every armed waiter exactly once")
    check(w.count == 0, "fire empties the table")

    // dismiss before fire: never called.
    var w2 = OPDStatusWaiters()
    var firedC = 0
    w2.arm(ObjectIdentifier(kC)) { firedC += 1 }
    w2.dismiss(ObjectIdentifier(kC))
    w2.fire()
    check(firedC == 0 && w2.count == 0, "dismissed waiter never fires")

    // fireOne: only the targeted waiter, only while armed.
    var w3 = OPDStatusWaiters()
    var firedD = 0, firedE = 0
    w3.arm(ObjectIdentifier(kD)) { firedD += 1 }
    w3.arm(ObjectIdentifier(kE)) { firedE += 1 }
    w3.fireOne(ObjectIdentifier(kD))
    check(firedD == 1 && firedE == 0 && w3.count == 1, "fireOne answers only the targeted waiter")
    w3.fireOne(ObjectIdentifier(kD))
    check(firedD == 1, "fireOne on an already-fired id is a no-op")
    w3.fireOne(ObjectIdentifier(kX))
    check(firedD == 1 && w3.count == 1, "fireOne on an unknown id is a no-op")

    // clear: everything drops without firing.
    var w4 = OPDStatusWaiters()
    var firedF = 0
    w4.arm(ObjectIdentifier(kF)) { firedF += 1 }
    w4.clear()
    w4.fire()
    check(firedF == 0 && w4.count == 0, "clear drops waiters without firing")

    // re-arm the same id: replaces the previous handler.
    var w5 = OPDStatusWaiters()
    var firedG = 0, firedH = 0
    w5.arm(ObjectIdentifier(kG)) { firedG += 1 }
    w5.arm(ObjectIdentifier(kG)) { firedH += 1 }
    check(w5.count == 1, "re-arm replaces the entry")
    w5.fire()
    check(firedG == 0 && firedH == 1, "re-armed id fires the new handler only")
}

private func testStatusHeldFlag() {
    // M18: `held` rides /status so the page knows the response was a held
    // long-poll answer (re-arm now) vs an instant one (1 s backoff).
    let held = OPDRemoteServer.statusJSON(ownerID: nil, ownerName: "", pageVersion: nil,
                                          manualAccept: false, accepted: false,
                                          localMode: false, tabletID: "29c7",
                                          focusToken: "501:7", held: true)
    let plain = OPDRemoteServer.statusJSON(ownerID: nil, ownerName: "", pageVersion: nil,
                                           manualAccept: false, accepted: false,
                                           localMode: false, tabletID: "29c7",
                                           focusToken: "501:7")
    let heldObj = (try? JSONSerialization.jsonObject(with: held)) as? [String: Any]
    let plainObj = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any]
    check(heldObj?["held"] as? Bool == true, "held=true rides the JSON (long-poll answer)")
    check(plainObj?["held"] as? Bool == false, "default held=false rides the JSON (instant answer)")
    check(heldObj?["focus"] as? String == "501:7", "held response keeps the focus token")
}

// MARK: - Phone URL reachability (link-local exclusion, RFC 3927)

private func testPhoneURLReachability() {
    // The settings "open on the phone" list showed the USB-C link-local address
    // (169.254.51.10) as a phone URL — a phone on the Wi-Fi segment cannot route
    // to 169.254/16 (RFC 3927 link-local). It must be excluded; LAN and hotspot
    // addresses render verbatim.
    check(OPDRemoteServer.phoneURL(ip: "169.254.51.10", port: 8765) == nil,
          "link-local (USB-C Mac link) is not phone-reachable")
    check(OPDRemoteServer.phoneURL(ip: "192.168.1.242", port: 8765) == "http://192.168.1.242:8765/",
          "LAN IPv4 renders as the phone URL verbatim")
    check(OPDRemoteServer.phoneURL(ip: "172.20.10.2", port: 8765) == "http://172.20.10.2:8765/",
          "hotspot private range stays listed")
}

// MARK: - Injection plans

private func testInjectionPlans() {
    let plans = OPDRemoteProto.injectionPlans(for: [
        .text("hi"), .key("enter"), .combo(["cmd"], "c"), .clear,
    ])
    check(plans == [
        .typeText("hi"),
        .keyPress(mods: 0, usage: 0x28),
        .keyPress(mods: 0x08, usage: 0x06),
        .clearAll,
    ], "plans preserve order and codes")
    check(OPDRemoteProto.injectionPlans(for: [.hello(pageVersion: 3), .ping]) == [], "hello/ping produce no plans")
    check(OPDRemoteProto.injectionPlans(for: [.local(active: false), .local(active: true)]) == [],
          "local toggle is a control event — no injection plans")
}

// MARK: - HTTP framing (M9, audit item 2 — same-source compile of OPDRemoteServer.swift)

private func testFraming() {
    func head(_ method: String, _ path: String, cl: String?) -> Data {
        var s = "\(method) \(path) HTTP/1.1\r\nHost: x\r\n"
        if let cl { s += "Content-Length: \(cl)\r\n" }
        return Data((s + "\r\n").utf8)
    }
    // Complete GET (no body): the head marker alone completes it.
    if case .complete(let r) = OPDRemoteServer.parseRequest(head("GET", "/status", cl: nil)) {
        check(r.method == "GET" && r.path == "/status" && r.body.isEmpty, "complete GET parses")
    } else { check(false, "complete GET parses") }

    // Complete POST with an exact body.
    let body = Data("{\"v\":1}".utf8)
    var post = head("POST", "/event", cl: "\(body.count)")
    post.append(body)
    if case .complete(let r) = OPDRemoteServer.parseRequest(post) {
        check(r.body == body, "complete POST body matches Content-Length")
    } else { check(false, "complete POST body matches Content-Length") }

    // Partial POST: incomplete (keep reading), never a partial-body route.
    var short = head("POST", "/event", cl: "10")
    short.append(Data("abc".utf8))
    if case .incomplete = OPDRemoteServer.parseRequest(short) {
        check(true, "partial POST is incomplete")
    } else { check(false, "partial POST is incomplete") }

    // RED→Green: Content-Length near Int64.max must NOT overflow-trap (pre-M9
    // `headerEnd.upperBound + contentLength` trapped SIGTRAP before the PIN check).
    if case .failure(let e) = OPDRemoteServer.parseRequest(head("POST", "/event", cl: "9223372036854775807")) {
        check(e == .bodyTooLarge, "Int64.max Content-Length rejects, no trap")
    } else { check(false, "Int64.max Content-Length rejects, no trap") }

    // Negative / non-numeric / duplicate Content-Length all fail closed.
    if case .failure(let e) = OPDRemoteServer.parseRequest(head("POST", "/event", cl: "-5")) {
        check(e == .badContentLength, "negative Content-Length rejects")
    } else { check(false, "negative Content-Length rejects") }
    if case .failure(let e) = OPDRemoteServer.parseRequest(head("POST", "/event", cl: "abc")) {
        check(e == .badContentLength, "non-numeric Content-Length rejects")
    } else { check(false, "non-numeric Content-Length rejects") }
    let dup = Data("POST /event HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 5\r\n\r\nhello".utf8)
    if case .failure(let e) = OPDRemoteServer.parseRequest(dup) {
        check(e == .conflictingContentLength, "duplicate Content-Length rejects")
    } else { check(false, "duplicate Content-Length rejects") }

    // Body over cap rejects before any arithmetic; head over cap (no marker) too.
    if case .failure(let e) = OPDRemoteServer.parseRequest(head("POST", "/event", cl: "\(OPDRemoteServer.bodyCap + 1)")) {
        check(e == .bodyTooLarge, "over-cap Content-Length rejects")
    } else { check(false, "over-cap Content-Length rejects") }
    if case .failure(let e) = OPDRemoteServer.parseRequest(Data(repeating: 0x41, count: OPDRemoteServer.headCap + 1)) {
        check(e == .headTooLarge, "over-cap head rejects")
    } else { check(false, "over-cap head rejects") }

    // Malformed request line (fewer than 2 parts) rejects.
    if case .failure(let e) = OPDRemoteServer.parseRequest(Data("HTTP/1.1\r\n\r\n".utf8)) {
        check(e == .badMethod, "malformed request line rejects")
    } else { check(false, "malformed request line rejects") }
}

// MARK: - Lifecycle (M10, audit item 3 — same-source compile, internal seams)

private func testLifecycleStop() {
    let s = OPDRemoteServer()
    var clears = 0
    var activeOn = false
    s.onEvents = { events in for e in events { if case .clear = e { clears += 1 } }; return true }
    s.onActiveChanged = { activeOn = $0 }

    s.seedOwnerLocked(owner: "abc", name: "Phone")
    check(s.status.connected, "owner connected after seed")
    s.stop()
    check(clears == 1, "stop releases the owner with exactly one .clear")
    check(!s.status.connected, "owner released after stop")
    check(!activeOn, "active flag released after stop")
    s.stop()
    check(clears == 1, "second stop is idempotent — no duplicate .clear")
    check(!s.isRunning, "server not running after stop")
}

private func testLifecycleGeneration() {
    let s = OPDRemoteServer()
    s.port = 38765
    s.start()
    // isRunning/currentGeneration hop through the server queue (queue.sync), so
    // they observe the queued startLocked after the port write — FIFO, no polling.
    check(s.isRunning, "listener running after start")
    let g1 = s.currentGeneration
    s.stop()
    check(!s.isRunning, "listener stopped")
    check(s.currentGeneration > g1, "stop bumps the generation")
    s.port = 38766 // fresh port: the cancelled listener's bind may still be draining
    s.start()
    check(s.isRunning, "hot restart after stop")
    let g2 = s.currentGeneration
    check(g2 > g1, "restart arms a newer generation")

    // RED→GREEN: a stale-generation teardown callback (pre-M10 this nil'd the
    // NEW listener and cleared `running`, killing the restarted server) must be
    // dropped…
    s.applyListenerState(g1, .cancelled)
    check(s.isRunning, "stale-generation teardown does not clobber the restarted listener")
    // …while the current generation's teardown tears it down.
    s.applyListenerState(g2, .cancelled)
    check(!s.isRunning, "current-generation teardown stops the listener")
}

// MARK: - M11 (audit item 1): owner routing + bad-PIN rate limit

private func testOwnerDecision() {
    // No owner: the first authenticated device claims the keyboard (hello or not
    // — nobody gets displaced, so no re-pair ritual is needed).
    check(OPDRemoteServer.ownerDecision(currentOwner: nil, requester: "p1", hasHello: true) == .claim,
          "no owner + hello → claim")
    check(OPDRemoteServer.ownerDecision(currentOwner: nil, requester: "p1", hasHello: false) == .claim,
          "no owner without hello → claim (nothing to displace)")
    // Same session: keeps typing (hello or not — no self-takeover).
    check(OPDRemoteServer.ownerDecision(currentOwner: "p1", requester: "p1", hasHello: false) == .sameOwner,
          "same session, no hello → sameOwner")
    check(OPDRemoteServer.ownerDecision(currentOwner: "p1", requester: "p1", hasHello: true) == .sameOwner,
          "same session re-hello → sameOwner")
    // Different session + explicit hello (re-pair) → takeover.
    check(OPDRemoteServer.ownerDecision(currentOwner: "p1", requester: "p2", hasHello: true) == .takeover,
          "different session + hello → takeover")
    // Different session without hello (stale page state) → 409 owner_taken.
    check(OPDRemoteServer.ownerDecision(currentOwner: "p1", requester: "p2", hasHello: false) == .ownerTaken,
          "different session without hello → ownerTaken (re-pair prompt)")
}

private func testRateLimit() {
    let now = Date()
    let limit = 5
    let window: TimeInterval = 60
    // 4 attempts inside the window → allowed.
    let four = [now, now.addingTimeInterval(-10), now.addingTimeInterval(-20), now.addingTimeInterval(-30)]
    check(!OPDRemoteServer.isThrottled(four, now: now, limit: limit, window: window),
          "4 attempts < limit 5 → allowed")
    // 5 attempts inside the window → throttled.
    let five = four + [now.addingTimeInterval(-40)]
    check(OPDRemoteServer.isThrottled(five, now: now, limit: limit, window: window),
          "5 attempts inside the window → throttled")
    // Attempts older than the window do not count.
    let mixed = [now.addingTimeInterval(-61), now.addingTimeInterval(-70)] + four
    check(!OPDRemoteServer.isThrottled(mixed, now: now, limit: limit, window: window),
          "6 attempts, 2 outside the 60 s window → allowed")
    // Boundary: exactly `window` seconds old is outside the window.
    let boundary = four + [now.addingTimeInterval(-window)]
    check(!OPDRemoteServer.isThrottled(boundary, now: now, limit: limit, window: window),
          "attempt exactly 60 s old is outside the window → allowed")
}

@main
struct RemoteProtoSwiftTestMain {
    static func main() {
        testUsageMappingAgainstHIDSpec()
        testModifierBits()
        testPinValidation()
        testDecodeSingleEvent()
        testDecodeErrors()
        testDecodeBatch()
        testLocalToggle()
        testPortFormatting()
        testMdnsURL()
        testStatusFocus()
        testStatusWaiters()
        testStatusHeldFlag()
        testPhoneURLReachability()
        testInjectionPlans()
        testFraming()
        testLifecycleStop()
        testLifecycleGeneration()
        testOwnerDecision()
        testRateLimit()

        let focusFence = OPDRemoteServer()
        var focusClears = 0
        focusFence.onEvents = { events in
            if events == [.clear] { focusClears += 1 }
            return true
        }
        focusFence.focusToken = "A"
        _ = focusFence.focusToken
        focusFence.focusToken = "B"
        _ = focusFence.focusToken
        check(focusClears == 2, "each changed focus cancels admitted old-field plans")
        focusFence.focusToken = "B"
        _ = focusFence.focusToken
        check(focusClears == 2, "repeating one token does not cancel valid current-field input")
        check(OPDRemoteServer.inputRejection(localMode: false, requestedFocus: "A", currentFocus: "B") == "focus_changed",
              "stale-focus POST cannot inject after the field boundary")
        check(OPDRemoteServer.inputRejection(localMode: true, requestedFocus: "B", currentFocus: "B") == "local_mode",
              "late phone input cannot reclaim sticky tablet mode")
        check(OPDRemoteServer.inputRejection(localMode: false, requestedFocus: "B", currentFocus: "B") == nil,
              "current-field phone input remains admissible")
        let budget = OPDRemoteServer()
        let epoch = Date(timeIntervalSince1970: 100)
        for n in 0..<1000 { _ = budget.validatePINLocked("wrong", owner: "visitor-\(n)", now: epoch) }
        check(budget.badPinBucketCount <= OPDRemoteServer.badPinLimit,
              "untrusted owner churn cannot grow authentication state beyond the attempt budget")
        _ = budget.validatePINLocked("1234", owner: "fresh", now: epoch.addingTimeInterval(61))
        check(budget.badPinBucketCount == 0, "expired failures are reclaimed without revisiting every owner")
        if failures > 0 {
            fputs("\(failures) failure(s)\n", stderr)
            exit(1)
        }
        print("PASS: remote_proto_swift_test (\(assertions) assertions, 19 suites + auth churn: HID-spec usage map + mods + PIN + single-event decode + fail-closed errors + batch + local toggle + port formatting + mDNS URL rendering + status focus token + long-poll waiter table + held flag + phone URL reachability + injection plans + HTTP framing + lifecycle stop + lifecycle generation + owner decision + bad-PIN rate limit GREEN)")
    }
}
