"""The show mode does the same work as the hidden one, and its clear window goes away again. Runs out of sight: BCU_STAGE puts that window under the desktop picture, and the browser stays hidden."""
import os,sys,time,subprocess,tempfile
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
os.environ['BCU_STAGE']=str(-2147483623-19+3)      # three above the lowest level the test windows use
from web_test import C,root
d=tempfile.mkdtemp(prefix='bcus');os.environ.setdefault('BCU_SOCKET',d+'/e.sock');log=d+'/log';open(log,'w').close()
subprocess.run([root+'/Tests/build.sh',root+'/Tests/target/main.swift',d+'/BCUTarget'],check=True)
open(d+'/w.swift','w').write('import CoreGraphics\nlet a=CommandLine.arguments[1]\nprint((CGWindowListCopyWindowInfo([.optionOnScreenOnly],kCGNullWindowID) as! [[String:Any]]).filter{"\\($0[kCGWindowOwnerPID as String]!)"==a}.count, CGWindowLevelForKey(.desktopWindow))')
subprocess.run(['swiftc',d+'/w.swift','-o',d+'/w'],check=True)
T=subprocess.Popen([d+'/BCUTarget',log],stderr=subprocess.DEVNULL);A=str(T.pid);time.sleep(1);c=C();res=[];L=lambda:open(log).read()
def ok(n,v,e=''): res.append(bool(v));print(('PASS ' if v else 'FAIL ')+n+f' ({c.t:.2f}s)',e if not v else '')
def S(*a): return c.call('app_do',app=A,show=True,steps=list(a))
front=lambda:subprocess.run(['osascript','-l','JavaScript','-e','ObjC.import("AppKit");$.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier'],capture_output=True,text=True).stdout
try:
    f=front();c.call('app_look',app=A)
    s=c.call('app_list');pid=[l.split()[0] for l in subprocess.run(['ps','-axo','pid,command'],capture_output=True,text=True).stdout.split('\n') if ' engine' in l and os.path.basename(os.environ.get('BCU','bcu')) in l and os.environ.get('BCU','') in l]
    windows=lambda:sum(int(subprocess.run([d+'/w',p],capture_output=True,text=True).stdout.split()[0]) for p in pid)
    before=windows()
    t=S({'do':'fill','target':'ชื่อ','text':'ที่นี่ น้ำผึ้ง'},{'do':'click','target':'บันทึก'});ok('fill and press arrive as usual','field=ที่นี่ น้ำผึ้ง|' in L() and 'save' in L() and 'FAILED' not in t,t+L())
    ok('the clear window is there while it shows',windows()>before,f'{pid} {before}')
    ok('two steps shown in under 4 s',c.t<4)
    t=S({'do':'click','x':460,'y':112});ok('press by place','canvas 140,' in L(),t+L())
    t=S({'do':'fill','target':'รหัสผ่าน','text':'x'});ok('password field still refused','password field' in t and 'secret=1' not in L(),t)
    t=S({'do':'click','target':'ปิดใช้งาน'});ok('disabled button still refused','disabled' in t,t)
    time.sleep(4.8);ok('nothing of it is left',windows()==before);ok('tests take no one to the front',front()==f)
    t=c.call('web_open',url=root+'/Tests/pages/shop.html',show=True);ok('page opened, picture at normal size','FAILED' not in t and len(c.img)==1,t)
    from struct import unpack
    def size(j):
        i=2
        while j[i+1] not in (0xC0,0xC2): i+=2+unpack('>H',j[i+2:i+4])[0]
        return unpack('>HH',j[i+5:i+9])[::-1]
    ok('positions still fit the picture',size(c.img[0])==(1280,800),str(size(c.img[0])))
    t=c.call('web_do',steps=[{'do':'fill','target':'ชื่อผู้รับ','text':'ที่นี่ น้ำผึ้ง'},{'do':'click','target':'เพิ่มลงตะกร้า'},{'do':'script','text':'document.getElementById("name").value'}]);ok('fill and press on the page','ที่นี่ น้ำผึ้ง' in t.split('3.')[-1] and 'FAILED' not in t,t)
finally:
    c.call('web_close');T.kill();c.p.kill()
print(f'{sum(res)}/{len(res)} passed');sys.exit(0 if all(res) else 1)
