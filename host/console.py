"""Headless operator console for ORACLE. No video returned to the monitor by PC.
Requires pyserial and numpy. Raw samples are saved only with --save.
"""
from __future__ import annotations
import argparse
import binascii
import json
import struct
import time
from pathlib import Path
import numpy as np
import serial
from serial.tools import list_ports

MAGIC=b'LABC'
SHORT=b'LABM'
PLANE=b'LABP'
PACKET=128+128*75*2+2
PLANE_PACKET=PACKET+256*150//4
LENGTHS={SHORT:130,MAGIC:PACKET,PLANE:PLANE_PACKET}
VIEWS={'overlay':0,'camera':1,'mask':2,'analysis':3}
KEYS={'lock':1,'live':2,'pocket':4,'scene':8}

def port_name():
    ports=[p.device for p in list_ports.comports()
        if p.vid==0x0403 and p.pid==0x6042 and p.serial_number=='123456789B']
    if len(ports)!=1:
        raise RuntimeError(f'Expected one HX1P35A interface B. Found {ports}. Specify --port manually if needed.')
    return ports[0]

def connect(port=None):
    link=serial.Serial(port or port_name(),2000000,timeout=0.1,write_timeout=0.5)
    if hasattr(link,'set_buffer_size'):
        link.set_buffer_size(rx_size=262144,tx_size=4096)
    return link

def command(link,op,arg):
    link.write(bytes((0xa5,op,arg,0x5a^op^arg)))

def packets(link,deadline,stats,alive=None):
    buf=bytearray()
    while time.monotonic()<deadline and (alive is None or alive()):
        buf+=link.read(max(1,min(PLANE_PACKET,link.in_waiting)))
        while len(buf)>=4:
            indexes=[i for tag in LENGTHS if (i:=buf.find(tag))>=0]
            if not indexes:
                del buf[:-3]
                break
            del buf[:min(indexes)]
            length=LENGTHS[bytes(buf[:4])]
            if len(buf)<length: break
            if binascii.crc_hqx(buf[:length-2],0xffff)!=struct.unpack_from('<H',buf,length-2)[0]:
                del buf[:4]
                stats['crc_errors']+=1
                continue
            record=bytes(buf[:length])
            del buf[:length]
            yield record

