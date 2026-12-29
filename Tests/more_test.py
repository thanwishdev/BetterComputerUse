#!/usr/bin/env python3
"""Situations the other suites lack, for the background Mac tools: right-click menus, lists that load more, dragging, sliders, tabs, the caret. No Claude.   BCU=path"""
import json, os, subprocess, tempfile, time
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); bcu = os.environ.get("BCU", f"{root}/.build/release/bcu"); d = tempfile.mkdtemp(prefix="bcum"); env = {**os.environ, "BCU_SOCKET": f"{d}/e.sock"}
subprocess.run([f"{root}/Tests/build.sh", f"{root}/Tests/target/arena.swift", f"{d}/A"], check=True)
eng = subprocess.Popen([bcu, "engine"], env=env); time.sleep(1.5); s = subprocess.Popen([bcu, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env); good = []
def scene(name, n, check, *calls):
    log = f"{d}/{len(good)}"; open(log, "w").close(); w = subprocess.Popen([f"{d}/A", log, n], stderr=subprocess.DEVNULL); time.sleep(1); out = ""; T = []
    def go(t, **a):
        t0 = time.time(); s.stdin.write(json.dumps(dict(jsonrpc="2.0", id=1, method="tools/call", params=dict(name=t, arguments=dict(app=str(w.pid), **a)))) + "\n"); s.stdin.flush(); o = json.loads(s.stdout.readline()); T.append(time.time() - t0); return "\n".join(x.get("text", "") for x in o["result"]["content"])
    go("app_look")
    for c in calls: out += go("app_do", steps=c) + "\n"
    time.sleep(.6); L = [l.split(" ", 1)[1].strip() for l in open(log)]; w.kill(); ok = check(L, out); good.append(ok); print("PASS" if ok else "FAIL", name, [f"{t:.2f}" for t in T], "" if ok else (L[-4:], out[:500]))
R = dict(do="right_click", x=80, y=119); one = lambda L, o: [x for x in L if x.startswith("chose")] == ["chose report.pdf ทำสำเนา"]
try:
    scene("right-click menu, chosen by position", "context", one, [R], [dict(do="click", x=120, y=154)])
    scene("right-click menu, chosen by name", "context", one, [R], [dict(do="click", target="ทำสำเนา")])
    scene("right-click menu, both in one call", "context", one, [R, dict(do="click", target="ทำสำเนา")])
    scene("right-click menu closed with Escape: nothing chosen", "context", lambda L, o: not any(x.startswith("chose") for x in L), [R], [dict(do="key", text="Escape")])
    scene("click puts the caret where it was", "edit", lambda L, o: any("วันจันทร์XXที่ 4" in x for x in L), [dict(do="click", x=140, y=101), dict(do="type", text="XX")])
    scene("a list that loads more is not called finished", "lazy", lambda L, o: "more rows loaded" in o and "the end)" not in o, [dict(do="scroll", x=330, y=350, dy=450)])
    scene("a list that is finished is called so", "twins", lambda L, o: "the end)" in o, [dict(do="scroll", x=330, y=350, dy=3000)])
    scene("a long scroll says rows went by", "twins", lambda L, o: "went by unseen" in o, [dict(do="scroll", x=330, y=350, dy=800)])
    scene("card dragged", "board", lambda L, o: "moved ซื้อนม 2" in L, [dict(do="drag", x=155, y=154, to_x=735, to_y=230)])
    scene("slider dragged", "sliders", lambda L, o: L[-1] == "sliders 20,70,90", [dict(do="drag", x=419, y=194, to_x=476, to_y=194)])
    scene("tab, then its setting", "tabs", lambda L, o: L[-1] == "options 1111011", [dict(do="click", target="ขั้นสูง"), dict(do="click", target="ส่งข้อมูลการใช้งาน")])
finally: s.stdin.close(); eng.terminate(); eng.wait(5)
print(f"{sum(good)}/{len(good)} passed")
