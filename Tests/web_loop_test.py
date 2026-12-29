"""The edit-and-check loop: new code, lost errors, small pictures, checks, clean state. Runs its own little servers."""
import os, sys, time, json, tempfile, threading, socket, subprocess
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from web_test import C
from functools import partial
d = tempfile.mkdtemp(); W = lambda n, t: open(f"{d}/{n}", "w").write(t)
class H(SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
    def end_headers(self): self.send_header("Cache-Control", "max-age=600"); super().end_headers()
def serve(port=0): s = ThreadingHTTPServer(("127.0.0.1", port), partial(H, directory=d)); threading.Thread(target=s.serve_forever, daemon=True).start(); return s
page = lambda color, more="": f'<!doctype html><title>Loop</title><body style="margin:0;font:18px sans-serif"><h1>Shop</h1><button id=a onclick="n.textContent=+n.textContent+1">Add</button> <b id=n>0</b><div style="position:absolute;left:900px;top:600px;width:90px;height:40px;background:{color}" id=box></div><script src="app.js"></script>{more}'
W("index.html", page("rgb(200,40,40)")); W("app.js", "window.v=1"); W("busy.html", '<title>Busy</title><style>@keyframes s{to{transform:rotate(1turn)}}i{display:block;width:60px;height:60px;background:red;animation:s 1s linear infinite}</style><i></i><button id=a>Go</button>')
s = serve(); u = f"http://127.0.0.1:{s.server_port}/"; c = C(); res = []
def ok(n, v, extra=""): res.append(bool(v)); print(("PASS " if v else "FAIL ") + n + f" ({c.t:.2f}s)", "" if v else extra)
def S(*a, **k): return c.call("web_do", steps=list(a), **k)
def size(): import struct; return sum(len(i) for i in c.img)
c.call("web_open", url=u); whole = size()
t = S({"do": "click", "target": "Add"}); ok("small change: one small picture", len(c.img) == 1 and "Changed: x" in t and size() < whole * .8, t)
t = S({"do": "script", "text": "1"}); ok("nothing changed: no picture", not c.img and "Nothing visible changed" in t, t)
t = S({"do": "script", "text": "box.style.background='rgb(20,102,60)'"}); ok("colour of equal brightness noticed", len(c.img) == 1 and "x 8" in t, t)
t = S({"do": "script", "text": "box.style.background='blue'"}, picture="none"); a = not c.img; t = S({"do": "script", "text": "2"}); ok("a hidden picture does not lose the change", a and len(c.img) == 1, t)
t = S({"do": "script", "text": "() => document.title"}, {"do": "script", "text": "const q = 5; q"}, {"do": "script", "text": "const q = 6; q"}, {"do": "script", "text": "return 7"}, {"do": "script", "text": "await Promise.resolve(8)"}, {"do": "script", "text": "async () => { return {b: 1, a: [2]} }"}); ok("every way of writing a script", all(x in t for x in ['"Loop"', "-> 5", "-> 6", "-> 7", "-> 8", '{"a":[2],"b":1}']), t)
t = S({"do": "script", "text": "setTimeout(()=>n.textContent=3,300)"}, {"do": "check", "text": "+n.textContent", "equals": 3}); ok("check waits until true", "is 3, after" in t, t)
t = S({"do": "check", "text": "+n.textContent", "equals": 4, "ms": 300}, {"do": "script", "text": "1"}); ok("check says what it found", "is 3, expected 4" in t and "not run" in t, t)
t = S({"do": "click", "target": "Ad to cart"}); ok("near names offered", "on screen: add" in t.lower(), t)
S({"do": "script", "text": "setTimeout(()=>{throw new TypeError('late crash')},400)"}, picture="none"); time.sleep(1); t = S({"do": "script", "text": "1"}); ok("error between calls kept", "late crash" in t, t)
S({"do": "script", "text": "setTimeout(()=>{throw new TypeError('crash two')},400)"}, picture="none"); time.sleep(1); t = c.call("web_look"); a = "crash two" in t; t = c.call("web_look"); ok("web_look tells errors, once", a and "crash two" not in t, t)
W("app.js", "window.v=2"); t = c.call("web_do", fresh=True, steps=[{"do": "script", "text": "v"}]); ok("fresh gets past the cache", "-> 2" in t and "loaded again" in t, t)
S({"do": "script", "text": "new Promise(r=>{const e=document.createElement('script');e.src='app.js?x='+Date.now();setTimeout(()=>{e.onload=r;document.body.append(e)},50)})"})
S({"do": "script", "text": "localStorage.k='old'; window.keep=1"}); c.call("web_open", url=u); t = S({"do": "script", "text": "String(localStorage.k)"}); ok("web_open is clean", '"undefined"' in t, t)
c.call("web_open", url=u, profile="bcu-loop-test"); S({"do": "script", "text": "sessionStorage.k='kept'"}); t0 = time.time(); c.call("web_open", url=u, profile="bcu-loop-test"); t = S({"do": "script", "text": "sessionStorage.k"}); ok("named profile stays open", '"kept"' in t, t)
c.call("web_open", url=u + "busy.html"); t = S({"do": "click", "target": "Go"}, {"do": "click", "target": "Go"}); ok("endless animation does not hold it up", c.t < 2.6 and "still" in t, t)
t = S({"do": "script", "text": "setTimeout(()=>a.remove(),300)"}, {"do": "wait", "target": "Go", "text": "gone"}); ok("wait until gone", "is gone" in t, t)
t = S({"do": "emulate", "text": "dark"}, {"do": "script", "text": "matchMedia('(prefers-color-scheme:dark)').matches"}, {"do": "picture", "text": d + "/a.jpg"}, {"do": "emulate", "text": "offline"}, {"do": "script", "text": "fetch('/').then(()=>1,()=>'cut')"}); ok("dark, offline, picture to a file", "-> true" in t and '"cut"' in t and os.path.getsize(d + "/a.jpg") > 1000, t)
s2 = socket.socket(); s2.bind(("127.0.0.1", 0)); port = s2.getsockname()[1]; s2.close(); threading.Timer(2, lambda: serve(port)).start(); t = c.call("web_open", url=f"localhost:{port}/"); ok("waits for a server that is starting", "answered after" in t and "Loop" in t and "REFUSED" not in t, t)
# a dev server that updates the page by itself (a bare web socket that says "new" when app.js changes)
import base64, hashlib
def ws():
    l = socket.socket(); l.bind(("127.0.0.1", 0)); l.listen()
    def run():
        k, _ = l.accept(); r = k.recv(4096).decode(); key = [x for x in r.split("\r\n") if x.lower().startswith("sec-websocket-key")][0].split(": ")[1]
        k.sendall(("HTTP/1.1 101 x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode() + "\r\n\r\n").encode())
        m = os.path.getmtime(d + "/app.js")
        while os.path.getmtime(d + "/app.js") == m: time.sleep(.05)
        time.sleep(.8); k.sendall(b"\x81\x03new"); time.sleep(20)
    threading.Thread(target=run, daemon=True).start(); return l.getsockname()[1]
W("hot.html", page("red", f"<script>window.keep=1;new WebSocket('ws://127.0.0.1:{ws()}').onmessage=()=>{{const e=document.createElement('script');e.src='app.js?'+Date.now();document.body.append(e)}}</script>"))
c.call("web_open", url=u + "hot.html"); time.sleep(.3); W("app.js", "window.v=3"); t = c.call("web_do", fresh=True, steps=[{"do": "script", "text": "[v, window.keep]"}]); ok("fresh waits for hot reload", "New code loaded: app.js" in t and "[3,1]" in t, t)
c.p.stdin.close(); c.p.wait(10)
import shutil; shutil.rmtree(os.path.expanduser("~/Library/Application Support/BetterComputerUse/profiles/bcu-loop-test"), ignore_errors=True)
print(f"{sum(res)}/{len(res)} passed"); sys.exit(0 if all(res) else 1)