def metadata(packet):
    build,mode,seen,keys,frame,ticks,stamp,unique,errors,gain,exp,state=struct.unpack_from('<4B4I3H1B',packet,4)
    info=dict(build=f'{build:02x}',view=mode&3,compact=bool(mode&4),raw=bool(mode&128),seen=f'{seen:02x}',
                route_plane=packet.startswith(PLANE),
                buttons=keys&15,events=keys>>4,frame=frame,ticks=ticks,stamp=stamp,unique=unique,
                errors=errors,exposure=exp,gain=gain,ae_state=state,presses=list(packet[40:44]),
                age_ms=round(((ticks-stamp)&0xffffffff)/50000,3) if stamp else None,
                app=bytes(packet[44:64]).hex())
    if build>=0xb2:
        info.update(read_empty=int(packet[37]),write_full=int(packet[38]),incomplete=int(packet[39]))
    status=int.from_bytes(bytes(packet[31:37]),'little')
    if mode&64:
        info.update(input_words=status&0x3ffff,blocked_words=(status>>18)&511,
                    peak_fifo=(status>>27)&511,wrong_size=(status>>36)&255)
    else:
        info.update(wb_r=(status>>10)&1023,wb_b=status&1023,neutral_pixels=status>>28,level=(status>>20)&255)
    scene,flags,valid,result=packet[44:48]
    dots=[list(struct.unpack_from('<3H',packet,48+6*i)) for i in range(8)]
    if build>=0xd7:
        packed=sum(((dot[0]>>12)|((dot[1]>>12)<<4))<<(8*i) for i,dot in enumerate(dots))
        info['extras']=[[(packed>>j&4095)*.25,(packed>>(j+12)&4095)*.25,packed>>(j+24)&255] for j in (0,32)]
    for dot in dots:
        for i in (0,1):
            dot[i]=(dot[i]&1023)+((dot[i]>>10)&3)*.25
    measured,angle,power,pocket,cut,gx,gy,cx,cy,ox,oy,endx,endy,fps,wbmode,minv,req,imported,radius=struct.unpack_from('<IH2B9H6B',packet,96)
    info.update(sight=bool(radius&128) if build>=0xd7 else False,selected=(req>>6) if build>=0xd7 else 0)
    if build>=0xd6:
        info.update(friction=((cut>>12)<<4)|(angle>>12),edge=(imported&192)|((pocket>>3)<<1)|(power>>7),
                    split=bool(radius&64))
        radius&=63;imported&=63;cut&=4095;pocket&=7;angle&=4095;power&=127
    else:
        info.update(friction=125,edge=40,split=False)
    coords=(gx,gy,cx,cy,ox,oy,endx,endy)
    settings=sum((int(v)>>10)<<(i*6) for i,v in enumerate(coords))
    gx,gy,cx,cy,ox,oy,endx,endy=(int(v)&1023 for v in coords)
    info.update(black_page=bool(scene&128),reference=bool(scene&64),sampling=bool(scene&32),
        correction=bool(scene&16),show_map=bool(scene&8),hot_tiles=settings>>40,
        corrected_tiles=endy if build>=0xd9 and not (scene&3) else None,
        brightness=((settings>>16)&255)-128,contrast=(settings>>8)&255,saturation=settings&255,
        patch=[(settings>>32&255)*4,(settings>>24&255)*4])
    if build<0xd4:info.update(brightness=0,contrast=128,saturation=128,patch=[512,300])
    info.update(scene=scene&3,table_ok=bool(result&128),balls_ok=bool(scene&4),grade=wbmode&63,ui=flags>>6,sw=flags&15,locked=bool(flags&16),linked=bool(flags&32),
        mask=valid,objects=dots,plan_valid=bool(result&32) and (scene&3)==0,ray_valid=bool(result&16),
        maze_ok=bool(result&32) and (scene&3)==2,unreachable=bool(result&8) and (scene&3)==2,steps=endx,walls=endy,
        alternate=oy if build>=0xdb and (scene&3)==2 and (result&32) and 0<oy<=170 else None,
        ray_hit=bool(result&8),late=(result>>6)&1,bounces=0 if build>=0xdc and (scene&3)==0 else result&7,
        rod_angle=(((result&3)<<10)|endx)/10 if build>=0xdc and (scene&3)==0 and result&4 else None,
        measurement=measured,angle=angle/10,power=power,pocket=pocket+1 if pocket<6 else None,
        cut=cut/10,ghost=[gx,gy],cue=[cx,cy],target=[ox,oy],end=[endx,endy],
        fps=fps,wbmode=wbmode>>6,threshold=minv,request=req&7,variant=(req>>3)&7,imported=imported,radius=radius)
    return info

