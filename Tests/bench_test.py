#!/usr/bin/env python3
"""The faults found in the real-work test of 27 Dec, on a copy of its test app: fields kept between calls, late results, drawn lists, right-click menus. No Claude.   BCU=path"""
import re, json, os, subprocess, tempfile, time, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); bcu = os.environ.get("BCU", f"{root}/.build/release/bcu"); d = tempfile.mkdtemp(prefix="bcud"); env = {**os.environ, "BCU_SOCKET": f"{d}/e.sock"}
subprocess.run([f"{root}/Tests/build.sh", f"{root}/Tests/target/bench.swift", f"{d}/Bench"], check=True)
eng = subprocess.Popen([bcu, "engine"], env=env); time.sleep(1.2); s = subprocess.Popen([bcu, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env); good = []
front = lambda: subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout
def scene(name, check, *calls, look=("Beta",), clock=False):
    log = f"{d}/{len(good)}"; open(log, "w").close(); w = subprocess.Popen([f"{d}/Bench", log] + ["clock"] * clock, stderr=subprocess.DEVNULL); time.sleep(.9); O = []; was = front()
    def go(t, **a):
        t0 = time.time(); s.stdin.write(json.dumps(dict(jsonrpc="2.0", id=1, method="tools/call", params=dict(name=t, arguments=dict(app=str(w.pid), **a)))) + "\n"); s.stdin.flush(); r = json.loads(s.stdout.readline())["result"]
        O.append(dict(s=time.time() - t0, text="\n".join(c.get("text", "") for c in r["content"]), pics=sum(c["type"] == "image" for c in r["content"]), err=r.get("isError")))
    for n in look: go("app_look", window=n)
    looks = [f"{o['s']:.2f}" for o in O]; O.clear()
    for c in calls: c = c(O) if callable(c) else c; go("app_do", **(c if isinstance(c, dict) else dict(steps=c)))
    time.sleep(.5); L = [l.split(" ", 1)[1].strip() for l in open(log)][1:]; w.kill()
    try: ok = bool(check([x for x in L if not x.startswith("main")], O))
    except Exception as x: ok = False; O.append(repr(x))
    if front() != was: print("  (front app changed during this)", was, front())
    good.append(ok); print("PASS" if ok else "FAIL", name, "looks", looks, "calls", [f"{o['s']:.2f}" for o in O if isinstance(o, dict)], "" if ok else (L[-8:], O)); sys.stdout.flush()
K = lambda t, **k: dict(do="click", target=t, **k); T = lambda t: dict(do="type", text=t); R = dict(do="key", text="Return"); W = lambda n, *st, **k: dict(window=n, steps=list(st), **k)
try:
    scene("a pop-up field keeps the keys in the next call", lambda L, O: "Beta find=abc" in L and not any("name=" in x or "text=" in x for x in L), W("Beta", K("Popover")), W("Beta", T("abc"), R))
    scene("the same with nothing named", lambda L, O: any(x.endswith("find=abc") for x in L), dict(steps=[K("Popover")]), dict(steps=[T("abc"), R]))
    scene("words go to the window that was named, not to the one last used", lambda L, O: L == ["Beta name=one", "Gamma name=", "Gamma name=two"], W("Beta", dict(do="fill", target="Name", text="one")), W("Gamma", dict(do="fill", target="Name", text="")), W("Beta", dict(do="click", x=300, y=94)), W("Gamma", dict(do="click", x=300, y=94)), W("Gamma", T("two")), look=("Beta", "Gamma"))
    scene("a drawn list scrolls by what was asked", lambda L, O: "Beta draw scroll to 200" in L and L[-1].endswith("to 100") and "NOTE nothing" not in O[0]["text"], W("Beta", dict(do="scroll", x=600, y=450, dy=200)), W("Beta", dict(do="scroll", x=600, y=450, dy=-100)))
    scene("a wait does not end before a late result", lambda L, O: "FAILED" not in O[0]["text"] and "FAILED" not in O[1]["text"], W("Beta", K("Late"), dict(do="wait", ms=3000), dict(do="check", text="late result ready", ms=0)), W("Beta", K("Stages"), dict(do="wait", ms=1800), dict(do="check", text="stage two done", ms=0)))
    scene("a right-click menu is used by name in the next call", lambda L, O: "Beta chose Colour box" in L, W("Beta", dict(do="right_click", x=600, y=450)), W("Beta", K("Colour box")))
    scene("a part of a word is not taken for the word", lambda L, O: "NOTE only as a part" in O[0]["text"] and "NOTE" not in O[1]["text"].split("Bench")[0], W("Beta", dict(do="check", text="Pop", ms=300)), W("Beta", dict(do="check", text="Popover")))
    scene("words are checked after the change, not before", lambda L, O: "FAILED" in O[1]["text"], W("Beta", K("Press me")), W("Beta", K("Press me"), dict(do="check", text="pressed 1", ms=0)))
    scene("a drawn row is clicked by the words on it", lambda L, O: any("draw down" in x for x in L) and "found by its words" in O[0]["text"], W("Beta", K("Drawn 5")))
    scene("one of several windows that fit is chosen by its number", lambda L, O: "3 windows fit" in O[0]["text"] and "Gamma button Press me" in L, W("a", dict(do="check", text="Name")), lambda O: W(re.findall(r"#\d+", O[0]["text"].split("one of:")[1])[-1], K("Press me")), lambda O: W("Gamma", K("Press me")))
    scene("many key presses, and a word when there are too many", lambda L, O: "x 175" in O[0]["text"] and "NOTE" not in O[0]["text"].split("Bench")[0] and "NOTE not 300" in O[1]["text"], W("Beta", dict(do="key", text="Down", times=175)), W("Beta", dict(do="key", text="Down", times=300)))
    k = 760 / 880; D = lambda L: [x.split(" clicks")[0] for x in L if "draw down" in x]
    scene("places stay true while a pop-up reaches past the edge", lambda L, O: len(D(L)) == 2 and max(abs(int(a) - int(b)) for a, b in zip(D(L)[0].split()[-1].split(","), D(L)[1].split()[-1].split(","))) <= 2, W("Beta", dict(do="click", x=600, y=450)), W("Beta", dict(do="menu", text="File > Side"), picture="full"), W("Beta", dict(do="click", x=round(600 * k), y=round(450 * k))))
finally: s.stdin.close(); eng.terminate(); eng.wait(5)
print(f"{sum(good)}/{len(good)} passed")
