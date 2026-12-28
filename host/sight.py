"""Optical geometry only. This module never receives a tablet angle or coordinates."""
from collections import deque
from statistics import median
from math import atan2,cos,sin,dist,hypot,sqrt,degrees,radians
import numpy as np
from analysis import POCKETS,to_table,project
from rollout import simulate

def unit(a,b):
    dx,dy=b[0]-a[0],b[1]-a[1]
    length=hypot(dx,dy)
    return (dx/length,dy/length) if length>1e-5 else (0,0)

def along(a,u,t):
    return [round(a[0]+t*u[0],2),round(a[1]+t*u[1],2)]

def entry(origin,u,center,radius):
    x,y=center[0]-origin[0],center[1]-origin[1]
    f=x*u[0]+y*u[1]
    half=radius*radius-(x*u[1]-y*u[0])**2
    if f<=0 or half<0:return float('inf')
    return max(0.,f-sqrt(half))

def first(o,u,balls):
    t=float('inf');kind='rail';which=None
    for k,(lo,hi) in enumerate(((48,912),(48,432))):
        if abs(u[k])>1e-8:t=min(t,max(0,((hi if u[k]>0 else lo)-o[k])/u[k]))
    for i,p in enumerate(POCKETS):
        x=entry(o,u,p,27)
        if x<t:t=x;kind='pocket';which=i+1
    for i,b in enumerate(balls):
        if b is None:continue
        x=entry(o,u,b,36)
        if x<t:t=x;kind='ball';which=i
    return kind,which,along(o,u,t) if t!=float('inf') else list(o)

def forward(cue,direction,balls):
    # Stop at the next event on each branch. No invented speed or spin.
    kind,index,end=first(cue,direction,balls)
    result=dict(lines=[[cue,end,1]],first=kind,index=index,end=end,pocket=None,second=None)
    if kind!='ball':return result
    obj=balls[index]
    n=unit(end,obj)
    if n==(0,0):return result
    remaining=[p if i!=index else None for i,p in enumerate(balls)]
    k,j,q=first(obj,n,remaining)
    result['lines'].append([obj,q,2])
    if k=='pocket':result['pocket']=j
    if k=='ball':result['second']=j
    # Equal masses, e=0.97. Only the direction after first contact is drawn.
    impulse=.985*(n[0]*direction[0]+n[1]*direction[1])
    w=[direction[i]-impulse*n[i] for i in (0,1)]
    norm=hypot(*w)
    if norm>.12:
        w=[v/norm for v in w]
        _,_,k=first(end,w,remaining)
        result['lines'].append([end,along(end,w,min(dist(end,k),100*norm)),3])
    return result

def obstacle(cue,ghost,balls,index,pocket):
    p=balls[index]
    if not p or pocket not in range(1,7):return None
    for start,end in ((cue,ghost),(p,POCKETS[pocket-1])):
        u=unit(start,end)
        for j,obj in enumerate(balls):
            if index!=j and obj and entry(start,u,obj,36)<dist(start,end):return j
    return None

