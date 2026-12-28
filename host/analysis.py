"""Independent verification of board forecasts. No remote shot control."""
from __future__ import annotations
from collections import deque
import math
import numpy as np

POCKETS=np.array([(43,43),(480,43),(917,43),(43,437),(480,437),(917,437)],float)
REG=np.array([(0.,0.),(960.,0.),(0.,480.),(960.,480.)])

def to_table(markers):
    """Independent four-point solve used for the trail and registration checks."""
    mat=[]
    for (x,y),(u,v) in zip(markers,REG):
        mat.extend(([x,y,1,0,0,0,-x*u,-y*u],[0,0,0,x,y,1,-x*v,-y*v]))
    return np.append(np.linalg.solve(mat,REG.ravel()),1.).reshape(3,3)

def project(mat,xy):
    x,y,w=mat@np.array([xy[0],xy[1],1.])
    if abs(w)<1e-8:raise ValueError("bad projection")
    return [round(float(x/w),2),round(float(y/w),2)]

def trial(record,sigma=1.25,backend='auto'):
    """Sweep launch angle around the FPGA result, adding Gaussian position errors.
    Direct pots only. Tests contact, sliding distance, pocket mouth and cushions.
    No spin, banks, rebound after collision, or secondary collisions.
    """
    if record['pocket'] not in range(1,7):raise ValueError('需要有效袋号')
    if not 0.1<=sigma<=6:raise ValueError('位置扰动范围 0.1–6')
    use_gpu=False;label='NumPy CPU';samples=8192
    if backend!='cpu':
        try:
            import torch
            use_gpu=torch.cuda.is_available()
        except (ImportError,OSError,RuntimeError):
            pass
    if use_gpu:
        label=torch.cuda.get_device_name(0)
        xp=torch;samples=65536
        rng=torch.Generator(device='cuda').manual_seed(619)
        errors=torch.randn((5,1,samples),device='cuda',generator=rng)
        as_tensor=lambda a:torch.as_tensor(a,dtype=torch.float32,device='cuda')
        positive=lambda x:x.clamp_min(0.)
        mean=lambda x:x.float().mean(1).cpu().numpy()
    else:
        xp=np
        errors=np.random.default_rng(619).standard_normal((5,1,samples)).astype(np.float32)
        as_tensor=lambda a:np.asarray(a,np.float32)
        positive=lambda x:np.maximum(x,0.)
        mean=lambda x:x.mean(1)
    offsets=np.arange(-6,7)/10
    a=as_tensor(np.deg2rad(record['angle']+offsets)[:,None])
    ux=xp.cos(a);uy=xp.sin(a)
    cx,cy=record['cue'];ox,oy=record['target'];px,py=POCKETS[record['pocket']-1].tolist()
    x=cx+sigma*errors[0];y=cy+sigma*errors[1]
    tx=ox+sigma*errors[2];ty=oy+sigma*errors[3]
    dx=tx-x;dy=ty-y;side=dx*uy-dy*ux
    disc=36**2-side**2
    dist=dx*ux+dy*uy-xp.sqrt(positive(disc))
    hx=x+dist*ux;hy=y+dist*uy
    contact=(disc>0)&(dist>0)&(hx>=48)&(hx<=912)&(hy>=48)&(hy<=432)
    bx=(tx-hx)/36;by=(ty-hy)/36
    v=9*(record['power']+errors[4]*.5)
    budget=(v*v/(2*record.get('friction',125))-dist)*(.985*(ux*bx+uy*by))**2
    along=(px-tx)*bx+(py-ty)*by;offset=(px-tx)*by-(py-ty)*bx
    remaining=27**2-offset**2
    entry=along-xp.sqrt(positive(remaining))
    ex=tx+bx*entry;ey=ty+by*entry
    pot=contact&(remaining>0)&(entry>0)&(entry<=budget)&(ex>=48)&(ex<=912)&(ey>=48)&(ey<=432)
    for other in record.get('other_balls',[]):
        for sx,sy,dx1,dy1,length in ((x,y,ux,uy,dist),(tx,ty,bx,by,entry)):
            px1,py1=other[0]-sx,other[1]-sy
            pos=px1*dx1+py1*dy1
            lateral=px1*dy1-py1*dx1
            root=36**2-lateral**2
            pot=pot & ~((pos>0)&(root>0)&(pos-xp.sqrt(positive(root))<length))
    rate=mean(pot)
    return dict(device=label,cuda=use_gpu,per_angle=samples,samples=len(offsets)*samples,
                hit_pct=round(float(rate[6])*100,1),contact_pct=round(float(mean(contact)[6])*100,1),
                sigma=sigma,offset=offsets.tolist(),rates=[round(float(k)*100,1) for k in rate])

