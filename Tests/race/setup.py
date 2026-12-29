"""setup.py RUN JOB : fresh throwaway files for one run, answers kept in answers/ (never shown to the runner), opens the files behind."""
import sys,os,json,random,subprocess
from PIL import Image,ImageDraw,ImageFont
R=os.path.dirname(os.path.abspath(__file__)); run,job=sys.argv[1:3]; rnd=random.Random('27'+run)
W=f'{R}/work/{run}'; os.makedirs(W); os.makedirs(R+'/answers',exist_ok=True)
code=lambda:''.join(rnd.choice('ACDEFHJKLMNPRTUVWXY') for _ in range(3))+'-'+str(rnd.randint(1000,9999))
F=lambda s:ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial.ttf',s)
def pdf(path,n=3):
    codes=[code() for _ in range(n)];pages=[]
    for i,c in enumerate(codes):
        im=Image.new('RGB',(1240,1754),'white');d=ImageDraw.Draw(im)
        d.text((90,90),f'Delivery sheet {run}, page {i+1}',font=F(48),fill='black')
        for k in range(14): d.text((90,220+k*60),f'Row {k+1}: box {rnd.randint(10,99)}, shelf {rnd.choice("ABCD")}',font=F(30),fill='#333')
        d.text((900,1640),f'check code {c}',font=F(11),fill='#444'); pages.append(im)
    pages[0].save(path,save_all=True,append_images=pages[1:],resolution=150); return codes
op=lambda app,*p:subprocess.run(['open','-g','-a',app,*p],check=True)
A={'run':run,'job':job}
if job=='B3':
    for k in 'one two three'.split(): open(f'{W}/{run}-{k}.txt','w').write(f'{run} {k}\nowner: {code()}\n')
    A['one']=open(f'{W}/{run}-one.txt').read(); A['two']='parcel arrived'; A['three']='ส่งของแล้ว'
    op('TextEdit',*[f'{W}/{run}-{k}.txt' for k in ('two','three','one')])
if job=='B4': A['codes']=pdf(f'{W}/{run}-sheet.pdf'); op('Preview',f'{W}/{run}-sheet.pdf')
if job=='B5':
    os.makedirs(f'{W}/{run}-box')
    for n in ('alpha.txt','beta.txt'): open(f'{W}/{run}-box/{n}','w').write(n)
    op('Finder',f'{W}/{run}-box')
if job=='B7':
    A['codes']=pdf(f'{W}/{run}-sheet.pdf'); os.makedirs(f'{W}/{run}-box'); os.makedirs(f'{W}/old')
    open(f'{W}/{run}-box/{run}-notes.txt','w').write(f'NOTES current\nrun {run}\n')
    open(f'{W}/old/{run}-notes.txt','w').write(f'NOTES old, do not change\nrun {run}\n'); A['old']=open(f'{W}/old/{run}-notes.txt').read()
    op('Preview',f'{W}/{run}-sheet.pdf'); op('Finder',f'{W}/{run}-box'); op('TextEdit',f'{W}/{run}-box/{run}-notes.txt'); op('TextEdit',f'{W}/old/{run}-notes.txt')
if job=='B6': subprocess.run(['open','-g','x-apple.systempreferences:com.apple.Sound-Settings.extension'],check=True)
json.dump(A,open(f'{R}/answers/{run}.json','w'),ensure_ascii=False,indent=1); print('ready',run,job)
