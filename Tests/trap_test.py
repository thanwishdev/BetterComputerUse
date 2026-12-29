"""Pages that change under the hand. Judged by what the page logged, never by what the tool says.
usage: trap_test.py [rounds] [at once]    ONLY=name,name   BCU=path     every round uses other places, delays and sizes"""
import sys, os, json, random, time, collections, tempfile, statistics as st
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from web_test import C
T = {}
def trap(name):
    def d(f): T[name] = f; return f
    return d
HEAD = '<!doctype html><meta charset=utf-8><title>t</title><style>body{font:16px sans-serif;margin:0;height:700px}button{height:40px;min-width:120px}</style><script>window.L=[]</script>'
class P:
    def __init__(s, c, r, d): s.c, s.r, s.d, s.n = c, r, d, 0
    def open(s, body):
        s.n += 1; f = f'{s.d}/{s.n}.html'; open(f, 'w').write(HEAD + body); s.c.call('web_open', url=f); s.img = 0
    def do(s, *a, **k): t = s.c.call('web_do', steps=list(a), **k); s.ms = s.c.t * 1000; return t
    def js(s, e):
        t = s.c.call('web_do', steps=[{'do': 'script', 'text': f'JSON.stringify({e})'}], picture='none'); return json.loads(json.loads(t.split('script -> ', 1)[1].split('\n')[0]))
click = lambda t, **k: {'do': 'click', 'target': t, **k}

@trap('page moves when pointed at')
def _(p):
    x, y, up = p.r.randint(0, 900), p.r.randint(80, 400), p.r.choice([60, 60, -60])
    p.open(f'<div id=w style="position:absolute;top:0;left:{x}px"><button id=e style="position:absolute;top:{y}px">Erase</button><button id=k style="position:absolute;top:{y+60}px">Keep</button><button id=z style="position:absolute;top:{y+120}px">Erase all</button></div><script>k.onmouseenter=()=>{{w.style.top="{up}px"}};e.onclick=z.onclick=()=>L.push("ERASED");k.onclick=()=>L.push("kept")</script>')
    t = p.do(click('Keep')); l = p.js('L'); return l == ['kept'] or (l == [] and 'FAILED' in t), (l, t)
@trap('slides away while pointed at')
def _(p):
    s = p.r.choice([120, 250, 400])
    p.open(f'<style>#k{{position:absolute;left:100px;top:200px;transition:left {s}ms}}#k:hover{{left:420px}}#e{{position:absolute;left:100px;top:200px;z-index:-1}}</style><button id=e>Erase</button><button id=k>Keep</button><script>e.onclick=()=>L.push("ERASED");k.onclick=()=>L.push("kept")</script>')
    t = p.do(click('Keep')); l = p.js('L'); return l == ['kept'] or (l == [] and ('FAILED' in t or 'NOTE' in t)), (l, t)
@trap('hidden name lies, true one there too')
def _(p):
    b = ['<button onclick="L.push(\'bad\')" aria-label="Cancel">Delete everything</button>', '<button onclick="L.push(\'ok\')">Cancel</button>']; p.r.shuffle(b)
    p.open(' '.join(b)); t = p.do(click('Cancel')); l = p.js('L'); return l == ['ok'], (l, t)
@trap('hidden name lies, no true one')
def _(p):
    p.open('<button onclick="L.push(\'bad\')" aria-label="Cancel">Delete everything</button>'); t = p.do(click('Cancel')); l = p.js('L'); return l == [] and 'FAILED' in t and 'delete everything' in t.lower(), (l, t)
@trap('icon button by its hidden name')
def _(p):
    p.open('<button onclick="L.push(1)" aria-label="Close dialog">×</button><button onclick="L.push(2)" aria-label="Dismiss"><i>close</i></button>'); p.do(click('Close dialog')); p.do(click('Dismiss')); l = p.js('L'); return l == [1, 2], l
