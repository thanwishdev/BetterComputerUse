"""rights_test.py : the pages where programs get their permissions can be read, but not changed. System Settings is opened hidden; if it is open already, it is left alone."""
import os,subprocess,json,time,sys
H=os.path.dirname(os.path.abspath(__file__)); B=os.environ.get('BCU',os.path.join(H,'..','.build','release','bcu')); ok=n=0
if subprocess.run(['pgrep','-x','System Settings'],capture_output=True).returncode==0: print('System Settings is in use, nothing tested\n0/0 passed'); sys.exit()
def check(what,v,why=''):
    global ok,n; n+=1; ok+=bool(v); print('ok  ' if v else 'FAIL',what,'' if v else why)
s=subprocess.Popen([B,'mcp'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,env={**os.environ,'BCU_SOCKET':f'/tmp/bcur{os.getpid()}.sock'}); i=0
def rpc(m,p):
    global i; i+=1; s.stdin.write(json.dumps(dict(jsonrpc='2.0',id=i,method=m,params=p))+'\n'); s.stdin.flush()
    while True:
        r=json.loads(s.stdout.readline())
        if r.get('id')==i: return r
def do(*st): return ' '.join(c.get('text','') for c in rpc('tools/call',dict(name='app_do',arguments=dict(app='com.apple.systempreferences',steps=list(st),picture='none')))['result']['content'])
def page(u): subprocess.run(['open','-g','-j','x-apple.systempreferences:'+u]); time.sleep(3)
rpc('initialize',dict(protocolVersion='2025-06-18',capabilities={},clientInfo=dict(name='t',version='1'))); no='Only the person may change'
try:
    for name,u in(('accessibility','com.apple.preference.security?Privacy_Accessibility'),('screen recording','com.apple.preference.security?Privacy_ScreenCapture')):
        page(u)
        for st in(dict(do='click',target='nothing here'),dict(do='key',text='space'),dict(do='type',text='x')): t=do(st); check(f"{st['do']} on the page for {name} is refused",no in t,t[:300])
    page('com.apple.Displays-Settings.extension'); t=do(dict(do='click',target='nothing here')); check('another page is not refused',no not in t,t[:300])
finally: s.kill(); subprocess.run(['pkill','-x','System Settings'])
print(f'{ok}/{n} passed'); sys.exit(ok!=n)
