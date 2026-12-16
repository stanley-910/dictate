# The Hum app icon: halftone over the black hummingbird (art.bmp), with coral dots over the heart.
# python3 appicon.py icon.json  writes the dots for render.swift; build-appicon.sh does the rest.
import math, random, re, sys, json
import art
FLOOR=0.14
PX,_,_=art.load(); CROP=(5,5,560)
# Small sizes frame the bird a little wider and shifted, so the wing tip gets the same air as the beak side.
CROP_SMALL=(-30,-30,620)
HX,HY=0.55,0.52   # heart, in icon units (0..1 across the tile)
SPREAD=[((HX,HY),(0.42,0.40),(0.28,0.30)),((HX,HY),(0.66,0.42)),((HX,HY),(0.53,0.68))]  # into the wing, up toward the throat, down the belly
def segd(x,y,a,b):
    vx,vy=b[0]-a[0],b[1]-a[1]; t=max(0,min(1,((x-a[0])*vx+(y-a[1])*vy)/(vx*vx+vy*vy)))
    return math.hypot(x-a[0]-vx*t,y-a[1]-vy*t),t
def coral_p(x,y):
    d=math.hypot(x-HX,y-HY)
    if d<0.022: return 1
    p=0.7*math.exp(-((d-0.022)/0.035)**2)
    for path in SPREAD:
        for i in range(len(path)-1):
            dd,t=segd(x,y,path[i],path[i+1]); along=(i+t)/(len(path)-1)
            p=max(p,0.38*math.exp(-(dd/0.05)**2)*(1-along)**0.8)
    return p
# The beak, measured from the picture (icon units): straight from the face to the tip.
BEAK0,BEAK1=(0.765,0.357),(0.957,0.398)
def beak_y(x): return BEAK0[1]+(x-BEAK0[0])*(BEAK1[1]-BEAK0[1])/(BEAK1[0]-BEAK0[0])
def in_beak(x,y): return x>BEAK0[0] and abs(y-beak_y(x))<0.035
def beak_dots(pitch,S=824,crop=None):
    cx0,cy0,cs=crop or CROP
    to=lambda x,y:(((x*CROP[2]+CROP[0])-cx0)/cs,((y*CROP[2]+CROP[1])-cy0)/cs)
    # At small sizes the grid steps the thin beak down a row partway along, which reads as a kink.
    # Lay its dots along the beak's own line instead, evenly spaced and tapering to the tip.
    L=((BEAK1[0]-BEAK0[0])**2+(BEAK1[1]-BEAK0[1])**2)**.5*S; n=max(2,round(L/(pitch*0.9)))
    out=[]
    for k in range(n+1):
        t=0.06+0.94*k/n; x,y=to(BEAK0[0]+(BEAK1[0]-BEAK0[0])*t,BEAK0[1]+(BEAK1[1]-BEAK0[1])*t)
        r=pitch*(0.28-0.17*t)   # starts no bigger than the face dots around it, thins clearly toward the tip
        out.append(f'<circle cx="{100+x*S:.1f}" cy="{100+y*S:.1f}" r="{r:.1f}"/>')
    return out
# The beak drawn as a shape, as in the menu bar bird (icon units): from inside the face to a needle
# tip, a hair of droop, thick at the face; screened at a third of the pitch so it reads as one stroke.
FB0,FB1,FDROOP=(0.734,0.352),(0.962,0.400),0.0
def fb_centre(t): return FB0[0]+(FB1[0]-FB0[0])*t, FB0[1]+(FB1[1]-FB0[1])*t+FDROOP*t*t
def fb_half(t): return 0.01378*(1-t)**1.15+0.00124
FB_PTS=[fb_centre(i/400) for i in range(401)]
def fb_near(x,y):
    best=(9,0)
    for i,(cx,cy) in enumerate(FB_PTS):
        d=(x-cx)**2+(y-cy)**2
        if d<best[0]: best=(d,i/400)
    return best[0]**.5,best[1]
def beak_band(x,y,pu):
    if x<FB0[0]+0.2*pu or x>FB1[0]+pu: return False
    d,t=fb_near(x,y)
    return t<0.08 and d<0.75*pu or t>=0.08 and d<fb_half(t)+0.6*pu
def fine_beak(pitch,x0c,y0c,side,S=824,face=()):
    p=pitch/3; pu=p/S*side/CROP[2]; out=[]
    tx=lambda x:100+((x*CROP[2]+CROP[0])-x0c)/side*S; ty=lambda y:100+((y*CROP[2]+CROP[1])-y0c)/side*S
    ix0=int((tx(FB0[0]-0.01)-100)/p); ix1=int((tx(FB1[0]+0.01)-100)/p)+1
    iy0=int((ty(FB0[1]-0.03)-100)/p); iy1=int((ty(FB1[1]+0.03)-100)/p)+1
    for j in range(iy0,iy1):
        for i in range(ix0,ix1):
            X=100+(i+.5)*p; Y=100+(j+.5)*p
            x=((X-100)/S*side+x0c-CROP[0])/CROP[2]; y=((Y-100)/S*side+y0c-CROP[1])/CROP[2]
            if x<FB0[0]: continue
            d,t=fb_near(x,y); c=max(0,min(1,(fb_half(t)-d)/pu+0.5))
            if c<0.08: continue
            if any((X-a)**2+(Y-b)**2<(r+0.25*p)**2 for a,b,r in face if abs(X-a)<pitch and abs(Y-b)<pitch): continue
            out.append(f'<circle cx="{X:.1f}" cy="{Y:.1f}" r="{0.6*p*c**.5:.2f}"/>')
    return out