def pixels(packet):
    if len(packet) not in (PACKET,PLANE_PACKET): raise ValueError("Metadata-only packet")
    v=np.frombuffer(packet,dtype='<u2',count=9600,offset=128).reshape(75,128).astype(np.uint32)
    return np.stack((((v>>11)*255+15)//31,(((v>>5)&63)*255+31)//63,((v&31)*255+15)//31),axis=-1).astype(np.uint8)

def route_plane(packet):
    """Exact 4x4 HDMI cells, not a maze reconstructed from the thumbnail."""
    if len(packet)!=PLANE_PACKET or not packet.startswith(PLANE) or packet[5]&0xbf!=0x28:
        raise ValueError('Expected a maze preview with an overlay plane')
    p=np.frombuffer(packet,dtype=np.uint8,count=9600,offset=PACKET-2)
    return ((p[:,None]>>np.array([0,2,4,6],dtype=np.uint8))&3).reshape(150,256)

def difference32(a,b): return (a-b)&0xffffffff

def summarize(records,stats):
    if not records: return {**stats,'packets':0}
    first,last=records[0],records[-1]
    # 50 MHz wraps every 85.899 s. Integrate successive packet intervals.
    dt=sum(difference32(b['ticks'],a['ticks']) for a,b in zip(records,records[1:]))/50e6
    result={**stats,'packets':len(records),'first':first,'last':last,
            'elapsed_board_s':round(dt,3),'raster_errors':difference32(last['errors'],first['errors']),
            'seen_values':sorted({r['seen'] for r in records})}
    if dt:
        result['display_hz']=round(difference32(last['frame'],first['frame'])/dt,4)
        result['new_stamp_hz']=round(difference32(last['unique'],first['unique'])/dt,4)
    for name in ['age_ms','mean','std','peak_fifo','input_words','blocked_words',
                 'read_empty','write_full','incomplete','wrong_size','late','fps','wb_r','wb_b']:
        values=[r[name] for r in records if r.get(name) is not None]
        if values: result[name+'_min_median_max']=np.round(np.percentile(values,[0,50,100]),3).tolist()
    return result

def capture(link,seconds,limit=0,save=None,skip=0,verbose=False,log=None):
    stats={'crc_errors':0}
    records=[]
    frames=[]
    planes=[]
    deadline=time.monotonic()+seconds
    for p in packets(link,deadline,stats):
        if skip:
            skip-=1
            continue
        data=metadata(p)
        if len(p) in (PACKET,PLANE_PACKET):
            pix=pixels(p)
            data.update(mean=round(float(pix.mean()),2),std=round(float(pix.std()),2))
        if verbose: print(json.dumps(data),flush=True)
        if log is not None:
            log.write(json.dumps(data)+'\n')
            log.flush()
        records.append(data)
        if save and len(p)==PACKET: frames.append(np.frombuffer(p,dtype=np.uint8))
        if save and len(p)==PLANE_PACKET: planes.append(np.frombuffer(p,dtype=np.uint8))
        if limit and len(records)>=limit: break
    if frames or planes:
        arrays={'packets':np.stack(frames) if frames else np.empty((0,PACKET),np.uint8)}
        if planes:arrays['plane_packets']=np.stack(planes)
        np.savez_compressed(save,**arrays)
    summary=summarize(records,stats)
    return summary

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--port')
    p.add_argument('--seconds',type=float,default=3.0)
    p.add_argument('--limit',type=int,default=0)
    p.add_argument('--view',type=int,choices=range(4))
    p.add_argument('--tap',choices=['raw','output'])
    p.add_argument('--audit',choices=['on','off'],help='Replace AWB metadata with input FIFO measurements')
    p.add_argument('--threshold',type=int,choices=range(24,241),metavar='24..240')
    p.add_argument('--page',type=int,choices=range(4),help='0 billiards, 1 intercept, 2 maze, 3 image effects')
    p.add_argument('--button',choices=KEYS)
    p.add_argument('--save',type=Path,help='Optional telemetry and RGB565 .npz snapshot file')
    p.add_argument('--report',type=Path,help='Summary only, without images')
    p.add_argument('--log',type=Path,help='Per-frame counters as JSONL')
    p.add_argument('--verbose',action='store_true')
    p.add_argument('--compact',action='store_true',help='130-byte measurement every display frame')
    p.add_argument('--wb',nargs=3,type=int,metavar=('MODE','R','B'))
    p.add_argument('--pocket',type=int,choices=range(7))
    args=p.parse_args()
    if args.compact and args.save: p.error('Cannot save pictures with --compact')
    with connect(args.port) as link:
        link.reset_input_buffer()
        command(link,8,int(args.compact))
        if args.wb:
            mode,r,b=args.wb
            if not 0<=mode<=3 or not 128<=r<=1020 or not 128<=b<=1020: p.error('expected mode 0..3 and R B in 128..1020')
            command(link,10,r//4);command(link,11,b//4);command(link,12,mode)
        if args.pocket is not None:command(link,9,args.pocket-1 if args.pocket else 7)
        if args.view is not None: command(link,2,args.view)
        if args.tap: command(link,3,int(args.tap=='raw'))
        if args.audit: command(link,5,int(args.audit=='on'))
        if args.threshold is not None: command(link,4,args.threshold)
        if args.page is not None: command(link,6,args.page)
        if args.button: command(link,1,KEYS[args.button])
        skip=3 if args.compact or args.wb or args.view is not None or args.tap or args.button or args.audit or args.threshold or args.page is not None else 0
        log=open(args.log,'w',encoding='utf8') if args.log else None
        try:
            summary=capture(link,args.seconds,args.limit,args.save,skip,args.verbose,log)
        finally:
            if log: log.close()
            if not args.compact: command(link,8,1)
        js=json.dumps(summary,indent=2)
        if args.report: args.report.write_text(js,encoding='utf8')
        print(js)
        if not summary['packets']: raise SystemExit('No valid frames from the FPGA')
if __name__=='__main__': main()
