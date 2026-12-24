#!/usr/bin/env python3
"""Draws the first version of the DIP-CR schematic, for KiCad 10.

    ./draw_schematic.py NEW_FOLDER

Only needed to start again from zero: it knows nothing about changes made in KiCad. So it
only writes to a folder without a schematic. Then load and save the files once with KiCad:

    kicad-cli sch upgrade --force NEW_FOLDER/DIP-CR.kicad_sch
    kicad-cli sym upgrade --force NEW_FOLDER/DIP-CR.kicad_sym

Needs KiCad's own symbols. If they are not in /usr/share/kicad/symbols, set
KICAD10_SYMBOL_DIR. Positions are in mm on an A3 sheet, y goes down.
"""
import math
import os
import re
import sys
import uuid

if len(sys.argv) != 2 or sys.argv[1].startswith('-'):
    sys.exit(__doc__)
OUT = sys.argv[1]
NAME = 'DIP-CR'
if os.path.exists(f'{OUT}/{NAME}.kicad_sch'):
    sys.exit(f'{OUT} already has a schematic. Choose a new folder.')
SYM = os.environ.get('KICAD10_SYMBOL_DIR', '/usr/share/kicad/symbols') + '/'
if not os.path.isdir(SYM):
    sys.exit(f'No KiCad symbols in {SYM}: set KICAD10_SYMBOL_DIR')
NS=uuid.UUID('6f1c1f0e-6a43-4b57-9d0c-c81610000000'); cnt=0
def uid():
    global cnt; cnt+=1; return str(uuid.uuid5(NS,str(cnt)))
ROOT=str(uuid.uuid5(NS,'root'))
P=2.54
def n(v): return f'{round(v,4):g}'
def q(s): return '"'+s.replace('\\','\\\\').replace('"','\\"').replace('\n','\\n')+'"'

# ---------- own symbols ----------
lib={}      # lib_id -> (text for lib_symbols, {pin number: (x,y,angle)})
own=[]      # texts for DIP-CR.kicad_sym
def prop(k,v,x=0,y=0,hide=False,just=None,size=1.27,rot=0,ind=''):
    return f'(property {q(k)} {q(v)} (at {n(x)} {n(y)} {rot}) {"(hide yes) " if hide else ""}(effects (font (size {size} {size})){f" (justify {just})" if just else ""}))'
def pin(num,name,typ,x,y,a,l=2.54):
    return f'(pin {typ} line (at {n(x)} {n(y)} {a}) (length {l}) (name {q(name)} (effects (font (size 1.27 1.27)))) (number {q(num)} (effects (font (size 1.27 1.27)))))'
def make(name,W,left,right,top,bottom,desc,fp,ds,texts=(),rows=None,pl=2.54):
    """pins: (row, number, name, type); origin = row 0, x centre; y up in the library"""
    rows=rows if rows is not None else max([r for r,*_ in left+right])
    pins=[]; pos={}
    for r,num,nm,t in left:  pins.append(pin(num,nm,t,-W-pl,-r*P,0,pl)); pos[num]=(-W-pl,-r*P,180)
    for r,num,nm,t in right: pins.append(pin(num,nm,t,W+pl,-r*P,180,pl)); pos[num]=(W+pl,-r*P,0)
    for i,(num,nm,t) in enumerate(top): pins.append(pin(num,nm,t,i*P,2*P,270)); pos[num]=(i*P,2*P,90)
    for i,(num,nm,t) in enumerate(bottom): pins.append(pin(num,nm,t,i*P,-(rows+2)*P,90)); pos[num]=(i*P,-(rows+2)*P,270)
    g=f'(rectangle (start {n(-W)} {n(P)}) (end {n(W)} {n(-(rows+1)*P)}) (stroke (width 0.254) (type default)) (fill (type background)))'
    for t,x,y in texts: g+=f'(text {q(t)} (at {n(x)} {n(y)} 0) (effects (font (size 1.27 1.27) (bold yes))))'
    pr=prop('Reference','U' if not name.startswith('Tang') else 'A',-W,P+1.27,just='left')+prop('Value',name,-W,-(rows+1)*P-1.27,just='left')+prop('Footprint',fp,hide=True)+prop('Datasheet',ds,hide=True)+prop('Description',desc,hide=True)
    def t(root): return f'(symbol {q(root)} (pin_names (offset 1.016)) (exclude_from_sim no) (in_bom yes) (on_board yes) {pr} (symbol {q(name+"_0_1")} {g}) (symbol {q(name+"_1_1")} {" ".join(pins)}) (embedded_fonts no))'
    own.append(t(name)); lib['DIP-CR:'+name]=(t('DIP-CR:'+name),pos,(W,rows))
    return 'DIP-CR:'+name
DIP='Package_DIP:DIP-%s_Socket'
B,I,O,TO,PI,PO,PA,OC='bidirectional','input','output','tri_state','power_in','power_out','passive','open_collector'

