"""Speed must not cost correctness: late answers, late windows, resizes, two sessions, and a drawn game. About 40 seconds. NEW=0 leaves out what older builds do not have."""
import os,sys,time,subprocess,tempfile
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from web_test import C,root
d=tempfile.mkdtemp(prefix='bcus');os.environ.setdefault('BCU_SOCKET',d+'/e.sock');open(d+'/log','w').close();new=os.environ.get('NEW')!='0'
subprocess.run([root+'/Tests/build.sh', root+'/Tests/target/stage.swift', d+'/BCUStage'],check=True)
T=subprocess.Popen([d+'/BCUStage',d+'/log'],stderr=subprocess.DEVNULL);A=str(T.pid);time.sleep(1.2);c=C();c.call('app_list');
F=os.path.expanduser('~/Library/Application Support/BetterComputerUse/reader-ready')
for _ in range(60 if new else 0): # a new build prepares its word reader once
    if os.path.exists(F) and os.path.getmtime(F)>=os.path.getmtime(os.environ['BCU']): break
    time.sleep(.5)
res=[];L=lambda:open(d+'/log').read()
def ok(n,v,e=''): res.append(bool(v));print(('PASS ' if v else 'FAIL ')+n+f' ({c.t:.2f}s)',str(e)[:700] if not v else '',flush=True)
def S(*a,**k): return c.call('app_do',app=A,steps=list(a),**k)
B=lambda t:{'do':'click','target':t}
P=lambda x,y:{'do':'click','x':x,'y':y}
def pic(f): # the picture below the title bar, where macOS shows its capture badge
    subprocess.run(['sips','-s','format','bmp',f,'--out',f+'.bmp'],stdout=subprocess.DEVNULL);b=open(f+'.bmp','rb').read();o=int.from_bytes(b[10:14],'little');w=int.from_bytes(b[18:22],'little');h=int.from_bytes(b[22:26],'little',signed=True);r=(w*b[28]//8+3)//4*4
    return b[o:o+(h-56)*r] if h>0 else b[o+56*r:]
def same(): # the picture that came back is the one that stays
    f=d+'/now.jpg';time.sleep(.45);c2=c.t;c.call('app_look',app=A,save_to=f);c.t=c2;p,q=pic(f),pic(d+'/a.jpg');return len(p)==len(q) and sum(abs(x-y)>40 for x,y in zip(p[::3],q[::3]))<30
try:
    t=c.call('app_look',app=A);ok('see it','Stage' in t,t)
    for ms in (0,50,150,250):
        hits=0
        for _ in range(4): t=S(B(f'late {ms}'),save_to=d+'/a.jpg');hits+=same()
        ok(f'answer after {ms} ms is in the picture, 4 of 4',hits==4,f'{hits} of 4')
    hits=0
    for _ in range(4): S(B('two'),save_to=d+'/a.jpg');hits+=same()
    ok('not the half-finished picture, 4 of 4',hits==4,f'{hits} of 4')
    n=L().count('answer');S(*[B('late 0')]*8);ok('8 presses in a row all arrive',L().count('answer')-n==8,L().count('answer')-n)
    # events and direct presses must not overtake each other in a slow app; positions: title bar about 32 high
    for row in (2,0,3): t=S(P(560,52+row*20+10),P(445,118));ok(f'row {row} chosen, then deleted',L().strip().split('\n')[-1]==f'delete row {row}',L()[-120:]+t)
    for ms in (100,250):
        t=S(B(f'win {ms}'));ok(f'window opening after {ms} ms is shown',f'another window, "W{ms}"' in t and c.img,t)
        t=S(B(f'ปิด W{ms}'));ok('  pressed in it exactly once',L().count(f'closed W{ms}')==1 and 'FAILED' not in t,t)
        c.call('app_look',app=A)
    t=S(B('alert'));ok('alert is shown',L().count('alert\n')==1 and 'another window' in t,t);t=S(B('Yes'));ok('  answered once',L().count('alert closed')==1,t+L()[-80:])
    c.call('app_look',app=A)
    if new:
        o=C();o.call('app_look',app=A);S(B('late 0'));o.call('app_look',app=A);t=S({'do':'wait','ms':1});u=o.call('app_do',app=A,steps=[{'do':'wait','ms':1}]);S(B('late 0'));u=o.call('app_do',app=A,steps=[{'do':'wait','ms':1}]);ok('two sessions: each hears what changed since its own picture','Changed' in u or 'Now (' in u,u);o.p.stdin.close()
        t=S(B('ask'));ok('press that opens an alert and blocks: shown, pressed once',L().count('ask\n')==1 and 'another window' in t,t);t=S(B('Sure'));ok('  answered once',L().count('ask closed')==1,t);c.call('app_look',app=A)
        S(B('slow'));t=S(B('born'));ok('button that appears after a second is found, and its press seen',L().count('born pressed')==1 and 'FAILED' not in t,t)
        S(B('spin'));time.sleep(.8);hits=0
        for _ in range(3): n=L().count('answer');t=S(B('late 150'),save_to=d+'/a.jpg');k=L().count('answer');hits+=k==n+1 and 'Changed' in t
        ok('late answer beside a spinner, 3 of 3',hits==3,f'{hits} of 3 '+t);S(B('spin'))
        S(B('win 100'));t=S(B('ปิด W100'),window='W100');ok('closed by its own button, asked by title: the other window is shown','Stage' in t and 'another window' in t,t)
        c.call('app_look',app=A);S(B('play'));c.call('app_look',app=A)
        g=lambda x,y:P(20+x,32+400-220+y)     # a place in the game
        t=S(g(150,100),{'do':'wait','seen':'Level 1','area':[20,212,300,60],'ms':6000},g(150,150),{'do':'wait','seen':'ชนะแล้ว','ms':6000});ok('drawn game: start, wait for the level, jump, won, in one call','jump' in L() and 'miss' not in L() and 'FAILED' not in t,t+L()[-100:])
        t=S({'do':'check','seen':'Level 2'},g(150,100));ok('not seen: stops, says what it read','FAILED' in t and 'later step' in t and 'ชนะ' in t,t)
        S(B('play'));c.call('app_look',app=A);t=S({'do':'check','area':[110,292,120,40]},g(150,100),{'do':'wait','area':[20,212,300,200],'ms':600});ok('area as before: goes on','looks as in the last' in t and L().count('start')==2,t)
        S(B('play'));c.call('app_look',app=A);o=C();m=len(L());u=o.call('app_do',app=A,steps=[g(150,100)]);time.sleep(1.2);n=len(L());t=S({'do':'check','area':[110,292,120,40]},g(150,100));ok('area changed since my picture: stops, presses nothing','no longer looks' in t and 'miss' not in L()[n:] and 'start' not in L()[n:],f'{t[:250]} | the other session was told: {u[:200]} | the game noted: {L()[m:n].split()}, then {L()[n:].split()}');o.p.stdin.close()
        S({'do':'wait','ms':1},save_to=d+'/a.jpg');c.call('app_look',app=A,save_to=d+'/b.jpg');t=S({'do':'wait','ms':1});ok('moving game does not hold up the answer',pic(d+'/a.jpg')!=pic(d+'/b.jpg') and c.t<.75,c.t)
        S(B('play'));c.call('app_look',app=A);t=S({'do':'wait','area':[20,212,300,200],'ms':500});ok('nothing changes: says so','did not change' in t,t)
        t=S(B('grow'),P(445,118));n=L().count('delete');ok('window grew inside a call: old position refused','no longer fit' in t and L().count('delete')==3,t)
        t=S(B('grow'));f=d+'/g.jpg';u=c.call('app_look',app=A);q=open(f,'wb');q.write(c.img[0]);q.close();z=subprocess.run(['sips','-g','pixelWidth','-g','pixelHeight',f],capture_output=True,text=True).stdout.split();ok('picture after growing has the new size','800x512' in u and z[-3]=='800' and z[-1]=='512',u+str(z))
        s=C();s.call('app_look',app=A);c.call('app_do',app=A,steps=[B('grow')]);t=s.call('app_do',app=A,steps=[P(445,118)]);ok('window grew since my picture: refused with a new one','Nothing was done' in t and len(s.img)==1 and L().count('delete')==3,t);s.p.stdin.close()
finally:
    T.kill();c.p.stdin.close();print(f'{sum(res)}/{len(res)} passed')
sys.exit(sum(res)!=len(res))      # not inside finally: a crash must not count as a pass