class Tracker:
    def __init__(self):
        self.history={};self.fixed={};self.last=None;self.cache=None;self.segments=[]
    def stable(self,k,xy):
        # Median removes a single outlier. A real move takes effect after two
        # consistent samples. Never use a missing marker as a valid ball.
        # At low thresholds dim blue pixels in the cloth can shift the
        # measured blue centroid sideways. Keep fast tracking for the cue,
        # the marker and large changes in position.
        blue=k==2
        history=self.history.setdefault(k,deque(maxlen=9 if blue else 5))
        if xy is None:
            history.clear();self.fixed.pop(k,None);return None
        if len(history)>1 and dist(history[-1],xy)<3 and dist(self.fixed[k],xy)>(12 if blue else 4):history.clear()
        history.append(xy)
        point=[median(pts) for pts in zip(*history)]
        tolerance=1.25 if blue else 1.0 if k==0 else .65
        if k not in self.fixed or dist(point,self.fixed[k])>tolerance:self.fixed[k]=point
        return self.fixed[k]
    def observe(self,d):
        obj=d['objects']
        if d['scene']!=0 or not d['table_ok'] or d.get('black_page'):
            self.history.clear();self.fixed.clear();self.last=None;self.segments=[];return None
        if self.last==d['measurement']:return self.cache
        self.last=d['measurement'];self.cache=None;self.segments=[]
        try:
            M=to_table([v[:2] for v in obj[4:8]])
            inverse=np.linalg.inv(M)
        except np.linalg.LinAlgError:return None
        typical=max(14,median(v[2] for v in obj[4:8]))
        def locate(key,blob,minimum):
            projected=project(M,blob) if blob[2]>=minimum else None
            if projected and not (4<projected[0]<956 and 4<projected[1]<476):projected=None
            return self.stable(key,projected)
        rim,core=obj[2],obj[0]
        good=min(rim[2],core[2])>=8 and dist(rim[:2],core[:2])<8
        centre=[.75*core[i]+.25*rim[i] for i in (0,1)]+[core[2] if good else 0]
        cue=locate('cue',centre,8)
        blobs=[obj[1]]+d.get('extras',[])
        balls=[locate(i,x,max(15,typical*.32)) for i,x in enumerate(blobs)]
        # A yellow ball can leave a smaller orange fringe after the real
        # orange is potted. Keep the dominant mask, not the first colour.
        if len(balls)>1 and balls[0] and balls[1] and dist(balls[0],balls[1])<29:
            weaker=0 if blobs[0][2]<blobs[1][2] else 1
            balls[weaker]=self.stable(weaker,None)
        direction=locate('shaft',obj[3],max(8,typical*.09))
        if obj[3][2]>typical*1.8:direction=None
        # Dropped colours cannot turn into duplicate balls.
        for i,b in enumerate(balls):
            if b and (any(a and dist(a,b)<29 for a in [cue]+balls[:i]) or
                      not(40<=b[0]<=920 and 40<=b[1]<=440)):balls[i]=None
        result=dict(cue=cue,balls=balls,marker=None,trace=None,blocked=None,angle=None)
        target=d.get('selected',0)
        if d['plan_valid'] and target<len(balls) and not d['locked']:
            result['blocked']=obstacle(d['cue'],d['ghost'],balls,target,d['pocket'])
        if cue and direction and 28<=dist(cue,direction)<=265:
            u=unit(direction,cue)
            result.update(marker=direction,angle=round(degrees(atan2(u[1],u[0]))%360,1)%360)
            trace=forward(cue,u,balls)
            result['trace']=trace
            def map_point(p):
                x,y=project(inverse,p)
                return max(0,min(255,round(x/4))),max(0,min(149,round(y/4)))
            self.segments=[(*map_point(a),*map_point(b),ink) for a,b,ink in trace['lines']]
        self.cache=result
        return result


def candidates(d,opt):
    """FPGA direct recommendation first, then independent clear alternatives.
    For a cushion, unfold normal distance with the tabletop's 0.90 restitution.
    Trace the rounded aim again and reject an earlier pocket, rail or ball.
    """
    from math import acos,ceil
    if not opt or not opt['cue'] or not d['balls_ok']:return []
    i=d['selected'];balls=opt['balls']
    if i>=len(balls) or not balls[i]:return []
    o=balls[i];w=opt['cue'];answers=[]
    rest=[v if j!=i else None for j,v in enumerate(balls)]
    for j,p in enumerate(POCKETS):
        if d['request']<6 and j!=d['request']:continue
        for rail in [None,(0,48),(0,912),(1,48),(1,432)]:
            point=[min(911,max(49,float(p[0]))),min(431,max(49,float(p[1])))]
            if rail:
                axis,k=rail
                if abs(o[axis]-k)<28 or abs(point[axis]-k)<40:continue
                point[axis]=k+(k-point[axis])/.90
            n=unit(o,point)
            ghost=along(o,n,-36)
            if not (48<=ghost[0]<=912 and 48<=ghost[1]<=432):continue
            u=unit(w,ghost)
            angle=round(degrees(atan2(u[1],u[0]))%360,1)%360
            a=radians(angle);u=(cos(a),sin(a))
            kind,num,g=first(w,u,balls)
            if kind!='ball' or num!=i:continue
            n=unit(g,o);dot=n[0]*u[0]+n[1]*u[1]
            if dot<.48:continue
            cut=degrees(acos(min(1.,dot)))
            event,idx,q=first(o,n,rest)
            path=[o,q];cost=dist(o,q)
            if rail:
                if event!='rail' or abs(q[axis]-k)>.05:continue
                rebound=list(n);rebound[axis]*=-.9
                loss=hypot(*rebound)
                event,idx,b=first(q,[z/loss for z in rebound],rest)
                path.append(b);cost+=dist(q,b)/loss**2
            if event!='pocket' or idx!=j+1:continue
            length=dist(w,g)+cost/(.985*dot)**2
            power=ceil(sqrt(2*d['friction']*length)/9)+2
            if power>100:continue
            answers.append(dict(pocket=j+1,angle=angle,power=power,cut=round(cut,1),
                cue=w,ghost=g,route=path,hardware=False,bank=bool(rail),
                score=round(cut*10+cost/8+dist(w,g)/64)+(950 if rail else 0)))
    answers.sort(key=lambda a:a['score'])
    if d['plan_valid'] and opt['blocked'] is None:
        # The on-chip geometry uses its own Q10.4 positions before rounding.
        # A different first collision or intervening rail invalidates that lane.
        a=radians(d['angle']);check=forward(w,(cos(a),sin(a)),balls)
        if check['first']=='ball' and check['index']==i and check['pocket']==d['pocket']:
            answers=[z for z in answers if z['bank'] or z['pocket']!=d['pocket']]
            answers.insert(0,dict(cue=d['cue'],ghost=d['ghost'],pocket=d['pocket'],angle=d['angle'],
                power=d['power'],cut=d['cut'],hardware=True,bank=False,
                route=[d['target'],check['lines'][1][1]]))
    # A geometrically clear first cut may fail later (double kiss, scratch
    # or early stop). Validate every suggestion all the way to rest.
    pos=tuple(tuple(z) if z else None for z in [w]+balls)
    verified=[]
    for z in answers:
        result=simulate(pos,z['angle'],z['power'],d['friction'])
        if result['first']!=i or result['pockets'][0] or result['pockets'][i+1]!=z['pocket']:continue
        path=result['paths'][i+1]
        if len(path)!=(3 if z['bank'] else 2):continue
        z['route']=path
        verified.append(z)
        if len(verified)==2:break
    return verified