CPU=make('W65C816S_DIP40',10.16,
 [(0,'40','~{RES}',I),(1,'37','PHI2',I),(3,'34','R/~{W}',TO),(4,'39','VDA',O),(6,'4','~{IRQ}',I),(7,'6','~{NMI}',I),(8,'3','~{ABORT}',I),(9,'2','RDY',B),(10,'36','BE',I),
  (13,'7','VPA',O),(14,'1','~{VP}',O),(15,'5','~{ML}',O),(16,'35','E',O),(17,'38','M/X',O)],
 [(i,str((9 if i<12 else 10)+i),f'A{i}',TO) for i in range(16)]+[(17+i,str(33-i),f'D{i}',B) for i in range(8)],
 [('8','VDD',PI)],[('21','VSS',PI)],'16-bit CPU, DIP-40',DIP%'40_W15.24mm','https://www.westerndesigncenter.com/wdc/documentation/w65c816s.pdf')
VIA=make('W65C22S_DIP40',10.16,
 [(i,str(33-i),f'D{i}',B) for i in range(8)]+[(9+i,str(38-i),f'RS{i}',I) for i in range(4)]+
 [(13,'24','CS1',I),(15,'23','~{CS2}',I),(16,'22','R/~{W}',I),(17,'25','PHI2',I),(18,'34','~{RES}',I),(20,'21','~{IRQ}',O)],
 [(i,str(2+i),f'PA{i}',B) for i in range(8)]+[(8,'40','CA1',I),(9,'39','CA2',B)]+[(11+i,str(10+i),f'PB{i}',B) for i in range(8)]+[(19,'18','CB1',B),(20,'19','CB2',B)],
 [('20','VDD',PI)],[('1','VSS',PI)],'Versatile interface adapter, S version (3.3 V), DIP-40',DIP%'40_W15.24mm','https://www.westerndesigncenter.com/wdc/documentation/w65c22.pdf')
LVC=make('SN74LVC245AN',7.62,
 [(i,str(18-i),f'B{i+1}',TO) for i in range(8)],
 [(i,str(2+i),f'A{i+1}',TO) for i in range(8)]+[(8,'19','~{OE}',I),(9,'1','DIR',I)],
 [('20','VCC',PI)],[('10','GND',PI)],'8-bit bus transceiver, 5 V tolerant inputs, DIP-20. DIR high = A to B',DIP%'20_W7.62mm','https://www.ti.com/lit/ds/symlink/sn74lvc245a.pdf')
