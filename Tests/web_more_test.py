#!/usr/bin/env python3
"""How sites are built today, for the background web tools: home-made lists, hover menus, two kinds of dragging, sliders, shadow DOM, feeds that load more. No Claude.   BCU=path"""
import os, sys; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.environ.setdefault("BCU", os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".build/release/bcu"))
import web_test
c = web_test.C(); good = []; url = web_test.root + "/Tests/pages/modern.html"
def t(name, want, *steps, text=None):
    c.call("web_open", url=url); out = c.call("web_do", steps=list(steps)); s = c.t; log = c.call("web_do", steps=[{"do": "script", "text": "log.textContent"}], picture="none")
    ok = (want in log if want else True) and (text is None or text in out); good.append(ok); print("PASS" if ok else "FAIL", f"{name} ({s:.2f}s)", "" if ok else (log[:200], out[:500]))
K = lambda x, **a: {"do": "click", "target": x, **a}
t("home-made list", "color เขียว", K("เลือกสี"), K("เขียว"))
t("home-made list with select", "color เขียว", {"do": "select", "target": "เลือกสี", "text": "เขียว"})
t("hover menu, then its button", "logout", {"do": "hover", "target": "บัญชี"}, K("ออกจากระบบ"))
t("HTML5 drag and drop", "dropped c1", {"do": "drag", "target": "งานหนึ่ง", "to": "css=#b1"})
t("dragging followed by pointer", "moved", {"do": "drag", "target": "ลากด้วยตัวชี้", "to": "css=#b2"})
t("range slider by fill", "vol 70", {"do": "fill", "target": "ระดับเสียง", "text": "70"})
t("date by fill", "date 2027-03-17", {"do": "fill", "target": "วันเกิด", "text": "2027-03-17"})
t("typed value is believed by the page", "sent a@b.co", {"do": "fill", "target": "อีเมล", "text": "a@b.co"}, K("ส่งเมล"))
t("editable text filled", "note ใหม่ทั้งหมด", {"do": "fill", "target": "บันทึก", "text": "ใหม่ทั้งหมด"})
t("switch in a shadow root", "night", K("โหมดกลางคืน"))
t("hidden checkbox by its label", "agree true", K("ยอมรับเงื่อนไข"))
t("right click, then the page's own menu", "copied", {"do": "right_click", "target": "ไฟล์ A"}, K("ทำสำเนา"))
t("a feed that loads more is not called finished", None, {"do": "scroll", "target": "css=#feed", "dy": 2000}, text="more loaded")
url = web_test.root + "/Tests/pages/labels.html"      # from the second sealed exam: the words stand in a label around the field
t("drop-down by its label's words", "month พฤษภาคม", {"do": "select", "target": "เดือน", "text": "พฤษภาคม"})
t("number by its label's words", "temp 21", {"do": "fill", "target": "Temperature", "text": "21"})
t("disabled drop-down is refused", None, {"do": "select", "target": "ห้อง", "text": "ข"}, text="is disabled")
t("css with nth", "b hi", {"do": "fill", "target": "css=p > input >> nth=1", "text": "hi"})
t("css with nth from the end", "b hi", {"do": "fill", "target": "css=p > input >> nth=-1", "text": "hi"})
c.call("web_open", url="data:text/html,<style>div{position:absolute;width:60px;height:60px;background:red;top:300px;left:0;animation:m 2s linear infinite}@keyframes m{to{left:1200px}}</style><div></div>"); c.call("web_do", steps=[{"do": "wait", "ms": 2200}], picture="none"); out = c.call("web_look", replay=2); ok = "of 12" in out and out.count("Moments") == 2; good.append(ok); print("PASS" if ok else "FAIL", "the last seconds come as twelve moments", "" if ok else out[:300])
url = web_test.root + "/Tests/pages/covered.html"      # from the part "check work by eye": a glow of the header lay over the button, and the click was told as done
t("a button under its box's decoration is told", None, K("Refresh"), text="covered by a decoration")
t("the button beside it works", "left", K("Left"))
t("a link broken over two lines is hit", "link", K("long link text"))
t("a see-through box is still pressed", "agree", K("Agree"))
t("a hidden box in a label is still pressed", "news", K("News"))
t("words that let the mouse through", "icon", K("Icon"))
import http.server, threading, time      # a page that reports each click to a server that never answers, then goes to the next page
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self): b = open(web_test.root.replace("file://", "") + "/Tests/pages/labels.html", "rb").read(); self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_POST(self): time.sleep(20)
h = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); h.daemon_threads = True; threading.Thread(target=h.serve_forever, daemon=True).start(); url = f"http://127.0.0.1:{h.server_port}/"
c.call("web_open", url=url); out = c.call("web_do", steps=[K("หน้าถัดไป"), {"do": "check", "text": "location.search", "equals": "?2"}]); ok = c.t < 1.5 and "still loading" not in out and "FAILED" not in out; good.append(ok); print("PASS" if ok else "FAIL", f"a click report cut off by the next page is no loading ({c.t:.2f}s)", "" if ok else out[:400])
c.p.stdin.close(); print(f"{sum(good)}/{len(good)} passed")
