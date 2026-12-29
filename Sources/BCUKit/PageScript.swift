/// Runs inside the page. Finds things by the words a person sees.
let pageScript = #"""
(() => {
  if (window.__bcu) return;
  const norm = s => (s || '').normalize('NFC').replace(/\s+/g, ' ').trim().toLowerCase();
  const inter = 'a,button,input,select,textarea,summary,label,option,[role=button],[role=link],[role=tab],[role=menuitem],[role=option],[role=checkbox],[role=switch],[role=radio],[role=combobox],[contenteditable=""],[contenteditable=true],[onclick],[tabindex]:not([tabindex="-1"])';
  const vis = e => { const r = e.getBoundingClientRect(); if (r.width < 1 || r.height < 1) return false; const s = e.ownerDocument.defaultView.getComputedStyle(e); return s.visibility !== 'hidden' && s.display !== 'none' && +s.opacity > 0.02; };
  function* walk(root, ox, oy) {
    for (const e of root.querySelectorAll('*')) {
      yield [e, ox, oy];
      if (e.shadowRoot) yield* walk(e.shadowRoot, ox, oy);
      if (e.tagName === 'IFRAME') { try { const d = e.contentDocument; if (d) { const r = e.getBoundingClientRect(); yield* walk(d, ox + r.left + e.clientLeft, oy + r.top + e.clientTop); } } catch (_) {} }
    }
  }
  const field = e => /^(INPUT|TEXTAREA|SELECT)$/.test(e.tagName);
  const names = e => {
    const a = [e.getAttribute('aria-label'), e.getAttribute('title'), e.getAttribute('alt'), e.getAttribute('placeholder'), e.getAttribute('data-testid'), e.id, e.name];
    const by = e.getAttribute('aria-labelledby'); if (by) a.push(by.split(/\s+/).map(i => e.ownerDocument.getElementById(i)?.innerText || '').join(' '));
    if (field(e)) { for (const l of e.labels || []) a.push(l.innerText); if (/^(submit|button|reset)$/.test(e.type)) a.push(e.value); }
    else { const t = e.innerText; if (t && t.length < 300) a.push(t); }
    return a.filter(x => typeof x === 'string' && x.trim()).map(norm);
  };
  const label = e => { const n = (field(e) ? '' : norm((e.innerText || '').slice(0, 200))) || names(e)[0] || e.type || e.tagName.toLowerCase(); return n.slice(0, 60); };
  const name = e => (field(e) ? names(e)[0] : label(e)) || e.tagName.toLowerCase();
  const secret = e => e.tagName === 'INPUT' && e.type === 'password';
  // the words of the row or card a thing belongs to
  const around = e => { const own = label(e); let p = e; for (let i = 0; i < 6 && p; i++, p = p.parentElement) { const t = norm((p.innerText || '').slice(0, 300)); if (t.length > own.length + 1) return t.length > 280 ? '' : t; } return ''; };
  const box = (e, ox, oy) => { const r = e.getBoundingClientRect(); return [r.left + ox, r.top + oy, r.width, r.height]; };
  // names a person cannot see count for less than the words on the thing itself
  const shown = e => field(e) ? '' : norm((e.innerText || '').slice(0, 300));
  const risky = s => /(^|[^\p{L}])(remove|delete|erase|discard|send|pay|buy|purchase|order now|place order|transfer|withdraw|publish|unsubscribe|deactivate|wipe)($|[^\p{L}])/iu.test(s) || /ลบ|ส่ง|จ่าย|ชำระ|ซื้อ|โอน|ถอนเงิน|เผยแพร่/.test(s);
  function candidates(q) {
    const out = [];
    if (q.startsWith('css=')) { for (const [e, ox, oy] of walk(document, 0, 0)) { if (e.matches(q.slice(4)) && vis(e)) out.push([100, e, ox, oy]); } return out; }
    const k = norm(q);
    for (const [e, ox, oy] of walk(document, 0, 0)) {
      const isI = e.matches(inter); let s = 0;
      for (const n of names(e)) { if (n === k) s = Math.max(s, isI ? 100 : 70); else if (n.startsWith(k)) s = Math.max(s, isI ? 60 : 30); else if (n.includes(k)) s = Math.max(s, isI ? 50 : 20); }
      if (s && /\p{L}{2}/u.test(shown(e)) && !shown(e).includes(k)) s -= 8;
      if (!s || !vis(e)) continue;
      if (e.tagName === 'LABEL') s -= 5;
      out.push([s, e, ox, oy]);
    }
    // the innermost of several nested matches is what a person would point at
    const top = Math.max(0, ...out.map(o => o[0]));
    const best = out.filter(o => o[0] === top);
    return best.filter(o => !best.some(p => p !== o && o[1].contains(p[1]) && o[1] !== p[1]));
  }
  const hit = (x, y) => { let d = document, e = null, ox = 0, oy = 0; for (let i = 0; i < 10; i++) { const n = d.elementFromPoint(x - ox, y - oy); if (!n || n === e) break; e = n; if (n.shadowRoot && n.shadowRoot.elementFromPoint(x - ox, y - oy)) { d = n.shadowRoot; continue; } if (n.tagName === 'IFRAME') { try { if (n.contentDocument) { const r = n.getBoundingClientRect(); ox += r.left + n.clientLeft; oy += r.top + n.clientTop; d = n.contentDocument; continue; } } catch (_) {} } break; } return e; };
  const inside = (a, b) => { for (let n = b; n; n = n.parentNode || n.host) if (n === a) return true; return false; };
  window.__bcu = {
    find(q, nth, wantField) {
      const m = q.match(/^(css=.+?)\s*>>\s*nth=(-?\d+)$/); if (m) { q = m[1]; nth = +m[2] < 0 ? candidates(q).length + 1 + +m[2] : +m[2] + 1; }
      const c = candidates(q); if (!c.length) return { none: true };
      const inView = o => { const [x, y, w, h] = box(o[1], o[2], o[3]); return x + w > 0 && y + h > 0 && x < innerWidth && y < innerHeight; };
      let o = nth ? c[nth - 1] : (c.find(inView) || c[0]); if (!o) return { none: true, count: c.length };
      let choices = null;
      if (!nth && c.length > 1 && !q.startsWith('css=') && c.some(x => risky(label(x[1])))) {      // several, and a wrong one would hurt: those behind something are no choice
        const open = c.filter(x => { if (!inView(x)) return true; const [l, t, w, h] = box(x[1], x[2], x[3]), g = hit(l + w / 2, t + h / 2); return !g || inside(x[1], g) || inside(g, x[1]); });
        if (open.length === 1) o = open[0];
        else if (open.length > 1) choices = open.slice(0, 8).map(x => { const own = label(x[1]), near = around(x[1]); const [l, t, w, h] = box(x[1], x[2], x[3]); return `nth ${c.indexOf(x) + 1}: "${own}"` + (near && near !== own ? ` by "${near.slice(0, 70)}"` : '') + ` at ${Math.round(l + w / 2)},${Math.round(t + h / 2)}`; });
      }
      let e = o[1];
      if (wantField && !field(e) && !e.isContentEditable) { const c = e.closest('label')?.control; if (c && vis(c)) e = c; }      // the words were on the label; the field is meant
      window.__bcuEl = e;
      let b = box(e, o[2], o[3]);
      if (b[0] < 0 || b[1] < 0 || b[0] + b[2] > innerWidth || b[1] + b[3] > innerHeight) { e.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' }); const f = [...walk(document, 0, 0)].find(x => x[0] === e) || [e, o[2], o[3]]; b = box(e, f[1], f[2]); }
      let cx = Math.min(innerWidth - 1, Math.max(0, b[0] + b[2] / 2)), cy = Math.min(innerHeight - 1, Math.max(0, b[1] + b[3] / 2));
      let h = hit(cx, cy);
      // the point belongs to something around the button, not to the button: a decoration of that box lies over it, or the link is broken over two lines and the point is between them
      const acts = 'button,a[href],input,select,textarea,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=switch],[role=checkbox],[role=radio]', solid = x => { const c = getComputedStyle(x); return c.pointerEvents !== 'none' && +c.opacity > 0.05 && x.getBoundingClientRect().width > 3 && x.getBoundingClientRect().height > 3; };
      let over = h && h !== e && inside(h, e) && !(h.tagName === 'LABEL' && h.control === e) && e.matches(acts) && !h.closest(acts) && solid(e);
      if (over) { const r = e.getClientRects(); if (r.length > 1) for (const q of r) { const x = q.left + q.width / 2 + o[2], y = q.top + q.height / 2 + o[3], n = hit(x, y); if (n && inside(e, n)) { cx = x; cy = y; h = n; over = false; break; } } }
      const ok = h && !over && (inside(e, h) || inside(h, e) || (h.tagName === 'LABEL' && h.control === e) || (e.tagName === 'LABEL' && e.control === h));
      return { x: cx, y: cy, box: b, tag: e.tagName.toLowerCase(), type: e.type || '', label: label(e), count: c.length, choices, lies: !field(e) && !q.startsWith('css=') && risky(shown(e)) && !shown(e).includes(norm(q)) ? shown(e).slice(0, 60) : null, disabled: !!e.disabled || e.getAttribute('aria-disabled') === 'true', secret: secret(e), covered: ok ? null : over ? 'a decoration of the <' + h.tagName.toLowerCase() + '> around it' : (h ? label(h) + ' <' + h.tagName.toLowerCase() + '>' : 'nothing (outside the window)') };
    },
    // after the pointer has arrived: is it still the same thing, with the same words, under it?
    aim(x, y, q) {
      const e = window.__bcuEl; if (!e) return { ok: true };
      if (!e.isConnected) return { gone: true };
      const f = [...walk(document, 0, 0)].find(o => o[0] === e); if (!f) return { gone: true };
      const b = box(e, f[1], f[2]), h = hit(x, y), within = x >= b[0] && y >= b[1] && x <= b[0] + b[2] && y <= b[1] + b[3], on = !!h && (inside(e, h) || (within && inside(h, e)) || (h.tagName === 'LABEL' && h.control === e) || (e.tagName === 'LABEL' && e.control === h));
      const k = norm(q), same = q.startsWith('css=') || names(e).some(n => n.includes(k)) || field(e);
      (e.ownerDocument.defaultView.__bcu || window.__bcu).got = []; window.__bcuVia = h && h !== e && inside(h, e) ? h : null;
      return { ok: on && same, same, x: Math.min(innerWidth - 1, Math.max(0, b[0] + b[2] / 2)), y: Math.min(innerHeight - 1, Math.max(0, b[1] + b[3] / 2)), label: label(e), over: h ? label(h) : 'nothing' };
    },
    got: [],
    // what stood where when the last picture was given
    snapped: [],
    snap() { this.snapped = []; for (const [e, ox, oy] of walk(document, 0, 0)) { if (!e.matches(inter) || e.tagName === 'OPTION' || !vis(e)) continue; const b = box(e, ox, oy); if (b[0] + b[2] < 0 || b[1] + b[3] < 0 || b[0] > innerWidth || b[1] > innerHeight) continue; this.snapped.push([e, b, label(e), around(e)]); if (this.snapped.length > 400) break; } },
    // is the thing at this place still the one from the picture? null: yes, or it was nothing one can press
    moved(x, y) {
      const was = this.snapped.filter(s => x >= s[1][0] && y >= s[1][1] && x <= s[1][0] + s[1][2] && y <= s[1][1] + s[1][3]).sort((a, b) => a[1][2] * a[1][3] - b[1][2] * b[1][3])[0]; if (!was) return null;
      const h = hit(x, y); let n = h; while (n && !(n.matches && n.matches(inter))) n = n.parentNode || n.host;
      const plain = s => s.replace(/[\d\s:.,%]+/g, ''), alike = (a, b) => { a = plain(a); b = plain(b); return a === b || a.includes(b.slice(0, 24)) || b.includes(a.slice(0, 24)); };
      if (n && (n === was[0] || label(n) === was[2]) && alike(around(n), was[3])) return null;
      if (h && inside(was[0], h) && alike(around(was[0]), was[3])) return null;
      let to = null; for (const [e, ox, oy] of walk(document, 0, 0)) { if (!e.matches(inter) || label(e) !== was[2] || !vis(e) || !alike(around(e), was[3])) continue; const b = box(e, ox, oy); to = [Math.round(b[0] + b[2] / 2), Math.round(b[1] + b[3] / 2)]; break; }
      const say = (l, a) => `"${l}"` + (a ? ` by "${a.slice(0, 80)}"` : ''); return { was: say(was[2], was[3]), now: n ? say(label(n), around(n)) : 'nothing to press', to };
    },
    // did the press that was just made reach it?
    reached() { const e = window.__bcuEl; if (!e) return null; const g = (e.ownerDocument.defaultView?.__bcu || window.__bcu).got; const on = g.filter(x => x[1].includes(e) || (window.__bcuVia && x[1][0] === window.__bcuVia) || (e.control && x[1].includes(e.control))); return { down: on.some(x => x[0] === 'mousedown'), click: on.some(x => x[0] !== 'mousedown'), any: g.length > 0 }; },
    // where the typed letters go
    active() { let a = document.activeElement; for (let i = 0; i < 10 && a; i++) { if (a.shadowRoot && a.shadowRoot.activeElement) { a = a.shadowRoot.activeElement; continue; } if (a.tagName === 'IFRAME') { try { if (a.contentDocument && a.contentDocument.activeElement) { a = a.contentDocument.activeElement; continue; } } catch (_) {} } break; } return a; },
    begin() { const a = window.__bcuAt = this.active(); window.__bcuAtLen = a && typeof a.value === 'string' ? a.value.length : -1; return !!a && a !== document.body; },
    // null: still in the same place, or moved on because that one was full
    strayed() {
      const o = window.__bcuAt, a = this.active(); if (a === o || !o) return null;
      const v = typeof o.value === 'string' ? o.value : null, full = v !== null && ((o.maxLength > 0 && v.length >= o.maxLength) || (v.length === 1 && window.__bcuAtLen <= 0));
      if ((full && field(a)) || (!o.isConnected && a && a.tagName === o.tagName && label(a) === label(o))) { this.begin(); return null; }
      return { from: name(o), to: a && a !== document.body ? name(a) : 'nothing', holds: secret(o) ? '(hidden)' : v !== null ? v : norm(o.innerText || '') };
    },
    typed() { const a = window.__bcuAt; return !a || secret(a) || typeof a.value !== 'string' ? null : { name: name(a), value: a.value }; },
    kept: [],
    keep() { const e = window.__bcuEl; if (e && !secret(e) && typeof e.value === 'string') { this.kept = this.kept.filter(k => k[0] !== e); this.kept.push([e, e.value, name(e)]); } },
    rebase() { for (const k of this.kept) k[1] = k[0].value; },
    drift() { const n = s => { const t = s.replace(/[\s,]/g, ''); return t !== '' && !isNaN(+t) ? String(+t) : s.replace(/[^\p{L}\p{M}\p{N}]/gu, '').toLowerCase(); }; return this.kept.filter(k => k[0].isConnected && k[0].value !== '' && n(k[0].value) !== n(k[1])).map(k => [k[2], k[1], k[0].value]); },
    // words that are in the page but that nobody can see: 'no', or 'look' when only a picture can tell
    seen() {
      const e = window.__bcuEl; if (!e) return 'yes';
      for (let p = e; p; p = p.parentElement || (p.getRootNode && p.getRootNode().host)) if (+getComputedStyle(p).opacity < 0.05) return 'no';
      if (field(e) || !shown(e)) return 'yes';
      const rgb = s => { const m = s.match(/[\d.]+/g); return m ? m.map(Number) : [0, 0, 0, 0]; }, c = rgb(getComputedStyle(e).color); if (c.length > 3 && c[3] < 0.08) return 'look';
      const b = e.getBoundingClientRect(); let back = [255, 255, 255];
      for (const u of document.elementsFromPoint(b.left + b.width / 2, b.top + b.height / 2)) { const s = getComputedStyle(u), g = rgb(s.backgroundColor); if (s.backgroundImage !== 'none' || /^(IMG|CANVAS|VIDEO|SVG)$/i.test(u.tagName)) return 'yes'; if (g.length < 4 || g[3] > 0.5) { back = g; break; } }
      return Math.max(...[0, 1, 2].map(i => Math.abs(c[i] - back[i]))) < 24 ? 'look' : 'yes';
    },
    scrolls() { let n = document.scrollingElement && document.scrollingElement.scrollHeight > innerHeight + 40; for (const [e] of walk(document, 0, 0)) { if (n) break; if (e.scrollHeight > e.clientHeight + 40 && /auto|scroll/.test(getComputedStyle(e).overflowY)) n = true; } return !!n; },
    focus(clear) { const e = window.__bcuEl; if (!e) return null; e.focus(); if (clear) { if (e.select) e.select(); else if (e.isContentEditable) { const r = document.createRange(); r.selectNodeContents(e); const s = getSelection(); s.removeAllRanges(); s.addRange(r); } } return e.isContentEditable || field(e); },
    set(t) { const e = window.__bcuEl; if (!e || e.tagName !== 'INPUT' || !['range', 'date', 'time', 'datetime-local', 'month', 'week', 'color'].includes(e.type)) return null; e.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(e, t); e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); return { value: e.value, type: e.type, min: e.min, max: e.max }; },
    below(x, y) { let e = document.elementFromPoint(x, y); while (e && e.shadowRoot && e.shadowRoot.elementFromPoint(x, y) && e.shadowRoot.elementFromPoint(x, y) !== e) e = e.shadowRoot.elementFromPoint(x, y); for (; e; e = e.parentElement) { const o = getComputedStyle(e).overflowY; if ((o === 'auto' || o === 'scroll') && e.scrollHeight > e.clientHeight + 1) return { left: e.scrollHeight - e.clientHeight - e.scrollTop, high: e.clientHeight }; } const d = document.scrollingElement; return { left: d.scrollHeight - innerHeight - d.scrollTop, high: innerHeight }; },
    value() { const e = window.__bcuEl; return e ? (e.isContentEditable ? e.innerText : e.value) : null; },
    pick(t) { const e = window.__bcuEl; if (!e || e.tagName !== 'SELECT') return { error: 'not a drop-down' }; const k = norm(t); const o = [...e.options].find(o => norm(o.text) === k || norm(o.value) === k) || [...e.options].find(o => norm(o.text).includes(k)); if (!o) return { error: 'choices are: ' + [...e.options].map(o => o.text).slice(0, 30).join(' | ') }; e.value = o.value; e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); return { ok: o.text }; },
    at(x, y) { const e = hit(x, y); return e ? label(e) + ' <' + e.tagName.toLowerCase() + '>' : ''; },
    near(q) { const k = new Set(norm(q)); const out = new Map(); for (const [e] of walk(document, 0, 0)) { if (!e.matches(inter) || e.tagName === 'OPTION' || !vis(e)) continue; const n = label(e), c = new Set(n); let same = 0; for (const x of k) if (c.has(x)) same++; out.set(n, same / Math.max(k.size, c.size, 1)); if (out.size > 300) break; } return [...out].sort((a, b) => b[1] - a[1]).slice(0, 8).map(x => x[0]); },
    list() { const out = [], same = new Map(); for (const [e] of walk(document, 0, 0)) if (e.matches(inter) && vis(e)) same.set(label(e), (same.get(label(e)) || 0) + 1); for (const [e, ox, oy] of walk(document, 0, 0)) { if (!e.matches(inter) || !vis(e) || e.tagName === 'LABEL' || e.tagName === 'OPTION') continue; const [x, y, w, h] = box(e, ox, oy); if (x + w < 0 || y + h < 0 || x > innerWidth || y > innerHeight) continue; out.push(`${e.tagName.toLowerCase()}${e.type ? ':' + e.type : ''} "${label(e)}" @${Math.round(x + w / 2)},${Math.round(y + h / 2)}${same.get(label(e)) > 1 && around(e) ? ` by "${around(e).slice(0, 70)}"` : ''}${e.disabled ? ' disabled' : ''}${e.checked ? ' checked' : ''}`); if (out.length >= 120) break; } return out; },
    layout() { const vw = document.documentElement.clientWidth; const wide = []; if (document.documentElement.scrollWidth > vw + 1) for (const [e] of walk(document, 0, 0)) { const r = e.getBoundingClientRect(); if (r.right > vw + 1 && r.width > 0 && ![...e.children].some(c => c.getBoundingClientRect().right > vw + 1)) { wide.push(label(e) + ' <' + e.tagName.toLowerCase() + '> ends at ' + Math.round(r.right) + 'px'); if (wide.length > 4) break; } } const broken = [...document.images].filter(i => i.complete && !i.naturalWidth && i.src).map(i => i.src.slice(0, 120)).slice(0, 5); return { overflow: document.documentElement.scrollWidth - vw, wide, broken, height: document.documentElement.scrollHeight }; }
  };
  for (const t of ['mousedown', 'click', 'contextmenu']) window.addEventListener(t, ev => { const g = window.__bcu.got; if (g.length < 40) g.push([t, ev.composedPath()]); }, true);
})()
"""#