class Referee:
    """Keep the locked result separate from motion inferred from later camera frames."""
    def __init__(self):
        self.recent=deque(maxlen=20)
        self.last_id=0;self.current=None;self.last_stamp=None
        self.active=False;self.missing=0;self.transform=None
        self.anchor=None

    def observe(self,d):
        if d['scene']!=0 or not d['locked']:
            self.active=False
            return False
        if not self.active:
            if not d['plan_valid'] or not d['table_ok'] or d.get('blocked') is not None:return False
            try:self.transform=to_table([r[:2] for r in d['objects'][4:8]])
            except np.linalg.LinAlgError:return False
            self.active=True;self.missing=0;self.last_id+=1
            self.current=dict(id=self.last_id,friction=d.get('friction',125),**{k:d[k] for k in ('frame','measurement','build','cue','target','angle','power','pocket','cut','ghost')},
                trail=[],cue_trail=[],near=None,observed=None,entered=None,delta=None,actual=None,review=None)
            selected=d.get('selected',0)
            self.current.update(selected=selected,other_balls=[p for i,p in enumerate((d.get('optical') or {}).get('balls',[])) if i!=selected and p])
            self.recent.appendleft(self.current)
            self.anchor=d['objects'][4:]
            self.last_stamp=None
            return True
        if d['measurement']==self.last_stamp or not d['table_ok']:return False
        self.last_stamp=d['measurement']
        s=self.current
        for j,key,origin in [(0,'cue_trail','cue'),(1,'trail','target')]:
            offset=s.get('selected',0) if j else 0
            dot=d['extras'][offset-1] if offset else d['objects'][j]
            if not (dot[2]>=32 if offset else d['mask']&(1<<j)):
                if j==1:
                    self.missing+=1
                    if self.missing==3 and len(s[key])>2:
                        q=np.linalg.norm(POCKETS-s[key][-1],axis=1)
                        # The tablet remains the only definitive outcome.
                        if float(q.min())<85:s['near']=int(q.argmin())+1
                continue
            if j==1:self.missing=0
            point=project(self.transform,dot)
            if not 20<point[0]<940 or not 20<point[1]<460:continue
            line=s[key]
            if len(line)>=160:continue
            base=line[-1] if line else s[origin]
            distance=math.dist(base,point)
            if 3.5<distance<105:
                line.append(point)
                length=math.dist(s[origin],point)
                if j==0 and 35<length<140 and s['observed'] is None:
                    a=math.degrees(math.atan2(point[1]-s[origin][1],point[0]-s[origin][0]))%360
                    s['observed']=round(a,1);s['delta']=round((a-s['angle']+180)%360-180,1)
        return False

    def outcome(self,record_id,pocket):
        if self.current is None or record_id!=self.last_id or pocket not in range(7):
            raise ValueError('请先锁定本杆')
        self.current['actual']=pocket
        self.current['entered']=pocket==self.current['pocket']

    def segments(self):
        """Projection of the locked prediction and measured path only."""
        if not self.active or not self.current:return []
        s=self.current
        inverse=np.linalg.inv(self.transform)
        def coord(pos):
            x,y=project(inverse,pos)
            return (max(0,min(255,round(x/4))),max(0,min(149,round(y/4))))
        x,y=coord(s['cue']);g,h=coord(s['ghost']);u,v=coord(s['target'])
        q,r=coord(POCKETS[s['pocket']-1])
        result=[(x,y,g,h,1),(u,v,q,r,2)]
        for role,line in [('cue','cue_trail'),('target','trail')]:
            points=s[line]
            if not points:continue
            prev=coord(s[role])
            for k in range(1,min(len(points)+1,30)):
                i=round(k*len(points)/min(len(points),29))-1
                end=coord(points[i])
                if prev!=end:result.append((*prev,*end,3))
                prev=end
        return result
