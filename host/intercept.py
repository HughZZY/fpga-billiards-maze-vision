"""Keep one early FPGA estimate and a bounded optical trace per serve."""
from collections import deque
from statistics import median
from math import dist
import numpy as np
from analysis import to_table,project

def zone(x):
    return max(1,min(8,int(x//120)+1))

class Catch:
    def __init__(self):
        self.turn=None
        self.reset()
    def reset(self):
        self.trace=[];self.samples=deque(maxlen=7);self.last=None
        self.guess=None;self.answer=None;self.pick=None;self.source=None
        self.bounces=None;self.valid=False;self.floor=None;self.new=[];self.moving=False
    def link(self,r):
        if not isinstance(r,dict) or type(r.get('id')) is not int:return None
        if r['id']!=self.turn:
            if r.get('done'):return None
            self.turn=r['id'];self.reset()
        if r.get('done') is not True:return None
        x,pick=r.get('landed'),r.get('pick')
        if type(x) not in (float,int) or not 0<=x<=960:return None
        if pick is not None and (type(pick) is not int or not 1<=pick<=8):return None
        if self.source!='平板':
            self.answer=round(x,2);self.pick=pick;self.source='平板'
        return zone(self.guess) if self.guess is not None else None
    def summary(self):
        return dict(predicted=self.guess,player=self.pick,actual=self.answer,
            zone=zone(self.guess) if self.guess is not None else None,
            landed=zone(self.answer) if self.answer is not None else None,
            source=self.source,bounces=self.bounces,trace=self.trace[:],seen=self.valid,
            moving=self.moving and self.answer is None)
    def observe(self,d):
        if d['scene']!=1:
            if self.last is not None or self.trace or self.turn is not None:
                self.turn=None;self.reset()
            return
        if self.last!=d['measurement'] and d['table_ok']:
            try:self.sample(d)
            except (ValueError,np.linalg.LinAlgError):
                if self.answer is None:self.valid=False
            self.last=d['measurement']
        elif not d['table_ok'] and self.answer is None:self.valid=False
        d['catch']=self.summary()
    def sample(self,d):
        dots=d['objects']
        if not d['mask']&1 or not 10<=dots[0][2]<1200:
            if self.answer is None:self.valid=False
            self.new.clear();return
        matrix=to_table([v[:2] for v in dots[4:8]])
        p=project(matrix,dots[0])
        x,y=p
        if not (5<x<955 and 5<y<477):return
        old=self.trace[-1] if self.trace else None
        # Never feed resting-ball jitter back into a completed shot. Without
        # a LAN start event require three consistent frames near the launch end.
        if self.answer is not None or (old and dist(old,p)>100):
            if y>=270 or (self.new and dist(self.new[-1],p)>80):
                self.new.clear();return
            self.new.append(p)
            if len(self.new)<3:return
            first=self.new[0]
            if self.answer is not None:self.turn=None
            self.reset()
            self.trace.append(first);old=first
        self.new.clear()
        self.valid=True
        if d['mask']&8:
            u,v=project(matrix,dots[3])
            if 425<=v<=484:self.pick=zone(u)
        if old is None:
            if y<410:self.trace.append(p)
            return
        delta=dist(old,p)
        if not self.moving and delta>=10:self.moving=True
        if self.moving and delta>=2.5:
            self.trace.append(p)
            if len(self.trace)>240:self.trace.pop(0)
        if y>=450 and self.moving and len(self.trace)>=5:
            if self.floor and dist(self.floor,p)<14:
                self.answer=x;self.source='相机'
            self.floor=p
            return
        self.floor=None
        # DA already locks the vector in hardware. Older boards still need
        # the seven-sample filter. Do not backfill after the decision line.
        if self.guess is not None or y>=351 or d['locked'] or not self.moving:return
        fixed=int(d['build'],16)>=0xda
        if not d['ray_valid']:
            if fixed:self.samples.clear()
            return
        if 0<=d['end'][0]<=960 and delta>=1.8:
            self.samples.append(d['end'][0])
            if fixed:
                if len(self.samples)<2 or self.samples[-1]!=self.samples[-2]:return
                self.guess=self.samples[-1]
            elif len(self.samples)>=7 and max(self.samples)-min(self.samples)<100:
                self.guess=round(median(self.samples))
            if self.guess is not None:self.bounces=d['bounces']
