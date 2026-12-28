"""Composite the two layers of a single FPGA LABP packet for the console."""
from functools import lru_cache
from pathlib import Path
import re

import numpy as np
from PIL import Image
import console

SIZE=(1024,600)
CYAN=(105,207,255)
GOLD=(255,207,85)
PALETTE=[0,0,0,*GOLD,83,245,199,*CYAN]

@lru_cache(maxsize=1)
def font():
    # Read the exact 16x16 glyphs used by oracle_hud. The standalone host
    # can also run without the FPGA sources, retaining the original banner.
    rom=Path(__file__).resolve().parents[1]/'build/user_source/hdl_source/oracle/oracle_font.v'
    if not rom.is_file():return None
    words=np.zeros(4096,dtype='>u2')
    for index,value in re.findall(r"12'd(\d+): bits<=16'h([0-9a-fA-F]+);",rom.read_text(encoding='ascii')):
        words[int(index)]=int(value,16)
    if not words.any():return None
    return np.unpackbits(words.view(np.uint8)).reshape(256,16,16)*255

def banner(image,d):
    # Normal maze HUD only. Preserve the video tap for diagnostic, hidden
    # and calibration views. All numbers come from this picture's header.
    if (d['ui'] in (1,2) or d['ui']==0 and (d['sw']&12)!=12 or d['black_page']
            or d['show_map'] or not d['table_ok']):return
    glyphs=font()
    if glyphs is None:return
    image.paste((37,51,68),(0,0,1024,44))
    def put(col,ids,colour):
        alpha=Image.fromarray(np.hstack([glyphs[i] for i in ids]))
        image.paste(colour,(16*col,16,16*(col+len(ids)),32),alpha)
    def steps(col,count,colour):
        digits=[1+int(v) for v in str(count)]
        put(col-len(digits),digits+[95],colour)
    amber=(255,188,80)
    gray=(156,185,203)
    put(1,[47,48],(241,241,218))
    if d['split']:put(4,[120,121],(73,239,196))
    effects=([128,129],[130,24],[131,132,22,133],[134,135,136,137],
             [128,129,138,139],[64,133],[140,141,142,143],[144,145,139,146])
    put(10,effects[d['variant']],amber)
    if d['maze_ok']:
        put(22,[91,92,93,94],CYAN)
        steps(30,d['steps'],CYAN)
        if d['alternate']:
            put(34,[93,94,3],GOLD)
            steps(41,d['alternate'],GOLD)
    else:put(22,[31,96,97] if d['unreachable'] else [74,75,35,36],GOLD)
    put(49,[27,28] if d['locked'] else [29,30],amber if d['locked'] else gray)
    if d['reference']:put(53,[71,72,73],gray)
    put(58,[55,56],gray)

def compose(packet):
    # Smooth ONLY the photographic background. Never smooth or infer
    # neighbouring route cells, which would join paths across thin walls.
    ink=console.route_plane(packet)
    photo=Image.fromarray(console.pixels(packet)).resize(SIZE,Image.Resampling.BILINEAR)
    banner(photo,console.metadata(packet))
    layer=Image.fromarray(ink)
    layer.putpalette(PALETTE)
    layer=layer.resize(SIZE,Image.Resampling.NEAREST)
    photo.paste(layer.convert('RGB'),(0,0),layer.point([0]+[255]*255,'L'))
    return photo
