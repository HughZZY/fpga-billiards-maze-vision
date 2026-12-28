"""Loopback operator panel, USB B serial bridge and optional isolated tablet link."""
from __future__ import annotations
import argparse,base64,binascii,csv,copy,io,json,math,os,queue,secrets,threading,time,webbrowser
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from collections import deque
from urllib.parse import urlsplit,parse_qs
from PIL import Image
import serial
import numpy as np
import console
import maze_preview
import tablet_link
from sight import Tracker,candidates,guide_lines,overlay,strength
from analysis import Referee,trial,POCKETS
from rollout import forecast,aim_limits,aim_case
from intercept import Catch
ROOT=Path(__file__).resolve().parent

def wire(pairs):
    return b''.join(bytes((165,op,v,90^op^v)) for op,v in pairs)

def lines_payload(segments):
    pairs=[(64,0)];count=cost=0
    for x,y,u,v,h in segments[:63]:
        cost+=max(abs(x-u),abs(y-v))+8
        if cost>3600:break
        pairs.extend(((65,x),(66,y),(67,u),(68,v),(69,h)));count+=1
    return wire(pairs+[(70,count)])

def integer(value,low=0,high=255):
    if not isinstance(value,(int,float)) or not low<=value<=high or value!=int(value):
        raise ValueError(f'参数范围 {low}–{high}')
    return int(value)

