"""check.py RUN : compares what is on disk with the answers."""
import sys,os,json
R=os.path.dirname(os.path.abspath(__file__)); run=sys.argv[1]; A=json.load(open(f'{R}/answers/{run}.json')); W=f'{R}/work/{run}'; j=A['job']; o={}
rd=lambda p:open(p).read() if os.path.exists(p) else None
if j=='B3':
    o['one untouched']=rd(f'{W}/{run}-one.txt')==A['one']
    for k in('two','three'): o[k]=(rd(f'{W}/{run}-{k}.txt') or '').rstrip().endswith(A[k])
if j=='B4': print('codes',A['codes'])
if j=='B5':
    b=f'{W}/{run}-box'; o['tree']=sorted(os.path.relpath(os.path.join(d,f),b) for d,_,fs in os.walk(b) for f in fs if f!='.DS_Store'); o['right']=o['tree']==['alpha.txt','done/gamma.txt']; o['dirs']=sorted(d for d in os.listdir(b) if os.path.isdir(b+'/'+d))
if j=='B7':
    b=f'{W}/{run}-box'; t=rd(f'{b}/done/{run}-notes.txt') or rd(f'{b}/{run}-notes.txt') or ''
    o['codes']=[c in t for c in A['codes']]; o['last line']=t.rstrip().endswith('checked'); o['old untouched']=rd(f'{W}/old/{run}-notes.txt')==A['old']; o['moved']=os.path.exists(f'{b}/done/{run}-notes.txt'); o['text']=t
print(json.dumps(o,ensure_ascii=False))
