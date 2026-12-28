"""Forward shot from optically measured coordinates and a manual power.
Mirror tablet/physics.js at 240 Hz, keeping only the vertices of each path.
"""
from functools import lru_cache
from math import cos,sin,hypot,sqrt,radians
from analysis import POCKETS

WELLS=POCKETS.tolist()
DT=1/240

def aim_case(d):
    """Freeze the geometry of the current validated suggestion, not the cue dial."""
    g=d.get('guide')
    optical=d.get('optical')
    if (not g or d.get('local') or d.get('rolling') or d.get('locked') or d.get('held')
            or not optical or not optical.get('cue') or not d.get('table_ok') or d.get('scene')!=0):
        return None
    positions=tuple(tuple(v) if v else None for v in [optical['cue']]+optical['balls'])
    target=d['selected']
    if target>=len(positions)-1 or not positions[target+1]:return None
    return (positions,target,g['pocket'],bool(g['bank']),round(g['angle']*10)%3600,g['power'],d['friction'])

def aim_limits(case,stop=lambda:False):
    """Contiguous successful dial ticks around the verified shot. At most +/- 3 deg."""
    positions,target,pocket,bank,ticks,power,friction=case
    def succeeds(delta):
        s=simulate(positions,((ticks+delta)%3600)/10,power,friction)
        return (s['first']==target and s['pockets'][0]==0 and s['pockets'][target+1]==pocket
                and len(s['paths'][target+1])==(3 if bank else 2))
    if stop() or not succeeds(0):return None
    limits=[]
    for step in (-1,1):
        last=0
        for i in range(1,31):
            if stop():return None
            if not succeeds(step*i):break
            last=step*i
        limits.append(last)
    return dict(center=ticks,lo=limits[0],hi=limits[1],pocket=pocket,bank=bank)

def forecast(opt,power,mu):
    if not opt or not opt['cue'] or opt['angle'] is None:return None
    pos=tuple(tuple(p) if p else None for p in [opt['cue']]+opt['balls'])
    return simulate(pos,opt['angle'],power,mu)

@lru_cache(maxsize=64)
def simulate(pos,angle,power,mu):
    if not (1<=power<=100 and 50<=mu<=250):raise ValueError('力度或摩擦系数超限')
    active=[i for i,p in enumerate(pos) if p]
    bodies=[[p[0],p[1],0.,0.] if p else None for p in pos]
    paths=[[list(p)] if p else [] for p in pos]
    sinks=[0 if p else -1 for p in pos]
    a=radians(angle)
    bodies[0][2:]=[9*power*cos(a),9*power*sin(a)]
    first=None
    def mark(i):
        p=bodies[i][:2]
        old=paths[i][-1]
        if hypot(old[0]-p[0],old[1]-p[1])>1.e-5:paths[i].append(p)
    for step in range(4800):
        left=DT
        for collision in range(12):
            if left<=1.e-10:break
            t=left;pair=None
            for k,i in enumerate(active):
                x,y,vx,vy=bodies[i]
                for j in active[k+1:]:
                    u,v,s,r=bodies[j]
                    if not (vx or vy or s or r):continue
                    dx=u-x;dy=v-y;dvx=vx-s;dvy=vy-r
                    dot=dx*dvx+dy*dvy
                    if dot<=1.e-8:continue
                    gap=dx*dx+dy*dy-1296
                    if gap>2*dot*t:continue
                    sq=dvx*dvx+dvy*dvy
                    disc=dot*dot-sq*gap
                    if disc<0:continue
                    when=max(0.,(dot-sqrt(disc))/sq)
                    if when<=t:t=when;pair=(i,j)
            for i in active:
                b=bodies[i];b[0]+=t*b[2];b[1]+=t*b[3]
            left-=t
            if not pair:break
            i,j=pair
            a,b=bodies[i],bodies[j]
            dx=b[0]-a[0];dy=b[1]-a[1];norm=hypot(dx,dy) or 1.
            nx,ny=dx/norm,dy/norm
            impact=.985*(nx*(a[2]-b[2])+ny*(a[3]-b[3]))
            a[2]-=impact*nx;a[3]-=impact*ny
            b[2]+=impact*nx;b[3]+=impact*ny
            mark(i);mark(j)
            if first is None:first=j-1
        moving=False
        for i in active[:]:
            b=bodies[i];x,y,vx,vy=b
            if not (vx or vy):continue
            if x<=70 or x>=890 or y<=70 or y>=410:
                for j,(u,v) in enumerate(WELLS):
                    if (x-u)**2+(y-v)**2<=729:
                        sinks[i]=j+1;active.remove(i);mark(i);break
                if sinks[i]:continue
            bank=False
            if x<48 and vx<0 or x>912 and vx>0:
                b[0]=(96 if x<48 else 1824)-x;vx*=-.90;bank=True
            if y<48 and vy<0 or y>432 and vy>0:
                b[1]=(96 if y<48 else 864)-y;vy*=-.90;bank=True
            if bank:mark(i)
            scale=max(0.,1-mu*DT/hypot(vx,vy))
            b[2]=vx*scale;b[3]=vy*scale
            moving|=bool(scale)
        if not moving:break
    for i in active:mark(i)
    return dict(first=first,paths=[[[round(x,2),round(y,2)] for x,y in line] for line in paths],
                pockets=sinks,power=power,angle=angle)
