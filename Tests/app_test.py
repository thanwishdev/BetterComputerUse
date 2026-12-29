"""End-to-end check of the Mac app tools on a test window that stays behind other windows."""
import threading,signal,os,sys,time,subprocess,tempfile
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from web_test import C,root,b
out=sys.argv[1] if len(sys.argv)>1 else '/tmp'
d=tempfile.mkdtemp(prefix='bcut');os.environ.setdefault('BCU_SOCKET',d+'/e.sock');log=d+'/log';open(log,'w').close()
subprocess.run([root+'/Tests/build.sh', root+'/Tests/target/main.swift', d+'/BCUTarget'],check=True)
subprocess.run(['swiftc','-O',root+'/Tests/target/watch.swift','-o',d+'/watch'],check=True)
T=subprocess.Popen([d+'/BCUTarget',log],stderr=subprocess.DEVNULL);A=str(T.pid);time.sleep(1)
mouse=lambda:subprocess.run(['osascript','-l','JavaScript','-e','ObjC.import("AppKit");const p=$.NSEvent.mouseLocation;const f=$.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;p.x+","+p.y+"|"+f'],capture_output=True,text=True).stdout.strip()
c=C();res=[];L=lambda:open(log).read()
def ok(n,v,e=''): res.append(bool(v));print(('PASS ' if v else 'FAIL ')+n+f' ({c.t:.2f}s)',e if not v else '')
def S(*a): return c.call('app_do',app=A,steps=list(a))
try:
    m0=mouse();W=subprocess.Popen([d+'/watch'],stdout=subprocess.PIPE,text=True)
    t=c.call('app_look',app=A,elements=True);ok('see a covered window',len(c.img)==1 and 'บันทึก' in t,t);c.img and open(out+'/app.jpg','wb').write(c.img[0])
    t=S({'do':'click','target':'บันทึก'},{'do':'wait','ms':700});ok('press button, 350 ms message caught','save' in L() and 'Appeared briefly' in t,t);c.img and open(out+'/apptoast.jpg','wb').write(c.img[0])
    t=S({'do':'fill','target':'ชื่อ','text':'ที่นี่ น้ำผึ้ง'});time.sleep(.4);ok('Thai fill','field=ที่นี่ น้ำผึ้ง|' in L(),t)
    t=S({'do':'fill','target':'รหัสผ่าน','text':'x'});ok('password field refused','password field' in t and 'secret=1' not in L(),t)
    t=S({'do':'click','target':'ปิดใช้งาน'});ok('disabled button refused','disabled' in t,t)
    t=S({'do':'click','x':460,'y':112});ok('click custom-drawn area','canvas 140,' in L(),t+L())
    n=L().count('canvas');t=S({'do':'double_click','x':400,'y':100});ok('double click','x2' in L(),L())
    t=S({'do':'drag','x':350,'y':80,'to_x':550,'to_y':150});ok('drag','up 230,' in L(),L())
    t=S({'do':'drag','x':350,'y':80,'to_x':550,'to_y':150,'button':'right'});ok('drag with the right button turns by the whole way','turned 200,70' in L(),L()[-200:])
    t=S({'do':'scroll','x':300,'y':330,'dy':600});time.sleep(.6);ok('scroll in background',any('scroll=%d'%i in L() for i in range(100,1200)),L()[-300:])
    t=S({'do':'menu','text':'File > ส่งออก'});ok('menu','menu' in L(),t)
    k=[int(x.split('len=')[1]) for x in L().split('\n') if 'len=' in x][-1];t=S({'do':'type','target':'บันทึกย่อ','text':'กำลัง'});time.sleep(.4);k2=[int(x.split('len=')[1]) for x in L().split('\n') if 'len=' in x][-1];ok('type into text area',k2>k,t)
    t=c.call('app_look',app=A,zoom=[0,30,300,120]);ok('close-up',len(c.img)==1,t);c.img and open(out+'/appzoom.jpg','wb').write(c.img[0])
    e=C();u=e.call('app_look',app=A);c.t=e.t;ok('second session at the same time',len(e.img)==1,u);t=S({'do':'click','target':'บันทึก'},{'do':'wait','ms':600});ok('first session still sees brief things','Appeared briefly' in t,t)
    t=c.call('app_look',app='Passwords');ok('password app off limits','off limits' in t or 'not running' in t,t)
    S({'do':'wait','ms':1});t=S({'do':'click','target':'บันทึก'},{'do':'wait','ms':800});ok('only the changed part comes back','Now (' not in t and 'pid '+A in t and ('Changed' in t or 'Nothing visible changed' in t),t)
    t=S({'do':'check','text':'ปิดใช้งาน'},{'do':'check','text':'ไม่มีคำนี้','ms':200});ok('check words','is there' in t and 'It says:' in t,t)
    open(d+'/log2','w').close();T2=subprocess.Popen([d+'/BCUTarget',d+'/log2'],stderr=subprocess.DEVNULL)
    for _ in range(12):
        time.sleep(.4);t=c.call('app_look',app='BCUTarget')
        if '2 copies' in t: break
    ok('two copies: never guesses','2 copies' in t and str(T2.pid) in t,t)
    os.utime(d+'/BCUTarget');t=c.call('app_look',app=A);ok('old build warned about','OLD version' in t,t)
    c.call('app_look',app=str(T2.pid));threading.Timer(.5,lambda:T2.send_signal(signal.SIGTRAP)).start();t=c.call('app_do',app=str(T2.pid),steps=[{'do':'wait','ms':1500}]);ok('crash reported','THE APP QUIT' in t,t);print('   ',t[:500].replace(chr(10),' / '))
    m1=mouse();W.terminate();w=W.communicate()[0].strip();c.t=0;ok('no mouse event of ours reached the screen',w.endswith('ours=0'),w);ok('front app never became the test window',str(T.pid)!=m1.split('|')[1],m1)
finally:
    T.kill();c.p.stdin.close();subprocess.run(['pkill','-f','bcu engine'])
print(f'{sum(res)}/{len(res)} passed');sys.exit(0 if all(res) else 1)
