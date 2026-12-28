"""Replicate only editable controls. Coordinates and packets never cross this API."""
from time import monotonic
from queue import Full

RANGES={'a':(0,3599),'p':(1,100),'n':(1,3),'z':(0,8),'s':(0,2)}
def valid(k,v):
    if type(v) is not int:return False
    if k=='v':return v in (240,360,480)
    return k in RANGES and RANGES[k][0]<=v<=RANGES[k][1]

class Controls:
    def __init__(self):
        self.rev=0;self.changed={};self.values={};self.echo={}
        self.phase=None;self.pending=None;self.serial=0;self.replay=False
        self.until={};self.latch=False;self.stamp=None;self.serve=None;self.last=0
    def set(self,changes):
        if not changes:return
        self.rev+=1
        for k,v in changes.items():
            self.values[k]=v;self.changed[k]=self.rev
            if k in ('mu','s'):self.until[k]=monotonic()+1.2
    def fields(self):
        if self.phase=='ready':return ('a','p','n')
        if self.phase=='clear':return ('n',)
        if self.phase=='idle':return ('v','z')
        if self.phase=='landed':return ('v',)
        if self.phase in ('flight','rest') and not self.latch:return ('z',)
        return ()
    def status(self):
        if monotonic()-self.last>=2 or not self.phase:return None
        return dict(**self.values,phase=self.phase,replay=self.replay,latched=self.latch,
                    pending=bool(self.pending and monotonic()<self.pending[0]),
                    synced=all(self.echo.get(k)==v for k,v in self.values.items() if k in (*self.fields(),'mu','s')))
    def write(self,changes):
        if not self.status():raise ValueError('请重新连接平板')
        if not isinstance(changes,dict) or not changes or any(
                k not in self.fields() or not valid(k,v) for k,v in changes.items()):
            raise ValueError('当前状态不允许修改该参数')
        self.set(changes)
    def action(self,name,phase):
        status=self.status()
        if not status or phase!=self.phase or status['pending']:raise ValueError('平板状态已改变')
        allowed=['play']
        if phase not in ('roll','halt','flight','rest','dark'):allowed+=['reset','shuffle']
        if phase in ('ready','clear') and self.replay:allowed.append('replay')
        if phase=='dark' or name not in allowed:raise ValueError('当前操作不可用')
        self.serial+=1
        self.pending=(monotonic()+1.2,dict(id=self.serial,name=name,phase=phase,stamp=self.stamp))
    def poll(self,b,obj,pad):
        now=monotonic()
        scene=obj.get('scene');phase=pad.get('phase')
        phases=(('ready','clear','roll','halt','dark'),('idle','landed','flight','rest'),('maze','path'))
        if not valid('s',scene) or phase not in phases[scene]:raise ValueError
        fields={k:pad.get(k) for k in ('a','n','v','z')}
        fields.update(p=obj.get('power'),mu=obj.get('mu'),s=scene)
        if type(pad.get('stamp')) is not int:raise ValueError
        if now-self.last>2:
            self.pending=None
            self.set({k:v for k,v in fields.items() if k not in ('mu','s') and valid(k,v)})
        self.last=now;self.stamp=pad['stamp'];self.echo=fields
        self.phase=phase;self.latch=pad.get('locked') is True;self.replay=pad.get('replay') is True
        for k,v in (('s',b.data['scene']),('mu',b.data['friction'])):
            if self.values.get(k)==v:self.until.pop(k,None)
            elif now>=self.until.get(k,0):
                self.set({k:v});self.until.pop(k,None)
        if scene==1 and (self.serve!=self.stamp or self.latch):
            if phase=='idle' and self.serve!=self.stamp and b.data['scene']==1:
                b.catch.link(dict(id=self.stamp,done=False))
            self.serve=self.stamp
            if valid('z',fields['z']) and fields['z']!=self.values.get('z'):
                self.set({'z':fields['z']})
        rev=pad.get('rev')
        edits=pad.get('edit')
        if isinstance(edits,dict) and type(rev) is int and 0<=rev<=self.rev:
            for k,v in edits.items():
                if not valid(k,v) or self.changed.get(k,0)>rev or fields.get(k)!=v:continue
                if k=='s':
                    if b.data['locked'] or b.data['scene']==3:continue
                    try:b.command(dict(cmd='scene',value=v))
                    except (Full,ValueError):continue
                elif k in self.fields():self.set({k:v})
        for k in self.fields():
            if k not in self.values and valid(k,fields[k]):self.set({k:fields[k]})
        act=None
        if self.pending:
            until,job=self.pending
            if (now>=until or job['stamp']!=self.stamp or job['phase']!=phase or
                job['id']==pad.get('ack') or scene!=self.values['s']):self.pending=None
            elif phase in ('roll','halt','rest','flight') or (
                    self.status()['synced'] and b.data['friction']==self.values['mu']):
                act=job
        return dict(**self.values,rev=self.rev,action=act,locked=b.data['locked'])