REG=make('MCP1700-1802E_TO',7.62,[(0,'2','VIN',PI)],[(0,'3','VOUT',PO)],[],[('1','GND',PI)],'1.8 V 250 mA regulator, TO-92. Pins: 1 GND, 2 VIN, 3 VOUT','Package_TO_SOT_THT:TO-92_Inline','http://ww1.microchip.com/downloads/en/DeviceDoc/20001826D.pdf',rows=0)
# Headers as on Sipeed's drawings: number = FPGA pin, or a name
H9L=[38,37,36,39,25,26,27,28,29,30,33,34,40,35,41,42,51,53,54,55,56,57,68,69]
H9R=[63,86,85,84,83,82,81,80,79,77,76,75,74,73,72,71,70,'5V',48,49,31,32,'GND','3V3']
H20L=[73,74,75,85,77,15,16,27,28,25,26,29,30,31,17,20,19,18,'3V3','GND']
H20R=['5V','GND',76,80,42,41,56,54,51,48,55,49,86,79,'GND','3V3',72,71,53,52]
def nano(name,L,LJ,R,RJ,ds):
    t=lambda v: PO if v in('5V','3V3') else PI if v=='GND' else B
    nm=lambda v: v if isinstance(v,str) else f'{v}'
    return make(name,11.43,[(i,f'{LJ}.{i+1}',nm(v),t(v)) for i,v in enumerate(L)],[(i,f'{RJ}.{i+1}',nm(v),t(v)) for i,v in enumerate(R)],[],[],
      'FPGA board, seen from the top, USB-C at the top. Pin name = FPGA pin number in the .cst file','',ds,[(LJ,-5.08,-P*(len(L)//2-.5)),(RJ,5.08,-P*(len(L)//2-.5)),('USB-C',0,1.27-.6)],pl=6.35)
N9=nano('Tang_Nano_9K',H9L,'J5',H9R,'J6','https://wiki.sipeed.com/hardware/en/tang/Tang-Nano-9K/Nano-9K.html')
N20=nano('Tang_Nano_20K',H20L,'J6',H20R,'J5','https://wiki.sipeed.com/hardware/en/tang/tang-nano-20k/nano-20k.html')

# ---------- KiCad's own symbols ----------
def block(s,i):
    d=0; j=i; st=False
    while True:
        c=s[j]
        if st:
            if c=='\\': j+=1
            elif c=='"': st=False
        elif c=='"': st=True
        elif c=='(': d+=1
        elif c==')':
            d-=1
            if d==0: return s[i:j+1]
        j+=1
def props(t):
    r={}
    for m in re.finditer(r'\n\t\t\(property "([^"]*)"',t): r[m[1]]=block(t,m.start()+3)
    return r
def stock(l,name):
    s=open(SYM+l+'.kicad_sym').read(); t=block(s,s.index(f'(symbol "{name}"')); m=re.search(r'\(extends "([^"]*)"',t)
    if m:
        b=m[1]; bt=block(s,s.index(f'(symbol "{b}"')); dp=props(t)
        for k,v in props(bt).items():
            if k in dp: bt=bt.replace(v,dp[k],1)
        t=bt.replace(f'"{b}"',f'"{name}"',1).replace(f'"{b}_',f'"{name}_')
    pos={}
    for a in re.finditer(r'\(pin \w+ \w+\s*\(at ([-\d.]+) ([-\d.]+) (\d+)\).*?\(number "([^"]*)"',t,re.S): pos[a[4]]=(float(a[1]),float(a[2]),(int(a[3])+180)%360)
    lid=f'{l}:{name}'; lib[lid]=(t.replace(f'(symbol "{name}"',f'(symbol "{lid}"',1),pos,None); return lid
R_=stock('Device','R'); C_=stock('Device','C'); CP=stock('Device','C_Polarized'); BAT=stock('Diode','BAT85'); USB=stock('Connector','USB_A')
RAM=stock('Memory_RAM','AS6C4008-55PCN'); HD=stock('Connector_Generic','Conn_02x12_Odd_Even'); JP=stock('Jumper','Jumper_2_Open')
PW={k:stock('power',k) for k in('+3V3','+1V8','+5V','GND','PWR_FLAG')}

# ---------- drawing ----------
out=[]; pwr=0; used={}
def place(lid,ref,val,x,y,rot=0,fp='',refat=None,valat=None,extra='',hidev=False,mirror=False):
    pins=lib[lid][1]; u=uid()
    def tr(px,py,a):
        X,Y=px,-py
        for _ in range((rot//90)%4): X,Y=Y,-X
        return round(x+X,4),round(y+Y,4),(a+rot)%360
    ra=refat or (x,y-5.08,None); va=valat or (x,y+5.08,None)
    pw=lid.startswith('power:')
    s=f'(symbol (lib_id {q(lid)}) (at {n(x)} {n(y)} {rot}) (unit 1) (body_style 1) (exclude_from_sim no) (in_bom yes) (on_board yes) (in_pos_files yes) (dnp no) (uuid "{u}") '
    tr0=rot%180
    s+=prop('Reference',ref,ra[0],ra[1],pw,ra[2],rot=tr0)+prop('Value',val,va[0],va[1],hidev,va[2],rot=tr0)+prop('Footprint',fp,x,y,True)
    ds=re.search(r'\(property "Datasheet" "([^"]*)"',lib[lid][0]); de=re.search(r'\(property "Description" "((?:[^"\\]|\\.)*)"',lib[lid][0])
    s+=prop('Datasheet',ds[1] if ds else '',x,y,True)+f'(property "Description" "{de[1] if de else ""}" (at {n(x)} {n(y)} 0) (hide yes) (effects (font (size 1.27 1.27))))'
    s+=''.join(f'(pin {q(k)} (uuid "{uid()}"))' for k in pins)
    s+=f'(instances (project {q(NAME)} (path "/{ROOT}" (reference {q(ref)}) (unit 1)))))'
    out.append(s); return {k:tr(*v) for k,v in pins.items()}
def wire(*pts):
    for a,b in zip(pts,pts[1:]): out.append(f'(wire (pts (xy {n(a[0])} {n(a[1])}) (xy {n(b[0])} {n(b[1])})) (stroke (width 0) (type default)) (uuid "{uid()}"))')
def junc(x,y): out.append(f'(junction (at {n(x)} {n(y)}) (diameter 0) (color 0 0 0 0) (uuid "{uid()}"))')
def label(t,x,y,rot=0,just='left'): out.append(f'(label {q(t)} (at {n(x)} {n(y)} {rot}) (effects (font (size 1.27 1.27)) (justify {just} bottom)) (uuid "{uid()}"))')
def nc(p): out.append(f'(no_connect (at {n(p[0])} {n(p[1])}) (uuid "{uid()}"))')
def vis(t): return len(t.replace('~{','').replace('}',''))
def net(p,t,L=None):
    """wire stub with a label that reads from the pin outwards; every end is connected"""
    x,y,a=p; L=L or max(math.ceil((vis(t)*1.19+.5)/P)*P,5.08)
    if a==0: wire((x,y),(x+L,y)); label(t,x+L,y,180,'right')
    elif a==180: wire((x,y),(x-L,y)); label(t,x-L,y,0,'left')
def power(k,x,y,rot=0,txt=None):
    global pwr; pwr+=1; d={'GND':(0,3.81),'PWR_FLAG':(0,-4.2)}.get(k,(0,-3.81))
    dx,dy=d
    for _ in range((rot//90)%4): dx,dy=dy,-dx
    j=None
    if dx: j='left' if (dx>0)==(rot==270) else 'right'; dx*=.75     # KiCad mirrors the alignment at 90 degrees
    place(PW[k],('#FLG' if k=='PWR_FLAG' else '#PWR')+f'{pwr:03d}',k,x,y,rot,valat=(x+dx,y+dy,j))
def pside(p,k):
    """power symbol sideways at a left or right pin"""
    x,y,a=p; X=x+(P if a==0 else -P); wire((x,y),(X,y))
    power(k,X,y,(270 if a==0 else 90) if k!='GND' else (90 if a==0 else 270))
def text(t,x,y,size=1.27,bold=False,just='left top',color=None):
    c=f' (color {color})' if color else ''
    out.append(f'(text {q(t)} (exclude_from_sim no) (at {n(x)} {n(y)} 0) (effects (font (size {size} {size}){" (bold yes)" if bold else ""}{c}) (justify {just})) (uuid "{uid()}"))')
def rect(x1,y1,x2,y2,w=0,fill='(type none)',col='0 0 194 1'): out.append(f'(rectangle (start {n(x1)} {n(y1)}) (end {n(x2)} {n(y2)}) (stroke (width {w}) (type solid) (color {col})) (fill {fill}) (uuid "{uid()}"))')
def line(*pts,w=.3,col='0 0 194 1'): out.append(f'(polyline (pts {" ".join(f"(xy {n(a)} {n(b)})" for a,b in pts)}) (stroke (width {w}) (type solid) (color {col})) (fill (type none)) (uuid "{uid()}"))')
def frame(t,x1,y1,x2,y2): rect(x1,y1,x2,y2); text(t,x1+1.5,y1+1.5,2.2,True,color='0 0 194 1')
def head(ref,val,x,y,W): return dict(refat=(x-W,y-3.81,'left'),valat=(x-W,y-3.81,'left'))

RES='~{RES}'; IRQ='~{IRQ}'
# --- 9K and address converters
frame('SYSTEM CONTROLLER (Tang Nano 9K)  AND  ADDRESS MULTIPLEXER',12.7,12.7,146.05,109.22)
y0=27.94
a=place(N9,'A1','Tang Nano 9K',50.8,y0,refat=(38.1,y0-6.35,'left'),valat=(38.1,y0-3.81,'left'))
L9={1:'~{AV_CS}',2:'~{RAM0_CE}',3:'~{VIA_CS}',4:'~{RAM1_CE}',**{5+i:f'D{i}' for i in range(8)},13:'R/~{W}',14:'PHI2',15:'VDA',16:'VIA_PHI2',17:IRQ,18:'~{NMI}',19:'RAM_A13',20:'RAM_A14',21:'RAM_A15',22:'RAM_A16'}
for i,t in L9.items(): net(a[f'J5.{i}'],t)
nc(a['J5.23']); nc(a['J5.24'])
R9={1:RES,10:'~{MUX_HI_OE}',11:'~{MUX_LO_OE}',19:'RAM_A17',20:'RAM_A18',21:'~{RAM_OE}',22:'~{VP}'}
for i,t in R9.items(): net(a[f'J6.{i}'],t)
for i in range(12,18): nc(a[f'J6.{i}'])
net(a['J6.18'],'+5V_9K'); pside(a['J6.23'],'GND'); pside(a['J6.24'],'+3V3')
yU2=y0+P; yU3=y0+19*P; xU=119.38
u2=place(LVC,'U2','SN74LVC245AN',xU,yU2,fp=DIP%'20_W7.62mm',refat=(xU+4.45,yU2-6.35,'left'),valat=(xU+4.45,yU2-3.81,'left'))
u3=place(LVC,'U3','SN74LVC245AN',xU,yU3,fp=DIP%'20_W7.62mm',refat=(xU+4.45,yU3-6.35,'left'),valat=(xU+4.45,yU3-3.81,'left'))
for i in range(8):
    p=a[f'J6.{i+2}']; h=u2[str(18-i)]; l=u3[str(18-i)]; xb=104.14-i*P
    wire(p[:2],(xb,p[1]),h[:2]); wire((xb,p[1]),(xb,l[1]),l[:2]); junc(xb,p[1]); label(f'MUX_A{i}',p[0]+1.27,p[1])
for i in range(8): net(u2[str(2+i)],f'A{8+i}',7.62); net(u3[str(2+i)],f'A{i}',7.62)
net(u2['19'],'~{MUX_HI_OE}',15.24); net(u3['19'],'~{MUX_LO_OE}',15.24)
for u in(u2,u3): pside(u['1'],'+1V8'); power('+1V8',*u['20'][:2]); power('GND',*u['10'][:2])
text('PHI2 low:  U2 on, the 9K sees A8-A15\nPHI2 high: U3 on, the 9K sees A0-A7\nU2 and U3 run on 1.8 V: 9K pins 79-86\ndo not accept 3.3 V',15.24,92.71)
text('Leave the SD slot and both LCD\nconnectors of the 9K empty.',68.58,99.06)

# --- CPU
frame('CPU',148.59,12.7,209.55,109.22); xc=180.34
c=place(CPU,'U1','W65C816S6TPG-14',xc,y0,fp=DIP%'40_W15.24mm',refat=(xc+4.45,y0-6.35,'left'),valat=(xc+4.45,y0-3.81,'left'))
for k,t in {'40':RES,'37':'PHI2','34':'R/~{W}','39':'VDA','4':IRQ,'6':'~{NMI}','3':'~{ABORT}','2':'RDY','36':'BE','1':'~{VP}'}.items(): net(c[k],t,10.16)
for k in('7','5','35','38'): nc(c[k])
for i in range(16): net(c[str((9 if i<12 else 10)+i)],f'A{i}',7.62)
for i in range(8): net(c[str(33-i)],f'D{i}',7.62)
power('+3V3',*c['8'][:2]); power('GND',*c['21'][:2])
text('PHI2: 1 to 16 MHz, set in $DF07',151.13,102.87)

# --- SRAM
frame('SRAM, 512 KB each',212.09,12.7,317.5,109.22); yr=y0+22.86
for k,(ref,xr) in enumerate((('U4',240.03),('U5',290.83))):
    m=place(RAM,ref,'AS6C4008-55PCN',xr,yr,fp=DIP%'32_W15.24mm',refat=(xr+4.45,yr-30.48,'left'),valat=(xr+4.45,yr-27.94,'left'))
    names=dict(zip(['12','11','10','9','8','7','6','5','27','26','23','25'],[f'A{i}' for i in range(12)])); names|=dict(zip(['4'],['A12'])); names|=dict(zip(['28','3','31','2','30','1'],[f'RAM_A{i}' for i in range(13,19)]))
    for p,t in names.items(): net(m[p],t,10.16)
    for i,p in enumerate(['13','14','15','17','18','19','20','21']): net(m[p],f'D{i}',7.62)
    net(m['22'],f'~{{RAM{k}_CE}}',10.16); net(m['24'],'~{RAM_OE}',10.16); net(m['29'],'R/~{W}',10.16)
    power('+3V3',*m['32'][:2]); power('GND',*m['16'][:2])
text('U5 is optional: leave its socket empty with a single SRAM.\nA0-A12 and R/W come from the CPU, RAM_A13-RAM_A18 from the MMU in the 9K.',214.63,99.06)

# --- VIA
frame('VIA, $DD00',320.04,12.7,407.67,109.22); xv=349.25
v=place(VIA,'U6','W65C22S6TPG-14',xv,y0,fp=DIP%'40_W15.24mm',refat=(xv+4.45,y0-6.35,'left'),valat=(xv+4.45,y0-3.81,'left'))
for i in range(8): net(v[str(33-i)],f'D{i}',7.62)
for i in range(4): net(v[str(38-i)],f'A{i}',7.62)
for k,t in {'23':'~{VIA_CS}','22':'R/~{W}','25':'VIA_PHI2','34':RES,'21':'~{VIA_IRQ}'}.items(): net(v[k],t,12.7)
pside(v['24'],'+3V3'); power('+3V3',*v['20'][:2]); power('GND',*v['1'][:2])
vp={**{str(2+i):f'PA{i}' for i in range(8)},'40':'CA1','39':'CA2',**{str(10+i):f'PB{i}' for i in range(8)},'18':'CB1','19':'CB2'}
for k,t in vp.items(): net(v[k],t,5.08)
xh=386.08; yh=y0+P*7
h=place(HD,'J1','VIA ports',xh,yh,fp='Connector_PinHeader_2.54mm:PinHeader_2x12_P2.54mm_Vertical',refat=(xh+1.27,yh-17.78,None),valat=(xh+1.27,yh-15.24,None))
hn=['+3V3','+3V3']+[f'PA{i}' for i in range(8)]+['CA1','CA2']+[f'PB{i}' for i in range(8)]+['CB1','CB2','GND','GND']
for i,t in enumerate(hn):
    p=h[str(i+1)]
    if t in PW: pside(p,t)
    else: net(p,t,5.08)
text('VIA_PHI2 is always 1 MHz.\nUse the W65C22S. The N version\nneeds 5 V.',322.58,99.06-3.81)
text('J1: the pin order can still change.\nAll lines are 3.3 V.',368.3,73.66)

# --- 20K
yb=130.81
frame('AUDIO / VIDEO (Tang Nano 20K), $DE00  AND  ITS ADDRESS MULTIPLEXER',12.7,111.76,170.18,195.58)
b=place(N20,'A2','Tang Nano 20K',50.8,yb,refat=(38.1,yb-6.35,'left'),valat=(38.1,yb-3.81,'left'))
L20={1:'VMUX_A0',2:'VMUX_A1',4:'VMUX_A2',5:'R/~{W}',6:'~{AV_CS}',7:'~{MUX_HI_OE}',15:'VMUX_A4',16:'VMUX_A5',17:'VMUX_A6',18:'VMUX_A7',8:'D0',9:'D1',12:'D2',13:'D3',14:'D4'}
R20={4:'VMUX_A3',5:'D7',6:'D6',10:'D5',12:IRQ,14:RES,17:'USB_D-',18:'USB_D+'}
for i in range(1,20):
    p=b[f'J6.{i}']; net(p,L20[i]) if i in L20 else nc(p)
pside(b['J6.20'],'GND')
for i in range(2,21):
    p=b[f'J5.{i}']
    if i in R20: net(p,R20[i])
    elif i in(2,15): pside(p,'GND')
    else: nc(p)
pside(b['J5.1'],'+5V')
text('J5 and J6 are on the other side than on the 9K.\nHDMI, audio amplifier and SD slot (SPI mode) are on the board.\nLeave both 3V3 pins open. Leave the LCD connector empty.\nThe LEDs of the 20K flicker with the bus. That is normal.',15.24,185.42)
for ref,xx,base,oe in(('U8',101.6,8,'~{MUX_HI_OE}'),('U9',144.78,0,'~{MUX_LO_OE}')):
    yy=yb+2*P; w=place(LVC,ref,'SN74LVC245AN',xx,yy,fp=DIP%'20_W7.62mm',refat=(xx+4.45,yy-6.35,'left'),valat=(xx+4.45,yy-3.81,'left'))
    for i in range(8): net(w[str(18-i)],f'VMUX_A{i}',10.16); net(w[str(2+i)],f'A{base+i}',7.62)
    net(w['19'],oe,12.7); pside(w['1'],'+3V3'); power('+3V3',*w['20'][:2]); power('GND',*w['10'][:2])
text('U8 and U9 are wired like U2 and U3, but run on 3.3 V.\n\nPHI2 low:  U8 on. The 20K stores A8-A15, and the bank from D0-D7,\n           in every cycle.\nPHI2 high: U9 on. If AV_CS goes low, the cycle is for the 20K:\n           it adds A0-A7 and has the full 24-bit address.',88.9,176.53)

# --- USB keyboard
frame('USB KEYBOARD',274.32,198.12,342.9,250.19)
xj=287.02; yj=218.44
j=place(USB,'J2','USB-A socket',xj,yj,fp='Connector_USB:USB_A_Molex_67643_Horizontal',refat=(xj-5.08,yj-11.43,'left'),valat=(xj-5.08,yj-8.89,'left'))
# VBUS
vb=j['1']; wire(vb[:2],(299.72,vb[1])); power('+5V',299.72,vb[1])
wire(j['SH'][:2],(j['SH'][0],j['SH'][1]+P),(j['4'][0],j['4'][1]+P)); wire(j['4'][:2],(j['4'][0],j['4'][1]+P)); junc(j['4'][0],j['4'][1]+P); wire((j['4'][0],j['4'][1]+P),(j['4'][0],j['4'][1]+2*P)); power('GND',j['4'][0],j['4'][1]+2*P)
RF='Resistor_THT:R_Axial_DIN0207_L6.3mm_D2.5mm_P10.16mm_Horizontal'; CF='Capacitor_THT:C_Disc_D5.0mm_W2.5mm_P5.00mm'; EF='Capacitor_THT:CP_Radial_D5.0mm_P2.00mm'; DF='Diode_THT:D_DO-35_SOD27_P7.62mm_Horizontal'
def rh(ref,val,x,y): return place(R_,ref,val,x,y,90,fp=RF,refat=(x,y-2.54,None),valat=(x,y+2.54,None))   # horizontal: pin 1 left
def fixtxt(): pass
# horizontal resistor, with pin 1 on the left (rot 90)
yp=j['3'][1]; ym=j['2'][1]     # D+ above D-
r11=place(R_,'R11','27',317.5,yp-1.27,90,fp=RF,refat=(317.5,yp-3.81,None),valat=(317.5,yp+0.9,None))
r12=place(R_,'R12','27',317.5,ym+5.08,90,fp=RF,refat=(317.5,ym+2.54,None),valat=(317.5,ym+7.25,None))
def lr(p): 
    k=sorted(p.values()); return k[0],k[-1]
l,r=lr(r11); wire(j['3'][:2],(297.18,yp),(297.18,yp-1.27),l[:2]); net((r[0],r[1],0),'USB_D+',12.7)
l2,r2=lr(r12); wire(j['2'][:2],(297.18,ym),(297.18,ym+5.08),l2[:2]); net((r2[0],r2[1],0),'USB_D-',12.7)
def rv(ref,val,x,y): return place(R_,ref,val,x,y,0,fp=RF,refat=(x+2.54,y-1.27,'left'),valat=(x+2.54,y+1.27,'left'))
yr2=234.95
for ref,x,yy in(('R13',302.26,yp-1.27),('R14',308.61,ym+5.08)):
    p=rv(ref,'15K',x,yr2) if ref=='R14' else place(R_,ref,'15K',x,yr2,0,fp=RF,refat=(x-2.54,yr2-1.27,'right'),valat=(x-2.54,yr2+1.27,'right')); t,bm=sorted(p.values(),key=lambda k:k[1])
    if ref=='R13': wire((x,yy),(x,t[1])) ; junc(x,yy)
    else: wire((x,yy),(x,t[1])); junc(x,yy)
    power('GND',bm[0],bm[1])
text('5 V comes from the 20K (J5.1).\nLow or full speed keyboard, no hub.',297.18,244.48)

# --- pull-ups
frame('PULL-UPS',172.72,111.76,231.14,195.58)
xl=187.96; ys=125.73; st=6.35
ups=[('R1','10K','~{MUX_HI_OE}'),('R2','10K','~{MUX_LO_OE}'),('R3','10K','~{AV_CS}'),('R4','10K','~{VIA_CS}'),('R7','3.3K','~{NMI}'),('R8','3.3K','~{ABORT}'),('R9','3.3K','RDY'),('R10','3.3K','BE')]
xr_=xl+6.35
power('+3V3',xl,ys-P)
for i,(ref,val,t) in enumerate(ups):
    y=ys+i*st; p=place(R_,ref,val,xr_+2.54,y,90,fp=RF,refat=(xr_-.6,y-2.2,None),valat=(xr_+5.8,y-2.2,None)); l,r=lr(p)
    wire((xl,y),l[:2]); net((r[0],r[1],0),t,15.24)
    wire((xl,y-(P if i==0 else st)),(xl,y))
    if i<len(ups)-1: junc(xl,y)
y=ys+len(ups)*st+2.54
p=place(R_,'R5','10K',xr_+2.54,y,90,fp=RF,refat=(xr_-.6,y-2.2,None),valat=(xr_+5.8,y-2.2,None)); l,r=lr(p); wire((xl,y),l[:2]); power('GND',xl,y); net((r[0],r[1],0),RES,15.24)
text('R5 keeps the CPU in reset until the 9K is ready.\nThe SRAM selects have pull-ups on the 9K board.',175.26,188.6)

# --- IRQ
frame('INTERRUPT LINE',233.68,111.76,299.72,157.48)
xi=248.92; yi=135.89
p=rv('R6','4.7K',xi,yi-6.35); t,bm=sorted(p.values(),key=lambda k:k[1]); power('+3V3',t[0],t[1]); wire(bm[:2],(xi,yi))
wire((xi-7.62,yi),(xi,yi)); wire((xi,yi),(xi+10.16,yi)); junc(xi,yi); label(IRQ,xi-7.62,yi)
def dio(ref,x,y): return place(BAT,ref,'BAT85',x,y,180,fp=DF,refat=(x-2.54,y-2.54,None),valat=(x+4.2,y-2.54,None))
xd=xi+13.97; d1=dio('D1',xd,yi)
assert d1['2'][0]<d1['1'][0]
net((d1['1'][0],d1['1'][1],0),'~{VIA_IRQ}',15.24)
text('The VIA also drives its IRQ pin high. The diode\nonly lets it pull the line low. The 9K and the 20K\nonly ever pull it low.',236.22,146.05)

# --- power
frame('POWER',302.26,111.76,407.67,157.48)
xg=325.12; yg=128.27
u7=place(REG,'U7','MCP1700-1802E/TO',xg,yg,fp='Package_TO_SOT_THT:TO-92_Inline',refat=(xg-7.62,yg-6.35,'left'),valat=(xg-7.62,yg-3.81,'left'))
def cv(ref,val,x,y,sym=C_,fp=CF): return place(sym,ref,val,x,y,0,fp=fp,refat=(x+2.54,y-1.9,'left'),valat=(x+2.54,y+2.2,'left'))
pi=u7['2']; po=u7['3']; xa=pi[0]-2.54; xb=po[0]+8.89
c1=cv('C9','1µF',xa,yg+7.62); c2=cv('C10','1µF',xb,yg+7.62)
wire(pi[:2],(xa,yg)); wire((xa,yg),c1['1'][:2]); power('+3V3',xa,yg); wire(po[:2],(xb,yg)); wire((xb,yg),c2['1'][:2]); power('+1V8',xb,yg)
power('GND',*c1['2'][:2]); power('GND',*c2['2'][:2]); power('GND',*u7['1'][:2])
xq=368.3; yq=128.27
jp=place(JP,'JP1','5 V link',xq,yq,fp='Connector_PinHeader_2.54mm:PinHeader_1x02_P2.54mm_Vertical',refat=(xq,yq-6.35,None),valat=(xq,yq-3.81,None))
net(jp['1'],'+5V_9K',10.16); wire(jp['2'][:2],(jp['2'][0]+10.16,yq)); power('+5V',jp['2'][0]+10.16,yq)
xf=398.78; power('PWR_FLAG',xf,yq); power('GND',xf,yq)
text('JP1 closed: one USB-C cable powers both Nanos.\nOPEN JP1 before you plug in both USB-C cables.\nNever power only one of the two Nanos.',350.52,139.7)
text('All chips run on the 3.3 V of the 9K (J6.24). Do not connect it to the 3.3 V of the 20K.',304.8,153.0)

# --- decoupling
frame('DECOUPLING: one 100 nF right at each chip',233.68,160.02,407.67,195.58)
ycap=176.53
caps=[('C1','100nF','U1','+3V3'),('C4','100nF','U4','+3V3'),('C5','100nF','U5','+3V3'),('C6','100nF','U6','+3V3'),('C7','47µF','9K J6.24','+3V3'),('C2','100nF','U2','+1V8'),('C3','100nF','U3','+1V8'),('C11','100nF','U8','+3V3'),('C12','100nF','U9','+3V3'),('C8','47µF','J2','+5V')]
for i,(ref,val,at,pn) in enumerate(caps):
    x=241.3+i*16.51; x=round(x/1.27)*1.27; e=val=='47µF'
    k=cv(ref,val,x,ycap,CP if e else C_,EF if e else CF); power(pn,*k['1'][:2]); power('GND',*k['2'][:2]); text(at,x,189.23,1.27,just='top')

# --- overview
frame('OVERVIEW',12.7,198.12,271.78,284.48)
def box(t,sub,x1,y1,x2,y2,fill='255 255 194 1'):
    rect(x1,y1,x2,y2,.35,f'(type color) (color {fill})','132 0 0 1'); text(t,(x1+x2)/2,y1+1.6,1.9,True,'top',color='132 0 0 1')
    if sub: text(sub,(x1+x2)/2,y1+5.6,1.35,False,'top',color='0 0 0 1')
def arrow(*pts,both=False,w=.35,col='0 120 0 1'):
    line(*pts,w=w,col=col)
    def tip(p,q_):
        dx,dy=q_[0]-p[0],q_[1]-p[1]; L=math.hypot(dx,dy); dx/=L; dy/=L; s=1.8
        for k in(1,-1): line(q_,(q_[0]-s*dx+k*s*.5*dy,q_[1]-s*dy-k*s*.5*dx),w=w,col=col)
    tip(pts[-2],pts[-1]); 
    if both: tip(pts[1],pts[0])
G='0 120 0 1'
box('Tang Nano 9K','clocks, reset, MMU\n40 KB block RAM (with ROM)\nROM loader, 4 MB flash\nDMA to 8 MB PSRAM\ntext display, 80 x 30',60.96,207.01,107.95,234.95)
box('U2, U3','A8-A15 or A0-A7,\n3.3 V to 1.8 V',132.08,207.01,160.02,220.98)
box('CPU','W65C816S',185.42,207.01,210.82,234.95)
box('SRAM','1 or 2 x\n512 KB',240.03,207.01,265.43,234.95)
arrow((185.42,213.36),(160.02,213.36)); text('A0-A15',172.72,212.6,1.35,just='bottom')
arrow((132.08,213.36),(107.95,213.36)); text('8 lines',120.02,212.6,1.35,just='bottom')
arrow((210.82,213.36),(240.03,213.36)); text('A0-A12, R/W',225.43,212.6,1.35,just='bottom')
arrow((107.95,226.06),(185.42,226.06)); text('PHI2 1-16 MHz, reset',146.69,225.3,1.35,just='bottom')
arrow((84.46,207.01),(84.46,204.0),(252.73,204.0),(252.73,207.01)); text('A13-A18 from the MMU, select, read',172.72,203.3,1.35,just='bottom')
box('HDMI 1','text, 640 x 480',22.86,212.09,46.99,224.79,'224 236 255 1'); arrow((60.96,218.44),(46.99,218.44))
yb_=243.84; line((60.96,yb_),(265.43,yb_),w=1.1,col='0 0 132 1'); text('D0-D7, data bus (carries the bank address while PHI2 is low)',134.6,yb_-.9,1.5,True,'bottom',color='0 0 132 1')
for x in(72.39,198.12,252.73): arrow((x,234.95),(x,yb_),both=True,w=.6,col='0 0 132 1')
box('Tang Nano 20K','video, audio, keyboard\nown SDRAM',60.96,254.0,107.95,274.32); arrow((72.39,yb_),(72.39,254.0),both=True,w=.6,col='0 0 132 1')
box('VIA','W65C22S\nown 1 MHz clock',185.42,254.0,210.82,274.32); arrow((198.12,yb_),(198.12,254.0),both=True,w=.6,col='0 0 132 1')
box('HDMI 2','video and sound',22.86,251.46,46.99,261.62,'224 236 255 1'); arrow((60.96,256.54),(46.99,256.54))
box('Speaker','',22.86,264.16,46.99,269.24,'224 236 255 1'); arrow((60.96,266.7),(46.99,266.7))
box('SD card','',22.86,271.78,46.99,276.86,'224 236 255 1'); arrow((60.96,273.05),(46.99,273.05),both=True)
box('USB keyboard','',119.38,266.7,149.86,273.05,'224 236 255 1'); arrow((119.38,269.88),(107.95,269.88),both=True)
box('U8, U9','A8-A15 or A0-A7, 3.3 V',129.54,250.19,162.56,260.35); arrow((185.42,231.14),(175.26,231.14),(175.26,255.27),(162.56,255.27)); arrow((129.54,255.27),(107.95,255.27)); text('8 lines',118.75,254.5,1.35,just='bottom')
text('A0-A15',176.5,239.4,1.35)
box('J1','20 I/O lines',240.03,257.81,265.43,270.51,'224 236 255 1'); arrow((210.82,264.16),(240.03,264.16),both=True)
text('IRQ: VIA and 20K to the CPU, the 9K can see and pull it too.  NMI: from the 9K.  VP: tells the 9K that a vector is read',60.96,278.13,1.35)

# --- notes
frame('NOTES',345.44,198.12,407.67,250.19)
text('1. Not built yet: checked by netlist and\n    simulation only.\n2. Nothing here accepts 5 V, except J2 and\n    the 5V pins.\n3. Pin names on the Nanos are the FPGA pin\n    numbers in the .cst files. Pin numbers are\n    header and position.\n4. Pin 1 of each Nano header is next to USB-C.\n    Go by the numbers here, not by the text\n    on the boards.\n5. Buy the LVC version for U2, U3, U8 and U9\n    (not HC or HCT).\n6. Put all chips and both Nanos in sockets.\n7. First power-up: 9K alone, then CPU, U2-U4\n    and U7, then the rest.\n    See nano9k/README.md.',347.35,205.1,1.3)

# ---------- write ----------
os.makedirs(OUT,exist_ok=True)
ls=' '.join(v[0] for v in lib.values())
sch=f'''(kicad_sch (version 20260306) (generator "eeschema") (generator_version "10.0") (uuid "{ROOT}") (paper "A3")
(title_block (title "C816 DIP-CR") (date "2026-12-24") (rev "0.3") (comment 1 "65C816 computer with two Tang Nano FPGA boards, DIP parts only") (comment 2 "MIT license"))
(lib_symbols {ls})
{chr(10).join(out)}
(sheet_instances (path "/" (page "1"))) (embedded_fonts no))
'''
open(f'{OUT}/{NAME}.kicad_sch','w').write(sch)
open(f'{OUT}/{NAME}.kicad_sym','w').write('(kicad_symbol_lib (version 20251024) (generator "kicad_symbol_editor") (generator_version "10.0")\n'+'\n'.join(own)+')\n')
open(f'{OUT}/sym-lib-table','w').write('(sym_lib_table\n\t(version 7)\n\t(lib (name "DIP-CR") (type "KiCad") (uri "${KIPRJMOD}/DIP-CR.kicad_sym") (options "") (descr "Symbols for the DIP-CR board"))\n)\n')
open(f'{OUT}/{NAME}.kicad_pro','w').write('{\n  "meta": {\n    "filename": "DIP-CR.kicad_pro",\n    "version": 3\n  }\n}\n')