def tablet_profile(build,level=None):
    # Measured with the green shaft marker at the far rail. In DB, both
    # R and B need to stay below half of G. Registers use units of four.
    threshold,red,blue=(86,280,444) if build in ('db','dc') else (86,300,480) if build=='da' else (63,292,508)
    if build=='dc':
        threshold,red,blue=(46,324,552) if level and level<=21 else (98,296,484)
    return [(4,threshold),(10,red//4),(11,blue//4),(12,2),(7,8),(20,1)]

def startup_colour(d):
    # Apply only the three white balance writes on fresh DB boot. Leave
    # manual edits, the reflection reference, other scenes and SW2 alone.
    if (d['build']=='db' and d['scene']==0 and d['sw']&2 and not d['locked']
            and d['frame']<1800 and not d['reference'] and d['threshold']==86
            and (d['wbmode'],d.get('wb_r'),d.get('wb_b'))==(2,300,480)):
        return tablet_profile('db')[1:4]
    return []

def controls(cmd,data):
    if cmd=='friction':raise ValueError('摩擦系数固定为 0.125')
    if cmd=='wb':
        m=integer(data['mode'],0,3)
        r=integer(data['red'],128,1020);b=integer(data['blue'],128,1020)
        return [(10,round(r/4)),(11,round(b/4)),(12,m)]
    if cmd=='pick':
        return [(13,integer(data['x'],0,1023)//4),(14,integer(data['y'],0,599)//4),(12,3)]
    if cmd=='grade':
        arg=(integer(data['nr'],0,3) | (integer(data['curve'],0,3)<<2) |
             (integer(data['sharp'],0,1)<<4) | (integer(data['freeze'],0,1)<<5))
        return [(15,integer(data['lift'],-64,64)+128),(16,integer(data['contrast'],64,192)),
            (17,integer(data['sat'],0,224)),(18,arg)]
    if cmd=='key':return [(1,console.KEYS[data['value']])]
    if cmd=='pocket':
        v=integer(data['value'],0,6);return [(9,v-1 if v else 7)]
    if cmd=='restore':
        return [(1,2),(2,0),(3,0),(4,112),(5,0),(7,16),(9,7),(10,97),(11,126),(12,0),
            (15,128),(16,128),(17,128),(18,6),(19,0),(20,2),(21,0),(22,28),(23,125),(24,0),(64,0),(70,0)]
    op,low,high={'view':(2,0,3),'raw':(3,0,1),'threshold':(4,24,240),'audit':(5,0,1),
        'scene':(6,0,3),'radius':(7,3,48),'ui':(19,0,3),'glare':(20,0,3),
        'variant':(21,0,7),'edge':(22,1,255),'split':(24,0,1),'target':(26,0,2)}[cmd]
    return [(op,integer(data['value'],low,high))]

class Bridge:
    def __init__(self,port=None,fixture=None,backend='auto'):
        self.port=port;self.fixture=fixture;self.backend=backend
        self.lock=threading.RLock();self.jobs=queue.Queue(64);self.stop=threading.Event()
        self.online=False;self.last=0;self.reason='正在寻找板卡';self.rx=0;self.data={}
        self.proof=deque(maxlen=4096)
        self.preview='';self.image_id=0;self.picture_info=None;self.stats={'crc_errors':0}
        self.tracker=Tracker();self.direction=True;self.profile=None
        self.choice=0;self.previous=None;self.good_at=0;self.strokes=[]
        self.route_key=None;self.corners=None;self.plan_key=None
        self.angle_stamp=None;self.angle_votes=0
        self.corner_pending=None
        self.catch=Catch()
        self.power=60;self.forecast=None;self.frozen=None
        self.referee=Referee();self.link=None;self.sigma=1.25;self.testing=False
        self.assist=False;self.stream='mixed';self.auto_stream=True;self.device=''
        self.observe_only=False
        self.band_busy=False;self.band_after=0.;self.band_case=None;self.band_value=None
        self.worker=threading.Thread(target=self.run,daemon=True)
    def angle_band(self):
        # Called only by the UI under the state lock. Never block the serial port or
        # start an unbounded queue of simulations while a ball is moving.
        # During a short optical dropout, keep an already computed range
        # for the exact same guide visible. Never launch a trial on held data.
        held=self.data.get('held')
        case=aim_case(dict(self.data,held=False) if held else self.data)
        if case is None:return None
        if case==self.band_case:return self.band_value
        if held:return None
        if not self.band_busy and time.monotonic()>=self.band_after:
            self.band_busy=True
            def run_band():
                value=None
                try:
                    value=aim_limits(case,lambda:self.stop.is_set() or self.data.get('local',False))
                finally:
                    with self.lock:
                        self.band_busy=False
                        self.band_after=time.monotonic()+.12
                        if value is not None:self.band_case=case;self.band_value=value
            threading.Thread(target=run_band,daemon=True).start()
        return None
    def state(self,index=0):
        with self.lock:
            now=time.monotonic()
            age=now-self.last
            return dict(online=self.online and age<1.,band=self.angle_band() if self.online and age<1. else None,stale_ms=int(min(99999,age*1000)),
                reason=self.reason if not self.online else ('数据暂停' if age>=1 else ''),
                port=self.device,rx=self.rx,crc=self.stats['crc_errors'],data=dict(self.data),
                picture=self.preview if index!=self.image_id else None,picture_id=self.image_id,picture_info=self.picture_info,
                shots=copy.deepcopy(list(self.referee.recent)),checking=self.testing,
                active=self.referee.active,assist=self.assist,stream=self.stream,fixture=bool(self.fixture),sigma=self.sigma,
                tablet=self.link.status() if self.link else None,direction=self.direction)
    def analyze(self,sigma):
        if self.testing:return
        if not self.referee.current:raise ValueError('请先锁定一杆有效预测')
        record=self.referee.current;self.testing=True
        def work():
            try:
                try:res=trial(record,sigma,self.backend)
                except (ImportError,OSError,RuntimeError):res=trial(record,sigma,'cpu')
            except Exception as exc:
                res={'error':str(exc)}
            with self.lock:
                record['review']=res
                self.testing=False
                if self.referee.current is not record and self.referee.current:
                    self.analyze(self.sigma)
        threading.Thread(target=work,daemon=True).start()
    def bag_map(self):
        # Snapshot under the serial lock. All trajectory trials run outside it.
        with self.lock:
            d=dict(self.data)
            opt=d.get('optical')
            if (not self.online or time.monotonic()-self.last>1 or not opt or not opt['cue']
                    or d['scene']!=0 or d['local'] or d.get('held') or d.get('rolling')
                    or d['locked'] or not d['balls_ok'] or not opt['balls'][d['selected']]):
                raise ValueError('球位未稳定或已锁定')
        result=[]
        for n in range(6):
            if self.observe_only or self.data.get('local'):raise ValueError('板端独立运行')
            probe=dict(d,request=n,plan_valid=d['plan_valid'] and d['pocket']==n+1)
            trial_routes=candidates(probe,opt)
            best=trial_routes[0] if trial_routes else None
            result.append(dict(bank=best['bank'],angle=best['angle']) if best else None)
        return dict(bags=result,geometry=[opt['cue']]+opt['balls'],selected=d['selected'])
    def command(self,req):
        if req.get('cmd')=='bags':return self.bag_map()
        with self.lock:
            cmd=req['cmd']
            if cmd=='pair':
                if self.fixture:raise ValueError('回放不能配对')
                choices=tablet_link.addresses()
                addr=req.get('value')
                if addr=='off':
                    if self.link:self.link.close();self.link=None
                elif addr is not None:
                    if addr not in choices:raise ValueError('请选择本机局域网地址')
                    new=tablet_link.Link(self,addr)
                    if self.link:self.link.close()
                    self.link=new
                return dict(choices=choices,url=self.link.url if self.link else '',qr=self.link.image if self.link else None)
            if cmd=='handoff':
                if self.fixture or not self.online or self.data.get('build')!='dc' or not self.data.get('sw',0)&2:
                    raise ValueError('板上 SW2 关闭或固件不支持切换')
                take=bool(integer(req['value'],0,1))
                if take and (self.data.get('rolling') or self.data.get('sampling') or self.data.get('locked')):
                    raise ValueError('请先完成本杆、采样或解除锁定')
                self.observe_only=take
                if take:
                    while not self.jobs.empty():self.jobs.get_nowait()
                return
            if self.data.get('local') or self.observe_only:raise ValueError('板端独立运行')
            if cmd=='friction':raise ValueError('摩擦系数固定为 0.125')
            if cmd=='result':
                self.referee.outcome(integer(req['id'],1,2**31-1),integer(req['value'],0,6))
                self.referee.current['source']='手动'
                return
            if cmd in ('trial','sigma'):
                sigma=float(req['value'])
                if not .1<=sigma<=6:raise ValueError('无效误差')
                self.sigma=sigma
                if cmd=='trial' or self.referee.current:self.analyze(sigma)
                return
            if self.fixture and cmd not in ('option','direction','shotpower'):raise ValueError('本地回放只读')
            if not self.online or time.monotonic()-self.last>1.:raise ValueError('板卡未连接')
            remote=self.link.controls if self.link and self.link.controls.status() else None
            if cmd in ('pad','action'):
                if not remote or self.link.scene!=self.data.get('scene'):raise ValueError('平板未就绪')
                if cmd=='pad':remote.write(req['value'])
                else:remote.action(req['value'],req.get('phase'))
                return
            if remote and cmd=='scene' and remote.phase in ('roll','halt','flight','rest','dark'):
                raise ValueError('请先完成本次操作')
            if cmd=='shotpower':
                power=integer(req['value'],1,100)
                if remote:remote.write({'p':power})
                self.power=power;return
            if cmd=='option':
                if self.data.get('locked'):raise ValueError('请先解除锁定')
                self.choice=integer(req['value'],0,1);self.direction=False;self.previous=None
                return
            if cmd in ('direction','pocket','target','scene','restore'):
                self.choice=0;self.previous=None
            if cmd=='direction':
                if self.data.get('locked'):raise ValueError('请先解除锁定')
                self.direction=bool(integer(req['value'],0,1))
                return
            if cmd=='target' and self.data.get('locked'):raise ValueError('请先解除锁定')
            if cmd=='assist':
                self.assist=bool(integer(req['value'],0,1));return
            if cmd=='stream':
                if req['value'] not in ('mixed','fast','image'):raise ValueError('无效采样方式')
                self.stream=req['value'];self.auto_stream=False;return
            if cmd=='key' and req['value']=='lock' and self.data.get('scene')==0 and (not self.data.get('plan_valid') or self.data.get('aiming') or self.data.get('blocked') is not None or self.data.get('held') or not (self.data.get('guide') or {}).get('hardware',self.data.get('build') not in ('d7','d8','d9','da','db','dc'))):
                raise ValueError('尚无可锁定的预测')
            if cmd in ('restore','pocket') and self.data.get('locked'):
                raise ValueError('请先解除锁定')
            if cmd in ('variant','edge','split') and int(self.data['build'],16)<0xd6:
                raise ValueError('需要 D6 固件')
            if cmd=='restore':self.assist=False;self.auto_stream=True;self.direction=True
            if cmd=='glare' and req['value']==2 and self.link and self.link.status()['online'] and self.data['scene']==0:
                self.link.calibrate_until=time.monotonic()+2.
            if cmd=='glare' and req['value']==3:
                if self.data['build'] not in ('d9','da','db','dc'):raise ValueError('左右对比需要 D9 固件')
                if not self.data.get('reference') or self.data.get('black_page'):raise ValueError('请先完成平板黑底采样')
                if self.stream=='fast':self.stream='mixed'
            pairs=controls(cmd,req)
            if cmd=='glare' and req['value']==3:pairs=[(2,0),(3,0)]+pairs
            if cmd=='scene' and req['value']==1:
                pairs+=[(7,16),(2,0),(3,0)]
                if self.data.get('show_map'):pairs+=[(20,1)]
            if cmd=='variant' or (cmd=='scene' and req['value']==3):
                # Return from diagnostic/reflectance views without changing a disabled correction.
                pairs=[(2,0),(3,0)]+([(20,1)] if self.data.get('show_map') else [])+pairs
                if self.stream=='fast':self.stream='mixed'
            if cmd=='restore' and self.data.get('build') in ('d7','d8','d9','da','db','dc'):
                pairs+=[(26,0)]+tablet_profile(self.data['build'],self.data.get('level'))
                if self.data['build']=='dc':pairs+=[(27,1)] # DC2 automatic optics
            if cmd=='target':self.direction=False
            self.jobs.put_nowait(wire(pairs))
            if remote and cmd=='scene':
                remote.set({'s':int(req['value'])})
    def export_board(self):
        f=io.StringIO();w=csv.writer(f)
        w.writerow(['固件','显示帧','相机时间戳','场景','SW2','主机心跳','导入线段','K1','K2','K3','K4',
                    '锁定','台面定位','台球有效','白X','白Y','目标X','目标Y','角度','力度','目标袋','墙格','最短步数','备选步数','无路','杆向','台球模式','效果'])
        with self.lock:w.writerows(self.proof)
        return f.getvalue().encode('utf-8-sig')
    def export(self):
        f=io.StringIO();w=csv.writer(f)
        w.writerow(['序号','固件','锁定帧','角度','力度','摩擦系数','预报袋','实测初段角','角度差','目测消失袋','实际结果','是否命中','直入概率(%)','推演样本','结果来源','目标球'])
        with self.lock:
            for r in self.referee.recent:
                d=r.get('review') or {}
                w.writerow([r['id'],r['build'],r['frame'],r['angle'],r['power'],r['friction']/1000,r['pocket'],r['observed'],r['delta'],r['near'],
                    r['actual'],r['entered'],d.get('hit_pct'),d.get('samples'),r.get('source'),['橙球','黄球','蓝球'][r.get('selected',0)]])
        return f.getvalue().encode('utf-8-sig')
    def update_paths(self,d):
        now=time.monotonic()
        gains=(d.get('wb_r'),d.get('wb_b')) if d.get('wbmode')==2 else None
        profile=(d.get('threshold'),d.get('wbmode'),gains,d.get('correction'),d.get('reference'))
        if profile!=self.profile:
            self.profile=profile;self.tracker=Tracker();self.previous=None
        optical=self.tracker.observe(d)
        enhanced=d['build'] in ('d7','d8','d9','da','db','dc') and d['scene']==0
        aiming=bool(enhanced and self.direction and not d['locked'])
        d.update(aiming=aiming,optical=optical,held=False,options=[],guide=None,option=0,
                 blocked=optical.get('blocked') if optical and not d['locked'] else None)
        self.strokes=[]
        paired=self.link.status() if self.link else {}
        actual=paired.get('power') or self.power
        d.update(shot_power=actual,forecast=None,rolling=paired.get('rolling',False))
        if not enhanced or d['black_page']:
            self.previous=None;self.forecast=None;self.frozen=None;return
        # Once the shot starts leave the pre-shot projection in place.
        # Control angles are for the tablet UI only. The solver never reads them.
        if d['rolling'] and self.frozen:
            d.update(self.frozen[0]);self.strokes=self.frozen[1];return
        if not d['rolling']:self.frozen=None
        if d['locked']:
            self.previous=None
            if not d['rolling'] and (optical or {}).get('marker'):
                self.forecast=forecast(optical,actual,d['friction'])
            if self.forecast and d['table_ok'] and d['plan_valid']:
                d.update(forecast=self.forecast,guide_power=d['power'])
                guide=[[d['cue'],d['ghost'],1],[d['target'],POCKETS[d['pocket']-1].tolist(),2]]
                self.strokes=overlay(d,guide,self.forecast)
            return
        if d['rolling'] and self.previous:
            self.frozen=self.previous
            d.update(self.previous[0]);self.strokes=self.previous[1];return
        # Anchor tolerances to the frame that produced the visible prediction.
        # Comparing only consecutive frames would hide gradual real motion.
        key=(aiming,self.choice,actual,d['friction'],d['request'],d['selected'])
        corners=[v[:2] for v in d['objects'][4:8]]
        plan=(d['balls_ok'],d['plan_valid'],d['pocket'],d['blocked'])
        reuse_options=None
        if self.previous and key==self.route_key and now-self.good_at<.55:
            last=self.previous[0];old=last['optical']
            missing=not optical or not optical.get('cue')
            changed=not old or not old.get('cue')
            turned=False
            if optical and not changed:
                pairs=list(zip([old['cue']]+old['balls'],[optical['cue']]+optical['balls']))
                missing|=any(a and not b for a,b in pairs) or bool(old['marker'] and not optical['marker'])
                changed=any(not a and b or a and b and math.dist(a,b)>(1.25 if i==0 else 1.75)
                            for i,(a,b) in enumerate(pairs))
                if old['marker'] and optical['marker']:
                    turned=abs((old['angle']-optical['angle']+180)%360-180)>.15
                elif optical['marker']:turned=True
                # A small isolated corner excursion is normally a handful
                # of stray pixels. Require a second camera sample for that
                # corner only. Moving the tablet moves several at once.
                shifts=[math.dist(a,b) for a,b in zip(corners,self.corners)]
                out=[i for i,r in enumerate(shifts) if r>2.5]
                if not missing and len(out)==1 and shifts[out[0]]<=6:
                    i=out[0]
                    prev=self.corner_pending
                    changed|=bool(prev and prev[0]==i and prev[1]!=d['measurement']
                                  and math.dist(prev[2],corners[i])<=2.5)
                    self.corner_pending=(i,d['measurement'],corners[i])
                else:
                    changed|=bool(out)
                    self.corner_pending=None
            else:self.corner_pending=None
            lost=missing or (self.plan_key[0] and not d['balls_ok']) or (self.plan_key[1] and not d['plan_valid'])
            # A one-step rounding change in the recommended power used to
            # rebuild the path and hide the angle range on a stationary shot.
            # Actual shot power, choice, target and requested pocket are exact
            # matches in route_key. Compare to the original, never the last poll.
            delta=(d['angle']-self.route_angle+180)%360-180
            stable=plan==self.plan_key and abs(d['power']-self.route_power)<=1
            # Occasionally only the raw homography shifts by 0.3 degrees.
            # Count distinct camera stamps, never repeat frames from HDMI.
            # Confirm only while all filtered centres are exactly unchanged.
            uncertain=(stable and not lost and not changed and .25<=abs(delta)<.6
                       and old['cue']==optical['cue'] and old['balls']==optical['balls'])
            if not uncertain:
                self.angle_votes=0
            elif d['measurement']!=self.angle_stamp:
                sign=1 if delta>0 else -1
                self.angle_votes=sign+(self.angle_votes if self.angle_votes*sign>0 else 0)
                self.angle_stamp=d['measurement']
            stable=stable and (abs(delta)<.25 or (uncertain and abs(self.angle_votes)<3))
            if not changed and not turned and (lost or stable):
                d.update(last);d['held']=lost;self.strokes=self.previous[1]
                if not lost:self.good_at=now
                return
            # The live cue trace depends on the shaft. Pocket candidates and
            # their verified angle band only depend on the ball layout.
            if (turned and stable and not lost and not changed and last['options']
                    and old['cue']==optical['cue'] and old['balls']==optical['balls']):
                reuse_options=last['options']
        self.previous=None
        if reuse_options is None:
            self.angle_stamp=None;self.angle_votes=0
            self.corner_pending=None
        options=candidates(d,optical) if reuse_options is None else reuse_options
        choice=self.choice if len(options)>self.choice else 0
        guide=options[choice] if options else None
        d.update(options=options,option=choice,guide=guide)
        trace=(optical or {}).get('trace')
        lines=(trace or {}).get('lines',[]) if aiming else guide_lines(guide)
        power=strength(trace,d['friction']) if aiming else (guide['power'] if guide else None)
        d['guide_power']=power
        if not lines and trace and not aiming:
            # A pocket may be unreachable. Keep showing the actual stroke.
            lines=trace['lines'][:1];power=strength(trace,d['friction']);d['guide_power']=power
        if lines:
            self.forecast=forecast(optical,actual,d['friction'])
            d['forecast']=self.forecast
            self.strokes=overlay(d,lines,self.forecast,aiming)
            self.previous=({k:d[k] for k in ('aiming','optical','options','option','guide','blocked','guide_power','forecast','shot_power')},self.strokes)
            if reuse_options is None:
                self.route_key=key;self.corners=corners;self.plan_key=plan;self.route_angle=d['angle']
                self.route_power=d['power']
            self.good_at=now
        else:self.previous=None;self.forecast=None
    def ingest(self,p):
        d=console.metadata(p)
        image=None
        if len(p) in (console.PACKET,console.PLANE_PACKET):
            frame=maze_preview.compose(p) if d['route_plane'] else Image.fromarray(console.pixels(p))
            out=io.BytesIO();frame.save(out,'PNG',compress_level=1)
            image='data:image/png;base64,'+base64.b64encode(out.getvalue()).decode('ascii')
        with self.lock:
            # In hardware-only mode decode and record the UART fields verbatim.
            # Do not invoke the host tracker, physics engine or trial worker.
            d['local']=d['build'] in ('db','dc') and (not (d['sw']&2) or self.observe_only)
            if d['local']:
                self.previous=self.frozen=self.forecast=None
                self.strokes=[];self.referee.active=False;self.profile=None
                if not self.data.get('local'):self.proof.clear()
                if not d['linked'] and not d['imported'] and (not self.proof or self.proof[-1][2]!=d['measurement']):
                    valid=d['plan_valid']
                    self.proof.append([d['build'],d['frame'],d['measurement'],d['scene'],int(bool(d['sw']&2)),
                        int(d['linked']),d['imported'],*d['presses'],int(d['locked']),int(d['table_ok']),int(valid),
                        *([*d['cue'],*d['target'],d['angle'],d['power'],d['pocket']] if valid else ['']*7),
                        d['walls'] if d['scene']==2 else '',d['steps'] if d['maze_ok'] else '',d['alternate'] or '',
                        int(d['unreachable']) if d['scene']==2 else '',
                        d['rod_angle'] if d['rod_angle'] is not None else '',
                        ('看杆向' if d['sight'] else '推荐进袋') if d['scene']==0 else '',d['variant']])
                self.online=True;self.last=time.monotonic();self.rx+=1;self.data=d
                return
            # If the user removed the selected colour, release the stale
            # selection once per count change. Never follow transient masks.
            pad=self.link.controls.status() if self.link and d['scene']==0 else None
            if pad and pad.get('phase')=='ready' and not d['locked'] and pad.get('synced'):
                count=pad.get('n',3)
                if count!=getattr(self,'last_count',None) and d['selected']>=count and not self.jobs.full():
                    self.jobs.put_nowait(wire([(26,0)]));self.choice=0;self.previous=None
                self.last_count=count
            if (self.catch.source=='平板' and d['scene']==1 and self.link and
                    self.link.status()['online']):
                d['catch']=self.catch.summary()
            else:self.catch.observe(d)
            try:self.update_paths(d)
            except (ValueError,ArithmeticError,np.linalg.LinAlgError):
                self.previous=None;self.strokes=[]
                d.update(aiming=False,optical=None,held=False,options=[],guide=None,blocked=None,option=0)
            if self.auto_stream:self.stream='image' if d['scene']==3 else 'mixed'
            self.online=True;self.last=time.monotonic();self.rx+=1;self.data=d
            if image:
                self.preview=image;self.image_id+=1
                self.picture_info={k:d[k] for k in ('frame','scene','route_plane','maze_ok','steps','alternate')}
            try:
                if self.referee.observe(d):self.analyze(self.sigma)
            except (ArithmeticError,ValueError):
                self.referee.active=False
    def replay(self):
        # A test-only UART trace. Clearly marked, and no serial device is opened.
        v=Path(self.fixture).read_bytes()
        if not v or len(v)%130:raise ValueError('需要完整的紧凑串口包')
        for j in range(0,len(v),130):
            p=v[j:j+130]
            if p[:4]!=b'LABM' or binascii.crc_hqx(p[:128],65535)!=int.from_bytes(p[-2:],'little'):
                raise ValueError('回放校验失败')
        self.device='RTL'
        for j in range(0,len(v),130):
            self.ingest(v[j:j+130])
            if self.stop.wait(.04):return
        while not self.stop.wait(.08):self.ingest(v[-130:])
    def read_board(self,link):
        link.reset_input_buffer();self.device=link.port
        last_beat=0;preview_at=0;seg_at=0;sent=False
        last_packet=time.monotonic();compact=True
        try:
            for p in console.packets(link,float('inf'),self.stats,alive=lambda:
                    not self.stop.is_set() and time.monotonic()-last_packet<1.6):
                if self.stop.is_set():break
                last_packet=now=time.monotonic()
                self.ingest(p)
                d=self.data
                if d['local'] or self.observe_only:
                    while not self.jobs.empty():self.jobs.get_nowait()
                    last_beat=0;compact=True;sent=False
                    continue
                if last_beat==0 and d['build'] in ('d6','d7','d8','d9','da') and not d['locked'] and d['friction']!=125:
                    console.command(link,23,125)
                if last_beat==0 and (colour:=startup_colour(d)):
                    link.write(wire(colour))
                elif last_beat==0 and d['build'] in ('d7','d8','d9','da','db','dc') and d['threshold']==78 and d['wbmode']==0 and not d['locked']:
                    # Apply measured optics once on factory startup. A user's
                    # manual settings survive reconnection to a running board.
                    link.write(wire(tablet_profile(d['build'])))
                if now-last_beat>.55:
                    console.command(link,0,0);last_beat=now
                while not self.jobs.empty():link.write(self.jobs.get_nowait())
                if len(p)==console.PACKET:preview_at=now+.72
                if len(p)==console.PLANE_PACKET:preview_at=now+.16
                want=self.stream=='fast' or (self.stream=='mixed' and now<preview_at)
                if want!=compact:
                    # Bit 1 requests LABP in maze view only. Older cores
                    # decode bit 0 and keep their standard RGB565 format.
                    console.command(link,8,1 if want else 2);compact=want
                enabled=bool(d['sw']&2)
                replace=d['build'] in ('d7','d8','d9','da','db','dc') and d['scene']==0 and not d['locked']
                if d['build'] in ('d7','d8','d9','da','db','dc') and replace!=d['sight']:
                    console.command(link,25,int(replace))
                strokes=[]
                if enabled and self.assist and self.referee.active:strokes=self.referee.segments()
                elif enabled and (replace or d.get('forecast')):strokes=self.strokes
                if strokes and now>seg_at:
                    link.write(lines_payload(strokes));seg_at=now+.045;sent=True
                elif sent and not strokes:
                    link.write(lines_payload([]));sent=False
            if not self.stop.is_set():raise RuntimeError('未收到板卡状态包，请确认已加载 LAB 固件')
        finally:
            if link.is_open and not self.data.get('local') and not self.observe_only:
                try:link.write(wire([(8,1),(25,0),(64,0),(70,0)]))
                except serial.SerialException:pass
    def run(self):
        if self.fixture:self.replay();return
        while not self.stop.is_set():
            try:
                with console.connect(self.port) as link:self.read_board(link)
            except (serial.SerialException,OSError,RuntimeError,ValueError) as exc:
                with self.lock:
                    self.reason=str(exc);self.online=False;self.referee.active=False
                    while not self.jobs.empty():self.jobs.get_nowait()
                self.stop.wait(1)
        self.online=False

class Handler(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    timeout=8
    def handle(self):
        try:super().handle()
        except ConnectionError:pass
    def log_message(self,*a):pass
    def reply(self,data,ctype='application/json; charset=utf-8',code=200):
        if not isinstance(data,bytes):data=json.dumps(data,allow_nan=False).encode('utf-8')
        if code>=400:self.close_connection=True
        self.send_response(code)
        self.send_header('Cache-Control','no-store')
        self.send_header('Content-Type',ctype)
        self.send_header('Content-Length',str(len(data)))
        self.send_header('X-Content-Type-Options','nosniff')
        self.send_header('Content-Security-Policy',"default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
        self.end_headers()
        try:self.wfile.write(data)
        except (BrokenPipeError,ConnectionResetError):pass
    def valid(self):
        return self.headers.get('Host')==self.server.authority
    def do_GET(self):
        if not self.valid():return self.reply({},code=403)
        u=urlsplit(self.path)
        if u.path=='/state':
            index=parse_qs(u.query).get('picture',['0'])[0]
            return self.reply(self.server.bridge.state(int(index) if index.isdecimal() and len(index)<12 else 0))
        if u.path=='/standalone.csv':return self.reply(self.server.bridge.export_board(),'text/csv; charset=utf-8')
        if u.path=='/records.csv':return self.reply(self.server.bridge.export(),'text/csv; charset=utf-8')
        if u.path=='/':
            return self.reply((ROOT/'index.html').read_bytes().replace(b'__KEY__',self.server.token.encode()),'text/html; charset=utf-8')
        if u.path in ('/studio.js','/studio.css'):
            return self.reply((ROOT/u.path[1:]).read_bytes(),('text/javascript' if u.path.endswith('.js') else 'text/css')+'; charset=utf-8')
        self.reply({},code=404)
    def do_POST(self):
        if not self.valid() or self.path!='/control' or self.headers.get('X-Oracle')!=self.server.token:
            return self.reply({},code=403)
        try:
            n=int(self.headers.get('Content-Length','0'))
            if not 0<n<=1024:raise ValueError('请求长度错误')
            req=json.loads(self.rfile.read(n))
            if not isinstance(req,dict):raise ValueError('请求类型错误')
            response=self.server.bridge.command(req)
        except (ValueError,TypeError,KeyError,queue.Full,OSError) as exc:
            return self.reply({'error':str(exc) or '指令队列忙'},code=400)
        self.reply({'ok':True,**(response or {})})

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port');parser.add_argument('--http',type=int,default=17635)
    parser.add_argument('--no-browser',action='store_true');parser.add_argument('--replay',type=Path)
    parser.add_argument('--cpu',action='store_true')
    args=parser.parse_args()
    app=ThreadingHTTPServer(('127.0.0.1',args.http),Handler)
    app.authority=f'127.0.0.1:{app.server_port}'
    app.bridge=Bridge(args.port,args.replay,'cpu' if args.cpu else 'auto')
    app.token=secrets.token_hex(18)
    app.bridge.worker.start()
    url='http://'+app.authority+'/'
    print('上位机控制台',url,'Ctrl+C to stop',flush=True)
    if not args.no_browser:webbrowser.open(url)
    try:app.serve_forever()
    except KeyboardInterrupt:pass
    finally:
        app.bridge.stop.set();app.bridge.worker.join(timeout=2)
        if app.bridge.link:app.bridge.link.close()
        app.server_close()
if __name__=='__main__':main()
