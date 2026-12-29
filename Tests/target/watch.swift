// Counts mouse events on the real screen that carry this project's mark. There should be none during background work.
import AppKit
nonisolated(unsafe) var ours = 0, all = 0
let mask: CGEventMask = [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel].reduce(0) { $0 | (1 << $1.rawValue) }
let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, _, e, _ in all += 1; if e.getIntegerValueField(.eventSourceUserData) == 0x42435531 { ours += 1 }; return Unmanaged.passUnretained(e) }, userInfo: nil)
guard let tap else { print("no tap ours=0"); exit(0) }
CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
signal(SIGTERM, SIG_IGN)
let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main); s.setEventHandler { print("person=\(all - ours) ours=\(ours)"); fflush(stdout); exit(0) }; s.resume()
CFRunLoopRun()