# The pale stripe through the eye: from the cheek, through the eye, forward to the gape.
EYE=(0.6655,0.3475); STRIPE=[(0.588,0.376),EYE,(0.737,0.349)]
def on_stripe(x,y,pu):
    if math.hypot(x-EYE[0],y-EYE[1])<0.3*pu: return False
    return min(segd(x,y,STRIPE[0],STRIPE[1])[0],segd(x,y,STRIPE[1],STRIPE[2])[0])<0.5*pu
def graded(L,s0,s1,k=0.47):
    # Dots along a line of length L, from the face to the tip: the first the size and spacing of the
    # face's dots, each next one a little smaller and closer, so the beak runs coarse to fine.
    out=[]; d=0.0
    while d<=L:
        u=d/L; sp=s0*(s1/s0)**u; out.append((d/L,k*sp)); d+=sp
    return out
def graded_beak(pitch,S=824,crop=None):
    cx0,cy0,cs=crop or CROP
    to=lambda x,y:(((x*CROP[2]+CROP[0])-cx0)/cs,((y*CROP[2]+CROP[1])-cy0)/cs)
    a=(BEAK0[0]+(BEAK1[0]-BEAK0[0])*0.06,BEAK0[1]+(BEAK1[1]-BEAK0[1])*0.06)
    L=((BEAK1[0]-a[0])**2+(BEAK1[1]-a[1])**2)**.5*S*CROP[2]/cs
    out=[]
    for t,r in graded(L,pitch*0.8,pitch*0.28):
        x,y=to(a[0]+(BEAK1[0]-a[0])*t,a[1]+(BEAK1[1]-a[1])*t)
        out.append(f'<circle cx="{100+x*S:.1f}" cy="{100+y*S:.1f}" r="{r:.2f}"/>')
    return out
def icon(kind,pitch,uid,bare=False,gain=1.2):
    x0c,y0c,side=CROP if pitch<20 else CROP_SMALL; S=824; cells=int(S/pitch); r=random.Random(7)
    bg,ink={'paper':('#EEEAE1','#141416'),'night':('#0E0E10','#F2F0EA'),'bare':('none','currentColor')}[kind]
    coarse=pitch>=20; dots=[]; fix_beak=True
    pu=pitch/S*side/CROP[2]   # one cell, in icon units
    hi=round(HX*cells-0.5); hj=round(HY*cells-0.5)
    for j in range(cells):
        for i in range(cells):
            tot=n=0
            ax,ay,bx,by=x0c+side*i/cells,y0c+side*j/cells,x0c+side*(i+1)/cells,y0c+side*(j+1)/cells
            for yy in range(max(0,int(ay)),min(len(PX),int(math.ceil(by)))):
                row=PX[yy]
                for xx in range(max(0,int(ax)),min(len(row),int(math.ceil(bx)))): tot+=1-row[xx]; n+=1
            v=min(1,max(0,(tot/n if n else 0)-FLOOR)/(1-FLOOR)*gain)
            x,y=((i+.5)/cells*side+x0c-CROP[0])/CROP[2],((j+.5)/cells*side+y0c-CROP[1])/CROP[2]
            if pitch>=20 and in_beak(x,y): continue   # as before, so the coral's random draw stays the same
            if bare: hot=False
            elif coarse: hot=i in (hi,hi+1) and j in (hj,hj+1)
            else: hot=v>0.3 and r.random()<coral_p(x,y)
            if in_beak(x,y): continue
            rr=pitch*0.56*math.sqrt(v)

            if hot: rr=max(rr,pitch*0.46)
            if rr<pitch*0.09: continue
            dots.append(f'<circle cx="{100+(i+.5)*S/cells:.1f}" cy="{100+(j+.5)*S/cells:.1f}" r="{rr:.1f}"'+(' fill="#FF5A4E"' if hot else '')+'/>')
    if fix_beak: dots+=graded_beak(pitch,crop=(x0c,y0c,side))
    if bare:
        return f'<svg viewBox="100 100 824 824" width="SIZE" height="SIZE" aria-hidden="true" style="display:block; flex-shrink: 0" fill="currentColor">{"".join(dots)}</svg>'
    return (f'<svg viewBox="80 80 864 864" width="SIZE" height="SIZE" aria-hidden="true" style="display:block; filter: drop-shadow(0 SHpx SBpx rgba(0,0,0,0.28))">'
            f'<defs><clipPath id="{uid}"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath></defs><rect x="100" y="100" width="824" height="824" rx="185" fill="{bg}"/>'
            f'<g clip-path="url(#{uid})" fill="{ink}">{"".join(dots)}</g>'
            f'<rect x="101" y="101" width="822" height="822" rx="184" fill="none" stroke="{"rgba(255,255,255,0.10)" if kind=="night" else "rgba(0,0,0,0.08)"}" stroke-width="2"/></svg>')
def dots_json(pitches=(19,22)):
    """The dots of each kind and pitch, as render.swift reads them: paper19, night19, paper22, night22."""
    out={}
    for p in pitches:
        for kind in ('paper','night'):
            svg=icon(kind,p,'x'); ink='#141416' if kind=='paper' else '#F2F0EA'
            c=[[float(a),float(b),float(r),f or ink] for a,b,r,f in re.findall(r'<circle cx="([\d.]+)" cy="([\d.]+)" r="([\d.]+)"(?: fill="(#[0-9A-F]+)")?',svg)]
            out[f'{kind}{p}']={'bg':'#EEEAE1' if kind=='paper' else '#0E0E10','rim':'rgba(0,0,0,0.08)' if kind=='paper' else 'rgba(255,255,255,0.10)','circles':c}
    return out
if __name__=='__main__':
    json.dump(dots_json(),open(sys.argv[1],'w'))
