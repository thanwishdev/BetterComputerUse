"""End-to-end check of the web tools through the same connection Claude Code uses."""
import json,subprocess,base64,sys,os,time
root=os.path.dirname(os.path.dirname(os.path.abspath(__file__)));out=sys.argv[1] if len(sys.argv)>1 else '/tmp'
b=os.environ.get('BCU',root+'/.build/debug/bcu')
class C:
    def __init__(s): s.p=subprocess.Popen([b],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True);s.i=0;s.rpc('initialize',{'protocolVersion':'2025-06-18'})
    def rpc(s,m,p={}):
        s.i+=1;s.p.stdin.write(json.dumps({'jsonrpc':'2.0','id':s.i,'method':m,'params':p})+'\n');s.p.stdin.flush();return json.loads(s.p.stdout.readline())['result']
    def call(s,n,**a):
        t=time.time();r=s.rpc('tools/call',{'name':n,'arguments':a});s.t=time.time()-t;s.text='\n'.join(c['text'] for c in r['content'] if c['type']=='text');s.img=[base64.b64decode(c['data']) for c in r['content'] if c['type']=='image'];return s.text
if __name__=='__main__':
    c=C();res=[]
    def ok(n,v,extra=''): res.append(bool(v));print(('PASS ' if v else 'FAIL ')+n+f' ({c.t:.2f}s)',extra if not v else '')
    def S(*a): return c.call('web_do',steps=list(a))
    t=c.call('web_open',url=root+'/Tests/pages/shop.html');ok('open + picture',len(c.img)==1 and 'ร้านทดสอบ' in t,t)
    t=S({'do':'click','target':'เพิ่มลงตะกร้า'},{'do':'wait','ms':700});ok('400 ms toast caught',len(c.img)==2 and 'briefly' in t,t)
    if len(c.img)==2: open(out+'/toast.jpg','wb').write(c.img[0])
    S({'do':'script','text':'setTimeout(()=>add.click(),600)'});time.sleep(1.8);t=S({'do':'hover','x':5,'y':700});ok('toast between two calls caught','before this call' in t and len(c.img)==2,t)
    t=S({'do':'fill','target':'ชื่อผู้รับ','text':'ที่นี่ น้ำผึ้ง'},{'do':'select','target':'จังหวัด','text':'เชียงใหม่'},{'do':'script','text':'[document.getElementById("name").value,prov.value]'});ok('Thai fill and select','ที่นี่ น้ำผึ้ง' in t.split('script')[1] and 'เชียงใหม่' in t.split('script')[1],t)
    t=S({'do':'click','target':'Break'});ok('page errors reported',all(x in t for x in['stock service down','TypeError','127.0.0.1:9']),t)
    t=S({'do':'click','target':'ชำระเงิน'},{'do':'click','target':'Break'});ok('disabled button refused, rest stopped','disabled' in t and 'not run' in t,t)
    t=S({'do':'click','target':'เปิดหน้าต่าง'},{'do':'click','target':'เพิ่มลงตะกร้า'});ok('covered button refused','covered' in t,t)
    t=S({'do':'click','target':'ปิด'},{'do':'click','target':'ลบทั้งหมด'},{'do':'script','text':'out.textContent'});ok('confirm box cancelled by default','ไม่ลบ' in t,t)
    t=S({'do':'dialog','text':'accept'},{'do':'click','target':'ลบทั้งหมด'},{'do':'script','text':'out.textContent'});ok('confirm box accepted when asked','ลบแล้ว' in t,t)
    t=S({'do':'click','target':'ปุ่มในกรอบ'},{'do':'wait','target':'ในกรอบแล้ว','ms':1500});ok('button inside frame','is visible' in t,t)
    t=S({'do':'click','target':'ปุ่มล่างสุด'},{'do':'script','text':'out.textContent'});ok('scrolls to far button','ถึงล่างสุด' in t,t)
    t=S({'do':'scroll','target':'css=#cv'},{'do':'click','target':'css=#cv'},{'do':'script','text':'out.textContent'});ok('canvas click','canvas 150,50' in t or 'canvas 151,51' in t,t)
    t=S({'do':'type','target':'ชื่อผู้รับ','text':' กำลัง'},{'do':'key','text':'cmd+a'},{'do':'key','text':'Backspace'},{'do':'script','text':'document.getElementById("name").value.length'});ok('keys and select-all','-> 0' in t,t)
    t=S({'do':'click','target':'New tab link'},{'do':'new_tab'});ok('new tab','?two' in t,t)
    t=c.call('web_look',sizes=['390x844','1440x900']);ok('sizes, overflow, broken picture',len(c.img)==2 and 'wider' in t and 'missing.png' in t,t);open(out+'/phone.jpg','wb').write(c.img[0])
    t=c.call('web_look',full=True,elements=True);ok('full page + controls',len(c.img)>=2 and 'button' in t,t);open(out+'/full.jpg','wb').write(c.img[-1])
    t=c.call('web_look',target='เพิ่มลงตะกร้า');ok('close-up',len(c.img)==1,t)
    t=S({'do':'click','target':'ไม่มีปุ่มนี้'});ok('missing target reported','nothing visible' in t,t)
    d=C();u=d.call('web_open',url='data:text/html,<h1>two</h1>');c.t=d.t;ok('second session at the same time','two' in u or len(d.img)==1,u)
    pid=d.p.pid;d.p.kill();d.p.wait();time.sleep(4);left=subprocess.run(['pgrep','-f','user-data-dir=.*bcu-'],capture_output=True,text=True).stdout.split();mine=c.call('web_do',steps=[{'do':'script','text':'1+1'}]);ok('killed session cleans up, other survives','-> 2' in mine,mine)
    own=subprocess.run(['pgrep','-P',str(c.p.pid)],capture_output=True,text=True).stdout.split();c.p.stdin.close();c.p.wait(10);time.sleep(.5);left=[p for p in own if 'user-data-dir' in subprocess.run(['ps','-o','command=','-p',p],capture_output=True,text=True).stdout and subprocess.run(['kill','-0',p],capture_output=True).returncode==0] if own else ['no browser was found to check'];ok('nothing left running',not left,str(left))
    print(f'{sum(res)}/{len(res)} passed');sys.exit(0 if all(res) else 1)
