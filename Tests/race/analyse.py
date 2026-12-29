# analyse.py : runs.txt + transcripts -> runs.jsonl, calls.jsonl and a table on screen
import json,os,statistics as st,collections
from datetime import datetime
os.chdir(os.path.dirname(os.path.abspath(__file__)))
S=os.environ['SUBAGENTS']+'/agent-%s.jsonl'      # folder with the transcripts of the session's helpers: ~/.claude/projects/<project>/<session>/subagents
ts=lambda s:datetime.fromisoformat(s.replace('Z','+00:00')).timestamp()
hm=lambda t:datetime.fromtimestamp(t).strftime('%H:%M:%S')
loads={}
for l in open('load.log'):
    p=l.split()
    if len(p)>2 and p[2].startswith('load='): loads[p[1]]=l.split('load=')[1].split(' games')[0].strip()
R=[];C=[]
for order,l in enumerate(open('runs.txt'),1):
    p=l.split(None,5); rid,job,tool,ag,ok=p[:5]; note=p[5].strip() if len(p)>5 else ''
    if not os.path.exists(S%ag): continue
    use={};iv=[];seen={};t=[];err=img=chars=0;model=None
    for l in open(S%ag,errors='ignore'):
        j=json.loads(l)
        if 'timestamp' not in j: continue
        t.append(ts(j['timestamp'])); m=j.get('message') or {}
        if m.get('usage'): seen[m['id']]=m['usage']; model=m.get('model') or model
        c=m.get('content')
        if not isinstance(c,list): continue
        for x in c:
            if x.get('type')=='tool_use': use[x['id']]=(x['name'],t[-1],x['input'])
            elif x.get('type')=='tool_result' and x['tool_use_id'] in use:
                n,a,inp=use[x['tool_use_id']]
                if 'computer-use__' not in n: continue
                r=x.get('content'); r=[{'type':'text','text':r}] if isinstance(r,str) else (r or [])
                txt='\n'.join(y.get('text','') for y in r if y.get('type')=='text')
                pics=[len((y.get('source') or {}).get('data','')) for y in r if y.get('type')=='image']
                iv.append((a,t[-1])); err+=bool(x.get('is_error')); img+=len(pics); chars+=len(txt)
                C.append(dict(run=rid,at=hm(a),tool=tool,call=n.split('__')[-1],input=inp,ms=round((t[-1]-a)*1000),error=bool(x.get('is_error')),reply=txt[:500],reply_letters=len(txt),pictures_base64_letters=pics))
    if not iv: continue
    iv.sort();ins=e0=0
    for a,b in iv: ins+=max(0,b-max(a,e0));e0=max(e0,b)
    s=lambda k:sum((u.get(k) or 0) for u in seen.values()); wall=t[-1]-t[0]
    R.append(dict(id=rid,tool=tool,job=job,order=order,agent=ag,model=model,effort='same for all (session setting)',start=hm(t[0]),end=hm(t[-1]),finished=ok=='yes',correct_on_check=ok=='yes',note=note,seconds=round(wall,1),seconds_in_tools=round(ins,1),seconds_thinking=round(wall-ins,1),turns=len(seen),calls=len(iv),errors=err,pictures=img,letters_returned=chars,tokens=dict(output=s('output_tokens'),input=s('input_tokens'),cache_write=s('cache_creation_input_tokens'),cache_read=s('cache_read_input_tokens')),units=round((s('output_tokens')*5+s('input_tokens')+s('cache_creation_input_tokens')*2+s('cache_read_input_tokens')*.1)/1e6,3),load=loads.get(rid,'')))
for f,d in (('runs.jsonl',R),('calls.jsonl',C)):
    with open(f,'w') as h:
        for x in d: h.write(json.dumps(x,ensure_ascii=False)+'\n')
print(len(R),'runs',len(C),'calls')
for job in dict.fromkeys(r['job'] for r in R):
    for tool in ('BCU','CU'):
        g=[r for r in R if r['job']==job and r['tool']==tool]
        if g: print(f"{job:6}{tool:4} n={len(g)} done {sum(r['finished'] for r in g)} | s {sorted(round(r['seconds']) for r in g)} med {st.median(r['seconds'] for r in g):.0f} | in tools {st.median(r['seconds_in_tools'] for r in g):.1f} think {st.median(r['seconds_thinking'] for r in g):.1f} | calls {st.median(r['calls'] for r in g):.0f} turns {st.median(r['turns'] for r in g):.0f} pics {st.median(r['pictures'] for r in g):.0f} letters {st.median(r['letters_returned'] for r in g):.0f} units {st.median(r['units'] for r in g):.3f} err {sum(r['errors'] for r in g)}")
