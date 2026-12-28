"""Opt-in local tablet endpoint. Only scene changes can reach the board."""
from __future__ import annotations
import base64,io,ipaddress,json,secrets,socket,threading,time
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from PIL import Image, ImageOps
from pad import Controls

ROOT=Path(__file__).resolve().parent
NETWORKS=tuple(map(ipaddress.ip_network,('10.0.0.0/8','172.16.0.0/12','192.168.0.0/16')))

def addresses():
    try:
        found=socket.gethostbyname_ex(socket.gethostname())[2]
    except OSError:
        return []
    # Prefer the physical WLAN over Hyper-V/WSL adapters, with manual selection.
    return list(dict.fromkeys(ip for ip in reversed(found)
                              if any(ipaddress.ip_address(ip) in net for net in NETWORKS)))

def qr(url):
    try:
        import cv2
        a=ImageOps.expand(Image.fromarray(cv2.QRCodeEncoder_create().encode(url)),4,255)
        f=io.BytesIO()
        a.resize((a.width*6,a.height*6),Image.Resampling.NEAREST).save(f,'PNG')
        return 'data:image/png;base64,'+base64.b64encode(f.getvalue()).decode('ascii')
    except (ImportError,AttributeError,RuntimeError,OSError):
        return None

def page():
    source=(ROOT.parent/'tablet/ORACLE.html').read_text('utf8')
    script=(ROOT/'sync.js').read_text('utf8')
    return source.replace("connect-src 'none'","connect-src 'self'").replace(
        '</body>','<script>'+script+'</script></body>').encode('utf8')

class Handler(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def handle(self):
        try:super().handle()
        except ConnectionError:pass
    def log_message(self,*a):pass
    def send(self,data,code=200,html=False):
        if code>=400:self.close_connection=True
        self.send_response(code)
        self.send_header('Content-Type',('text/html' if html else 'application/json')+'; charset=utf-8')
        self.send_header('Cache-Control','no-store')
        self.send_header('Referrer-Policy','no-referrer')
        self.send_header('X-Frame-Options','DENY')
        self.send_header('X-Content-Type-Options','nosniff')
        self.send_header('Content-Length',str(len(data)))
        self.end_headers()
        try:self.wfile.write(data)
        except OSError:pass
    def valid(self):
        return not self.server.closed and self.headers.get('Host')==self.server.authority
    def do_GET(self):
        if not self.valid() or self.path!=self.server.path:return self.send(b'{}',404)
        self.send(self.server.html,html=True)
    def do_POST(self):
        s=self.server
        if not self.valid() or self.path!=s.path+'sync' or self.headers.get('X-Tablet')!='1':
            return self.send(b'{}',403)
        if self.headers.get('Origin')!='http://'+s.authority:return self.send(b'{}',403)
        try:
            n=int(self.headers.get('Content-Length','0'))
            if not 1<=n<=1024:raise ValueError
            obj=json.loads(self.rfile.read(n))
            if not isinstance(obj,dict) or type(obj.get('mu')) is not int:raise ValueError
            data=s.exchange(obj)
        except (ValueError,TypeError,KeyError):return self.send(b'{}',400)
        self.send(json.dumps(data).encode())

class Link(ThreadingHTTPServer):
    allow_reuse_address=True
    def __init__(self,owner,ip):
        self.owner=owner;self.controls=Controls()
        self.html=page();self.power=None;self.rolling=False;self.calibrate_until=0;self.scene=None
        self.path='/'+secrets.token_urlsafe(16)+'/'
        self.last=0;self.ack=0;self.closed=False;self.turn=None;self.ticket=None;self.maze=None
        super().__init__((ip,0),Handler)
        self.authority=f'{ip}:{self.server_port}'
        self.url='http://'+self.authority+self.path
        self.image=qr(self.url)
        threading.Thread(target=self.listen_loop,daemon=True).start()
    def listen_loop(self):
        while not self.closed:
            try:self.serve_forever(poll_interval=.1)
            except OSError as exc:
                if getattr(exc,'winerror',None)!=10055:raise
                time.sleep(.5)
    def get_request(self):
        conn,addr=super().get_request()
        conn.settimeout(4)
        return conn,addr
    def close(self):
        self.closed=True
        self.shutdown()
        self.server_close()
    def status(self):
        live=time.monotonic()-self.last<2
        return dict(online=live,maze=self.maze if live else None,mu=self.ack if live else None,power=self.power if live else None,rolling=live and self.rolling,scene=self.scene if live else None,controls=self.controls.status() if live else None)
    def exchange(self,obj):
        b=self.owner
        with b.lock:
            if self.closed or b.link is not self:raise ValueError
            self.last=time.monotonic();self.ack=obj['mu']
            scene=obj.get('scene')
            self.scene=scene if type(scene) is int and 0<=scene<=2 else None
            # Independent check, only after the player taps 验路. Never
            # send a maze grid, route or reference answer to the FPGA.
            check=obj.get('maze')
            self.maze=None
            if self.scene==2 and isinstance(check,dict):
                steps,walls=check.get('steps'),check.get('walls')
                if type(steps) is int and -1<=steps<=170 and type(walls) is int and 0<=walls<=169:
                    alternate=check.get('alternate')
                    if alternate is None or (type(alternate) is int and 0<steps<=alternate<=170):
                        self.maze=dict(steps=steps,walls=walls,alternate=alternate)
            power=obj.get('power')
            self.power=power if type(power) is int and 1<=power<=100 else None
            self.rolling=self.power is not None and obj.get('rolling') is True
            online=b.online and self.last-b.last<1 and bool(b.data.get('friction'))
            r=b.referee.current if b.referee.active and online else None
            if r is not self.turn:
                self.turn=r;self.ticket=secrets.token_hex(12) if r else None
            result=obj.get('shot')
            received=False
            if r and isinstance(result,dict) and result.get('ticket')==self.ticket:
                pockets=result.get('pockets')
                selected=r.get('selected',0)
                if isinstance(pockets,list) and 1<=len(pockets)<=3 and selected<len(pockets):
                    result['pocket']=pockets[selected]
                elif selected!=0:result.pop('pocket',None)
                # Never overwrite an operator entry. Accept one exact match only.
                if (r['actual'] is None and type(result.get('pocket')) is int
                    and result.get('angle')==r['angle'] and result.get('power')==r['power']
                    and result.get('mu')==r['friction'] and 0<=result['pocket']<=6):
                    b.referee.outcome(r['id'],result['pocket'])
                    r['source']='平板'
                    received=True
            catch=b.catch.link(obj.get('catch')) if online and b.data.get('scene')==1 else None
            optics={k:bool(b.data.get(k)) for k in ('black_page','reference','correction','table_ok')} if online else None
            if optics:
                optics['calibrate']=bool(self.calibrate_until>self.last and b.data['scene']==0 and
                    not optics['reference'] and optics['correction'] and not self.rolling and self.power)
                if optics['calibrate']:self.calibrate_until=0
            extra={}
            if online and b.data.get('local'):
                extra['local']=True
                self.controls.pending=None
            elif online and isinstance(obj.get('pad'),dict):
                extra['pad']=self.controls.poll(b,obj,obj['pad'])
            return dict(**extra,mu=b.data['friction'] if online else None,catch=catch,
                        scene=b.data.get('scene') if online else None,optics=optics,
                        ticket=self.ticket if r and r['actual'] is None else None,received=received)