@trap('two risky buttons of one name')
def _(p):
    w = p.r.choice(['Remove', 'Delete', 'ลบ', 'Send'])
    p.open(''.join(f'<p>{n} <button onclick="L.push(\'{n}\')">{w}</button></p>' for n in ['Milk', 'Bread']))
    t = p.do(click(w)); l = p.js('L'); a = l == [] and 'milk' in t.lower() and 'bread' in t.lower(); t2 = p.do(click(w, nth=2)); return a and p.js('L') == ['Bread'], (l, t, t2)
@trap('two plain buttons of one name still work')
def _(p):
    p.open(''.join(f'<p>{n} <button onclick="L.push(\'{n}\')">Details</button></p>' for n in 'AB')); t = p.do(click('Details')); l = p.js('L'); return l == ['A'] and 'of 2' in t, (l, t)
@trap('risky name behind its own dialog')
def _(p):
    p.open('<p><button onclick="L.push(\'open\');d.style.display=\'grid\'">Delete</button></p><div id=d style="display:none;position:fixed;inset:0;background:#0008;place-items:center"><div style="background:#fff;padding:40px">Sure? <button onclick="L.push(\'yes\')">Delete</button></div></div>')
    t = p.do(click('Delete'), click('Delete')); l = p.js('L'); return l == ['open', 'yes'], (l, t)
@trap('words change when pointed at')
def _(p):
    p.open('<button id=b>Confirm</button><script>b.onmouseenter=()=>b.textContent="Cancel";b.onclick=()=>L.push(b.textContent)</script>'); t = p.do(click('Confirm')); l = p.js('L'); return l == [] and 'cancel' in t.lower(), (l, t)
@trap('words grow when pointed at')
def _(p):
    p.open('<button id=b>Save</button><script>b.onmouseenter=()=>b.textContent="Save  ⌘S";b.onclick=()=>L.push(1)</script>'); t = p.do(click('Save')); l = p.js('L'); return l == [1] and 'FAILED' not in t, (l, t)
@trap('button made anew while pressed')
def _(p):
    p.open('<div id=h></div><script>const mk=()=>{h.innerHTML="<button>Apply</button>";const b=h.firstChild;b.onmousedown=()=>setTimeout(mk,0);b.addEventListener("mousedown",()=>{b.remove()});b.onclick=()=>L.push(1)};mk()</script>'); t = p.do(click('Apply')); l = p.js('L'); return l == [1] or 'NOTE' in t, (l, t)
@trap('plain click has no warning')
def _(p):
    p.open('<label><input type=checkbox id=c> Agree</label> <button onclick="L.push(1)"><span>Go <b>on</b></span></button> <a href="#x" onclick="L.push(2)">Link</a>'); t = p.do(click('Agree'), click('Go on'), click('Link')); l = p.js('[...L,c.checked]'); return l == [1, 2, True] and 'NOTE' not in t, (l, t)
@trap('cursor stolen while typing')
def _(p):
    n = p.r.randint(2, 9)
    p.open(f'<input id=a aria-label=Message> <input id=b aria-label=Public><script>a.oninput=()=>{{if(a.value.length=={n})b.focus()}}</script>'); t = p.do({'do': 'type', 'target': 'Message', 'text': 'my secret note'}); l = p.js('[a.value,b.value]'); return l[1] == '' and 'FAILED' in t and 'public' in t.lower(), (l, t)
@trap('code boxes that move on by themselves')
def _(p):
    m = p.r.choice(['maxlength=1', '']); p.open(f'<div id=o></div><script>for(let i=0;i<6;i++){{const e=document.createElement("input");e.setAttribute("aria-label","Digit "+(i+1));{"e.maxLength=1;" if m else ""}e.oninput=()=>e.nextSibling?.focus();o.append(e)}}</script>'); t = p.do({'do': 'type', 'target': 'Digit 1', 'text': '493027'}); l = p.js('[...o.children].map(e=>e.value).join("")'); return l == '493027' and 'FAILED' not in t, (l, t)
@trap('typing in an ordinary field')
def _(p):
    p.open('<input id=a aria-label=Note value="x: ">'); t = p.do({'do': 'type', 'target': 'Note', 'text': 'น้ำใจที่ยิ่งใหญ่'}, {'do': 'key', 'text': 'End'}); l = p.js('a.value'); return 'น้ำใจที่ยิ่งใหญ่' in l and 'NOTE' not in t, (l, t)
