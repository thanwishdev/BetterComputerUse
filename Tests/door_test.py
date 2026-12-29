"""door_test.py : the helper must stay reachable when its socket file is taken away, and must not take away another's."""
import os,subprocess,time,tempfile,signal
B=os.environ.get('BCU',os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','.build','release','bcu'))
P=tempfile.mkdtemp(prefix='bcud',dir='/tmp')+'/d.sock'; E={**os.environ,'BCU_SOCKET':P}; ok=n=0
def check(what,v):
    global ok,n; n+=1; ok+=bool(v); print('ok  ' if v else 'FAIL',what)
def until(f,s=6):
    t=time.time()
    while time.time()-t<s:
        if f(): return True
        time.sleep(.05)
    return False
start=lambda:subprocess.Popen([B,'engine'],env=E,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
a=start(); check('the helper opens its door',until(lambda:os.path.exists(P)))
os.unlink(P); check('it opens a new one when the door is taken away',until(lambda:os.path.exists(P)))
os.unlink(P); b=start(); until(lambda:os.path.exists(P)); time.sleep(3)      # a second copy got the door in between
i=os.stat(P).st_ino; first=a if b.poll() is None else None
if first: a.send_signal(signal.SIGTERM); a.wait(5); check('a copy that ends leaves the door of the other alone',os.path.exists(P) and os.stat(P).st_ino==i)
else: check('the second copy ends by itself and the door stays',os.path.exists(P))
for x in(a,b):
    if x.poll() is None: x.send_signal(signal.SIGTERM); x.wait(5)
check('the last one takes its own door away',not os.path.exists(P)); print(f'{ok}/{n} passed'); raise SystemExit(ok!=n)
