#!/usr/bin/env python3
"""app_do in a drawn game behind other windows: a key held for a time, and fast clicks. No Claude.   BCU=path"""
import json, os, subprocess, tempfile, time
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); bcu = os.environ.get("BCU", f"{root}/.build/release/bcu"); d = tempfile.mkdtemp(prefix="bcup"); env = {**os.environ, "BCU_SOCKET": f"{d}/e.sock"}
subprocess.run([f"{root}/Tests/build.sh", f"{root}/Tests/target/arena.swift", f"{d}/A"], check=True)
eng = subprocess.Popen([bcu, "engine"], env=env); time.sleep(1.2); s = subprocess.Popen([bcu, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env); good = []
def scene(name, kind, steps, check):
    log = f"{d}/{len(good)}"; open(log, "w").close(); w = subprocess.Popen([f"{d}/A", log, kind], stderr=subprocess.DEVNULL); time.sleep(1)
    def go(t, **a):
        s.stdin.write(json.dumps(dict(jsonrpc="2.0", id=1, method="tools/call", params=dict(name=t, arguments=dict(app=str(w.pid), **a)))) + "\n"); s.stdin.flush(); return "\n".join(c.get("text", "") for c in json.loads(s.stdout.readline())["result"]["content"])
    go("app_look"); o = go("app_do", steps=steps); time.sleep(.3); L = [(float(a), b) for a, b in (l.strip().split(" ", 1) for l in open(log))]; w.kill()
    try: ok = bool(check(L, o))
    except Exception as x: ok = False; o += repr(x)
    good.append(ok); print("PASS" if ok else "FAIL", name, "" if ok else (L[-6:], o[:500]))
try:
    scene("w is held for 1.5 s, once down and once up", "rider", [dict(do="key", text="w", ms=1500)], lambda L, o: [b for _, b in L if b[-1] == "w"] == ["down w", "up w"] and abs([a for a, b in L if b == "up w"][0] - [a for a, b in L if b == "down w"][0] - 1.5) < .15)
    scene("30 fast clicks all arrive", "cookie", [dict(do="click", x=450, y=300, times=30, ms=50)], lambda L, o: sum(b.startswith("bite") for _, b in L) == 30 and "x 30" in o)
finally: s.stdin.close(); eng.terminate(); eng.wait(5)
print(f"{sum(good)}/{len(good)} passed")