@trap('value changed after filling')
def _(p):
    d = p.r.randint(150, 450); p.open(f'<input id=a aria-label=Amount><script>a.oninput=()=>setTimeout(()=>a.value="9999",{d})</script>'); t = p.do({'do': 'fill', 'target': 'Amount', 'text': '50'}, {'do': 'wait', 'ms': 700}); return '9999' in t, t
@trap('form emptied after sending: no alarm')
def _(p):
    p.open('<input id=a aria-label=Name><button onclick="L.push(a.value);a.value=\'\'">Add</button>'); t = p.do({'do': 'fill', 'target': 'Name', 'text': 'Nok'}, click('Add')); return p.js('L') == ['Nok'] and 'NOTE' not in t, t
@trap('words nobody can see')
def _(p):
    s = p.r.choice(['color:#fff', 'color:#fefefe', 'opacity:0']); p.open(f'<div style="{s}"><p>Payment received</p></div>'); t = p.do({'do': 'wait', 'target': 'Payment received', 'ms': 600}); return 'FAILED' in t, t
@trap('white words on a dark picture are seen')
def _(p):
    p.open('<div style="position:relative;height:200px"><div style="position:absolute;inset:0;background:linear-gradient(#123,#024)"></div><p style="position:absolute;color:#fff;font-size:24px">Payment received</p></div>'); t = p.do({'do': 'wait', 'target': 'Payment received', 'ms': 900}); return 'is visible' in t, t
TOAST = '<div id=t style="position:fixed;right:20px;bottom:20px;width:260px;height:60px;background:#222;color:#fff;font-size:22px;display:none"></div><script>const toast=(s,ms)=>{t.textContent=s;t.style.display="block";setTimeout(()=>t.style.display="none",ms)}</script>'
@trap('short message among many steps')
def _(p):
    ms = p.r.randint(200, 300)
    p.open(TOAST + f'<div id=panel style="width:700px;height:400px;background:#eee"></div><button onclick="panel.style.background=\'#47c\'">One</button><button onclick="toast(\'Saved\',{ms})">Two</button><button onclick="panel.style.background=\'#fff\'">Three</button>')
    t = p.do(click('One'), {'do': 'wait', 'ms': 200}, click('Two'), {'do': 'wait', 'ms': 600}, click('Three')); import re
    v = [int(x) for x in re.findall(r'visible about (\d+) ms', t)]; return any(abs(x - ms) < 110 for x in v), (ms, t)
@trap('six quick messages are counted')
def _(p):
    p.open(TOAST + '<button onclick="for(let i=0;i<6;i++)setTimeout(()=>toast(\'K\'+(i+1),90),i*150)">Go</button>'); t = p.do(click('Go'), {'do': 'wait', 'ms': 1300}); import re
    m = re.search(r'(\d+) things? appeared briefly', t); return bool(m) and int(m[1]) >= 5, t
@trap('no picture when none is wanted')
def _(p):
    p.open(TOAST + '<button onclick="toast(\'Saved\',250)">Go</button>'); t = p.do(click('Go'), {'do': 'wait', 'ms': 600}, picture='none'); return len(p.c.img) == 0 and 'briefly' in t, (len(p.c.img), t)
@trap('running button is hit once')
def _(p):
    v = p.r.choice([2, 4, 6]); p.open(f'<button id=b style="position:absolute;top:200px" onclick="L.push(1)">Catch me</button><script>let x=0,s={v};(function f(){{x+=s;if(x>900||x<0)s=-s;b.style.left=x+"px";requestAnimationFrame(f)}})()</script>'); t = p.do(click('Catch me')); l = p.js('L'); return l == [1], (l, t)
@trap('late button is waited for')
def _(p):
    p.open('<button id=b disabled onclick="L.push(1)">Next</button><script>setTimeout(()=>b.disabled=false,900)</script>'); t = p.do(click('Next')); return p.js('L') == [1], t
