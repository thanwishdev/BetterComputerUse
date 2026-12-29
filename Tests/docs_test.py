#!/usr/bin/env python3
"""Several documents in one app, all behind others: menus, saving, quitting, small scrolls, waiting. No Claude.   BCU=path"""
import json, os, subprocess, tempfile, time, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); bcu = os.environ.get("BCU", f"{root}/.build/release/bcu"); d = tempfile.mkdtemp(prefix="bcud"); env = {**os.environ, "BCU_SOCKET": f"{d}/e.sock"}
subprocess.run([f"{root}/Tests/build.sh", f"{root}/Tests/target/docs.swift", f"{d}/Docs"], check=True)
eng = subprocess.Popen([bcu, "engine"], env=env); time.sleep(1.2); s = subprocess.Popen([bcu, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env); good = []
front = lambda: subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout
only = os.environ.get("ONLY", "")
def scene(name, check, *calls, look=("alpha", "beta", "gamma"), clock=False, drawn=False, lone=False):
    if only and only not in name: return
    log = f"{d}/{len(good)}"; open(log, "w").close(); w = subprocess.Popen([f"{d}/Docs", log] + ["clock"] * clock + ["drawn"] * drawn + ["lone"] * lone, stderr=subprocess.DEVNULL); time.sleep(.9); O = []; was = front()
    def go(t, **a):
        t0 = time.time(); s.stdin.write(json.dumps(dict(jsonrpc="2.0", id=1, method="tools/call", params=dict(name=t, arguments=dict(app=str(w.pid), **a)))) + "\n"); s.stdin.flush(); r = json.loads(s.stdout.readline())["result"]
        O.append(dict(s=time.time() - t0, text="\n".join(c.get("text", "") for c in r["content"]), pics=sum(c["type"] == "image" for c in r["content"]), err=r.get("isError")))
    for n in look: go("app_look", window=n)
    looks = [f"{o['s']:.2f}" for o in O]; O.clear()
    for c in calls:
        if isinstance(c, dict) and c.get("look"): time.sleep(c.get("wait", 0)); go("app_look", window=c["window"])
        else: go("app_do", **(c if isinstance(c, dict) else dict(steps=c)))
    time.sleep(.5); L = [l.split(" ", 1)[1].strip() for l in open(log)]; w.kill()
    try: ok = bool(check([x for x in L if not x.startswith("main")], O))
    except Exception as x: ok = False; O.append(repr(x))
    if front() != was: print("  (front app changed during this)", was, front())
    good.append(ok); print("PASS" if ok else "FAIL", name, "looks", looks, "calls", [f"{o['s']:.2f}" for o in O if isinstance(o, dict)], "" if ok else (L[-8:], O)); sys.stdout.flush()
m = lambda t: dict(do="menu", text=t); T = dict(do="type", text="hello "); W = lambda n, *st, **k: dict(window=n, steps=list(st), **k)
saves = lambda L: [x for x in L if x.startswith("save")]
try:
    scene("save in a call of its own, for each document", lambda L, O: saves(L) == ["save alpha", "save gamma", "save beta"], *[W(n, *st) for n in ("alpha", "gamma", "beta") for st in ([dict(do="click", x=60, y=60), T], [m("File > Save")])])
    scene("menu acts on the window that was named", lambda L, O: [x for x in L if x.startswith("zoom")] == ["zoom alpha", "zoom beta", "zoom alpha"], W("alpha", m("View > Zoom In")), W("beta", m("View > Zoom In")), W("alpha", m("View > Zoom In")))
    scene("a really grey item is still refused", lambda L, O: "never" not in L and "greyed out" in O[0]["text"] and not saves(L) and "greyed out" in O[1]["text"], W("beta", m("File > Never")), W("beta", m("File > Save")))
    scene("a window that closes late is told as closed", lambda L, O: "closed beta" in L and "is closed" in O[0]["text"] and "Nothing visible" not in O[0]["text"], W("beta", m("File > Close")))
    scene("small drawn number: the wait ends when it is there", lambda L, O: "0.3" in O[0]["text"] and not O[0]["err"] and O[0]["s"] < 2.6, dict(steps=[dict(do="click", x=300, y=300), dict(do="wait", seen="0.3", ms=5000, area=[1150, 200, 250, 120])]), look=("drawn",), drawn=True)
    scene("typing into a drawn field gives no warning", lambda L, O: "typed Crate" in L and "NOTE" not in O[0]["text"], dict(steps=[dict(do="type", text="Crate")]), look=("drawn",), drawn=True)
    scene("quit that was asked for is a success", lambda L, O: not O[0]["err"] and "FAILED" not in O[0]["text"] and "crash" not in O[0]["text"].lower() and "quit" in O[0]["text"] and O[0]["s"] < 2.5, W("alpha", m("Docs > Quit Docs"), dict(do="wait", ms=1500)))
    scene("quit by shortcut is a success", lambda L, O: not O[0]["err"] and "crash" not in O[0]["text"].lower() and "quit" in O[0]["text"] and O[0]["s"] < 2.5, W("alpha", dict(do="key", text="cmd+q")))
    S = lambda dy: dict(do="scroll", x=500, y=300, dy=dy)
    scene("a small scroll that does nothing says so, one that works does not", lambda L, O: "NOTE nothing moved" in O[0]["text"] and "NOTE" not in O[1]["text"] and "NOTE nothing moved" not in O[2]["text"], W("alpha", S(-40)), W("alpha", S(40)), W("alpha", S(-20)), clock=True)
    scene("the last window closed is told at once, though a hidden panel is left", lambda L, O: "closed lone" in L and "is closed" in O[0]["text"] and O[0]["s"] < 2.2, W("lone", m("File > Close")), look=("lone",), lone=True)
    scene("a scroll beside short lines is seen", lambda L, O: "NOTE nothing moved" not in O[0]["text"] and "NOTE nothing moved" in O[1]["text"], W("lone", dict(do="scroll", x=450, y=250, dy=200)), W("lone", dict(do="scroll", x=450, y=250, dy=900), dict(do="scroll", x=450, y=250, dy=300)), look=("lone",), lone=True)
    scene("no pictures when none are wanted", lambda L, O: O[0]["pics"] == 0 and O[1]["pics"] == 0, W("alpha", m("View > Search"), dict(do="wait", ms=900), picture="none"), W("alpha", m("View > Zoom In"), picture="none"))
    scene("a wait ends when the answer is there", lambda L, O: O[0]["s"] < 1.6 and "found" in L and "found 7 things" in O[1]["text"] and O[2]["s"] > 1.45, W("alpha", m("View > Search"), dict(do="wait", ms=2500, text="rest")), W("alpha", dict(do="check", text="found 7", ms=0)), W("alpha", m("View > Zoom In"), dict(do="wait", ms=1500, text="all")))
    scene("check quotes the place it found", lambda L, O: "needle" in O[1]["text"], W("alpha", dict(do="click", x=60, y=60), dict(do="key", text="cmd+Down"), dict(do="type", text="x" * 160 + " the needle is here")), W("alpha", dict(do="check", text="the needle")))
    did = lambda L: [x for x in L if x.split()[0] in ("zoom", "edit", "save")]; Z = m("View > Zoom In"); rest = dict(do="wait", ms=1500, text="rest"); N = m("File > New")
    scene("a new window is followed by the next steps", lambda L, O: did(L) == ["zoom delta"] and "delta" in O[0]["text"], [N, rest, Z], look=())
    scene("a new window that is not the main one yet", lambda L, O: did(L) == ["zoom delta"], [m("File > New Behind"), rest, Z], look=())
    scene("trouble in another window is told at the next look", lambda L, O: "out of paper" in O[1]["text"] and "NOTE another window" in O[1]["text"] and "NOTE another" not in O[2]["text"], W("alpha", m("File > Send Copy")), dict(look=True, window="alpha", wait=1.8), dict(look=True, window="alpha"))
    scene("trouble in another window is told by the next step too", lambda L, O: "out of paper" in O[1]["text"], W("alpha", m("File > Send Copy"), picture="none"), W("alpha", dict(do="wait", ms=1900), picture="none"))
    scene("a second window of the same title is told", lambda L, O: "same title" in O[1]["text"] and "the second one" in O[1]["text"], W("beta", m("File > Twin")), dict(look=True, window="beta"))
    scene("typing goes to the new window", lambda L, O: did(L) and set(did(L)) == {"edit delta"}, [N, rest, dict(do="type", text="hi")], look=())
    scene("new window by shortcut, no wait", lambda L, O: did(L) == ["zoom delta"], [dict(do="key", text="cmd+n"), Z], look=())
    scene("a named window is kept though a new one opened", lambda L, O: did(L) == ["zoom alpha"], W("alpha", N, rest, Z))
    scene("words of the new window are found", lambda L, O: "FAILED" not in O[0]["text"], [N, dict(do="check", text="line of delta", ms=900)], look=())
finally: s.stdin.close(); eng.terminate(); eng.wait(5)
print(f"{sum(good)}/{len(good)} passed")
