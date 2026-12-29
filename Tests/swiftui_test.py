#!/usr/bin/env python3
"""The background Mac tools on a SwiftUI window. No Claude.   BCU=path"""
import json, os, subprocess, sys, tempfile, time
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); bcu = os.environ.get("BCU", f"{root}/.build/release/bcu"); d = tempfile.mkdtemp(prefix="bcus"); env = {**os.environ, "BCU_SOCKET": f"{d}/e.sock"}; keep = sys.argv[1] if len(sys.argv) > 1 else None
subprocess.run([f"{root}/Tests/build.sh", f"{root}/Tests/target/swiftui.swift", f"{d}/S"], check=True)
eng = subprocess.Popen([bcu, "engine"], env=env); time.sleep(1.5); s = subprocess.Popen([bcu, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env); good = []
def scene(name, want, *calls):
    log = f"{d}/{len(good)}"; open(log, "w").close(); w = subprocess.Popen([f"{d}/S", log], stderr=subprocess.DEVNULL); time.sleep(1.2); out = ""; T = []
    def go(t, **a):
        t0 = time.time(); s.stdin.write(json.dumps(dict(jsonrpc="2.0", id=1, method="tools/call", params=dict(name=t, arguments=dict(app=str(w.pid), **a)))) + "\n"); s.stdin.flush(); o = json.loads(s.stdout.readline()); T.append(time.time() - t0); return "\n".join(x.get("text", "") for x in o["result"]["content"])
    go("app_look", **({"save_to": keep} if keep and not good else {}))
    for c in calls: out += go("app_do", steps=c) + "\n"
    time.sleep(.5); L = open(log).read().split("\n"); w.kill(); ok = (want in L) if isinstance(want, str) else want(L, out); good.append(ok); print("PASS" if ok else "FAIL", name, [f"{t:.2f}" for t in T], "" if ok else (L[-5:], out[:420]))
K = lambda x, **a: {"do": "click", "target": x, **a}
try:
    scene("text field filled", "name ธนา", [{"do": "fill", "target": "ชื่อ", "text": "ธนา"}])
    scene("text typed after a click", "name abc", [K("ชื่อ"), {"do": "type", "text": "abc"}])
    scene("text editor filled", "note ใหม่", [{"do": "fill", "target": "โน้ต", "text": "ใหม่"}])
    scene("switch", "toggle true", [K("แจ้งเตือน")])
    scene("drop-down", "size ใหญ่", [K("ขนาด"), K("ใหญ่")])
    scene("segments", "kind ค", [K("ค")])
    scene("slider filled", "volume 70", [{"do": "fill", "target": "ความดัง", "text": "70"}])
    scene("disclosure, then its button", "cache", [K("ขั้นสูง"), K("ล้างแคช")])
    scene("sheet, then its button", "sheet done", [K("เปิดชีต")], [K("เสร็จ")])
    scene("alert answered", lambda L, o: "yes" in L and "no" not in L, [K("เตือน")], [K("ใช่")])
    scene("menu button", "export", [K("เพิ่มเติม"), K("ส่งออก")])
    scene("text that is tapped", "tapped", [K("แตะข้อความนี้")])
    scene("list row in view", "add ผลไม้ 3", [K("ใส่ ผลไม้ 3")])
    scene("list row far below", "add ผลไม้ 66", [K("ใส่ ผลไม้ 66")])
    scene("search, then the row", "add ผลไม้ 66", [{"do": "fill", "target": "ค้นหา", "text": "66"}, K("ใส่ ผลไม้ 66")])
    scene("right click on a row, by name", "pin ผลไม้ 2", [{"do": "right_click", "target": "ผลไม้ 2"}], [K("ปักหมุด")])
    scene("a long list scrolls", lambda L, o: "went by unseen" in o and ("Changed" in o or "Now (" in o), [{"do": "scroll", "x": 560, "y": 300, "dy": 900}])
    scene("a row that does not exist is reported", lambda L, o: "no control" in o, [K("ใส่ ผลไม้ 99")])
    scene("part of a name does not press some far row", lambda L, o: "no control" in o and not any(x.startswith("add") for x in L), [K("ลไม้ 70")])
    scene("waiting for something does not scroll the list", lambda L, o: "ผลไม้" not in o and "Changed: x 3" not in o, [{"do": "wait", "target": "ไม่มีจริง", "ms": 900}])
finally: s.stdin.close(); eng.terminate(); eng.wait(5)
print(f"{sum(good)}/{len(good)} passed")