def strength(trace,friction):
    if not trace:return None
    a,b,_=trace['lines'][0]
    length=dist(a,b)
    if trace['first']=='ball' and len(trace['lines'])>1:
        o,p,_=trace['lines'][1]
        u=unit(a,b);n=unit(b,o)
        coupling=.985*max(.01,u[0]*n[0]+u[1]*n[1])
        length+=dist(o,p)/(coupling*coupling)
    from math import ceil
    return min(100,ceil(sqrt(2*friction*length)/9)+2)

def guide_lines(choice):
    if not choice:return []
    route=choice['route']
    return [[choice['cue'],choice['ghost'],1]]+[[a,b,2] for a,b in zip(route,route[1:])]

def overlay(d,lines,prediction=None,aiming=False):
    """Map guides, contact ring and forecast paths to the 256x150 FPGA canvas."""
    if not lines:return []
    H=np.linalg.inv(to_table([x[:2] for x in d['objects'][4:8]]))
    def xy(p):
        x,y=project(H,p)
        return (max(0,min(255,round(x/4))),max(0,min(149,round(y/4))))
    def clamp(x,y):
        return (max(0,min(255,round(x))),max(0,min(149,round(y))))
    seg=[]
    def stroke(a,b,h):seg.append((*clamp(*a),*clamp(*b),h))
    # Contact outline. The optical cue radius is 18 table units.
    hit=lines[0][1]
    if len(lines)>1 and (not aiming or (prediction and prediction['first'] is not None)):
        ring=[xy(along(hit,(cos(i*.78539816),sin(i*.78539816)),18)) for i in range(9)]
        for a,b in zip(ring,ring[1:]):stroke(a,b,1)
    # The FPGA exposes three inks. Blue = actual cue, mint = actual target,
    # gold dots = recommendation. Reserve budget for the predicted stops.
    if prediction:
        for i,path in enumerate(prediction['paths']):
            if len(path)<2:continue
            colour=2 if i else 3
            for a,b in zip(path,path[1:]):
                stroke(xy(a),xy(b),colour)
        for i,path in enumerate(prediction['paths']):
            if len(path)<2 or len(seg)>58:continue
            p=prediction['pockets'][i]
            x,y=xy(POCKETS[p-1] if p>0 else path[-1])
            r=5 if p>0 else 3
            for sx in (-1,1):
                for sy in (-1,1):
                    stroke((x+r*sx,y),(x,y+r*sy),2 if i else 3)
    if aiming:lines=lines[:1]
    count=max(0,(63-len(seg))//len(lines))
    for a,b,h in lines:
        u,v=xy(a),xy(b);length=dist(u,v)
        if length<1:continue
        direction=unit(u,v)
        n=min(count,max(1,int(length/5)))
        for k in range(n):
            pt=along(u,direction,(k+.55)*length/n)
            stroke(pt,along(pt,direction,.7),1)
    return seg[:63]
