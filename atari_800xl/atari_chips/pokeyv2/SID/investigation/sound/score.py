# The sounds, as SID register writes. First line: length in ticks, then "tick address value"
import math
TICK=58333333/57; FR=round(TICK/50)
def f(midi): return round(440*2**((midi-69)/12)*2**24/TICK)
class Part:
    def __init__(s): s.w=[]; s.fr=0; s.last={}
    def r(s,a,v,force=False):
        v&=255
        if force or s.last.get(a)!=v: s.w.append((s.fr*FR+200,a,v)); s.last[a]=v
    def note(s,v,m): x=f(m); s.r(7*v,x); s.r(7*v+1,x>>8)
    def pw(s,v,p): s.r(7*v+2,p); s.r(7*v+3,p>>8)
    def env(s,v,ad,sr): s.r(7*v+5,ad); s.r(7*v+6,sr)
    def ctl(s,v,c): s.r(7*v+4,c)
def solo(wave):
    p=Part(); p.r(24,15); p.r(23,0); p.env(0,0x08,0xa6)
    notes=[(m,13) for m in (33,40,45,48,52,57,60,64,69,72)]+[(45,75),(57,75)]
    n=0
    for m,l in notes:
        p.note(0,m)
        for i in range(l):
            t=n/280; pw=int(0x100+0xc00*abs((2*t)%2-1))   # slow sweep
            p.pw(0,pw); p.ctl(0,wave<<4|(1 if i<l-3 else 0)); p.fr+=1; n+=1
    p.fr+=15; return p
def tune():
    p=Part(); p.r(24,0x1f); p.r(23,0x41); p.r(21,0)
    p.env(0,0x09,0x84); p.env(1,0x0a,0x65); p.env(2,0x18,0xa8)
    chords=[(33,(57,60,64)),(29,(57,60,65)),(36,(55,60,64)),(31,(55,59,62))]*2
    bass=[0,0,12,0,0,12,0,7,0,0,12,0,10,12,7,12]
    lead=[(69,6),(72,2),(71,4),(67,4),(69,6),(65,2),(64,8),(67,6),(72,2),(76,4),(72,4),(74,6),(71,2),(67,8)]
    ev={};t=0
    for m,l in lead+lead: ev[t]=(m,l); t+=l
    off=0
    for step in range(128):
        root,ch=chords[step//16]
        if step in ev: lm,ll=ev[step]; off=step+ll; age=0
        for i in range(6):
            n=step*6+i
            p.note(0,root+bass[step%16]); p.pw(0,0x300+int(0x700*abs((n/200)%2-1)))
            p.ctl(0,0x50|(i<5))
            p.note(1,ch[(n//2)%3]+(12 if step%8>=6 else 0)); p.pw(1,0x280)
            p.ctl(1,(0x30 if step<64 else 0x70)|(0 if step%4==3 and i>3 else 1))
            vib=0.25*math.sin(n*0.75) if age>12 else 0
            p.note(2,lm+vib); p.pw(2,0x200+int(0x600*abs((n/150)%2-1)))
            p.ctl(2,0x60|(0 if step==off-1 and i>2 else 1)); age+=1
            c=int(700+500*math.sin(n/60)); p.r(21,c&7); p.r(22,c>>3)
            p.fr+=1
    p.ctl(0,0x50);p.ctl(1,0x70);p.ctl(2,0x60); p.fr+=30; return p
for name,p in dict(st=solo(3),pt=solo(5),ps=solo(6),pst=solo(7),tune=tune()).items():
    open(name+'.txt','w').write(f"{p.fr*FR}\n"+''.join('%d %d %d\n'%w for w in p.w))