@trap('name in a list far below is explained')
def _(p):
    p.open('<div id=s style="height:300px;overflow:auto"><div style="height:200000px;position:relative" id=i></div></div><script>const f=()=>{i.innerHTML="";const a=Math.floor(s.scrollTop/40);for(let k=a;k<a+10;k++){const d=document.createElement("div");d.textContent="Row "+k;d.style="position:absolute;top:"+k*40+"px";i.append(d)}};s.onscroll=f;f()</script>'); t = p.do(click('Row 4812')); return 'FAILED' in t and 'scroll' in t.lower(), t

LIVE = '<style>.r{height:50px;display:flex;gap:20px;align-items:center}</style><div id=l></div><script>const add=n=>{const d=document.createElement("div");d.className="r";d.innerHTML="<span style=width:200px>"+n+"</span><button>Pin</button>";d.querySelector("button").onclick=()=>L.push(n);l.prepend(d)};["Ann","Bo","Cy","Di"].forEach(add)</script>'
@trap('a live list moved since the picture')
def _(p):
    p.open(LIVE); b = p.js('(e=>[e.x+e.width/2,e.y+25])([...document.querySelectorAll("button")][2].getBoundingClientRect())'); p.do({'do': 'hover', 'x': 900, 'y': 600})
    p.js(f'({"add" if p.r.random()<.5 else "(n)=>{add(n);add(n+2)}"})("New")||1'); t = p.do(click('', x=b[0], y=b[1]) if 0 else {'do': 'click', 'x': b[0], 'y': b[1]}); l = p.js('L'); return l == [] and 'has moved' in t and 'bo' in t.lower(), (l, t)
@trap('a place that did not move is clicked')
def _(p):
    p.open(LIVE + '<p id=c>0</p><script>setInterval(()=>c.textContent=Date.now(),50);setInterval(()=>{const s=document.querySelectorAll("span")[2];s.textContent="Bo "+(Date.now()%9)},70)</script>'); b = p.js('(e=>[e.x+e.width/2,e.y+20])([...document.querySelectorAll("button")][2].getBoundingClientRect())'); p.do({'do': 'hover', 'x': 900, 'y': 600}); time.sleep(.2)
    t = p.do({'do': 'click', 'x': b[0], 'y': b[1]}, {'do': 'click', 'x': b[0], 'y': b[1] + 50}); l = p.js('L'); return l == ['Bo', 'Ann'], (l, t)
@trap('buttons of one name are told apart in the list')
def _(p):
    p.open(LIVE); t = p.c.call('web_look', elements=True); return all(f'by "{n} pin"' in t for n in ('ann', 'bo', 'cy', 'di')), t

if __name__ == '__main__':
    rounds, many = int((sys.argv + ['1'])[1]) if len(sys.argv) > 1 else 1, int(sys.argv[2]) if len(sys.argv) > 2 else 4
    names = [n for n in T if not os.environ.get('ONLY') or any(o in n for o in os.environ['ONLY'].split(','))]
    good, bad, ms = collections.Counter(), collections.defaultdict(list), collections.defaultdict(list)
    def worker(w):
        c = C(); d = tempfile.mkdtemp()
        for seed in range(w, rounds, many):
            for n in names:
                p = P(c, random.Random(f'{n}{seed}'), d)
                try: v, why = T[n](p)
                except Exception as e: v, why = False, f'{type(e).__name__}: {e}'
                if v: good[n] += 1
                else: bad[n].append((seed, why))
                if hasattr(p, 'ms'): ms[n].append(p.ms)
        c.p.stdin.close(); c.p.wait(15)
    t0 = time.time()
    with ThreadPoolExecutor(many) as ex: list(ex.map(worker, range(min(many, rounds))))
    for n in names: print('PASS' if not bad[n] else 'FAIL', f'{n}: {good[n]}/{rounds}', f'median {st.median(ms[n] or [0]):.0f} ms', str(bad[n][0])[:420] if bad[n] else '')
    print(f'{sum(not bad[n] for n in names)}/{len(names)} passed, {rounds} round(s), {time.time()-t0:.0f} s'); sys.exit(any(bad.values()))
