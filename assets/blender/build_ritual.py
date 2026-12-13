"""Two independent keyboard packs, calibrated in metres. Never opens a venue."""
from math import sin, cos, pi
from pathlib import Path
import sys
import json

import bpy

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_orchestra import start, place, photograph, g, box, turned, rod, ball, tube, OUT

HEIGHT = .885
SARON = 'gamelan_saron_v1'
JEGOG = 'bamboo_jegog_v1'


def plinth(w, depth, z):
    for side in [-1,1]:
        for end in [-1,1]:
            x = side*(w-.083)
            turned('Walnut',(x,0,z+end*depth),[(0,.059),(.05,.061),(.079,.04),
                   (.13,.047),(.18,.033),(.51,.058),(.596,.062)],12)
            for y in [.04,.135,.483]:
                turned('Gilt',(x,y,z+end*depth),[(0,.055),(.015,.056)],12)
            box('Walnut',x,.235,z,.06,.079,2*depth,.005)
        box('Walnut',0,.561,z+side*depth,2*w,.126,.081,.007)
        for h in [.516,.598]:
            box('Bronze',0,h,z+side*(depth+.042),2*w,.009,.004)
        for i in range(-6,7):
            x=i*(w-.082)/6
            for j in [-1,1]:
                tube('Gilt',[(x+j*.044*k/10,.555+.024*sin(k*pi/10),z+side*(depth+.044))
                             for k in range(11)],.0038,5)
            ball('Bronze',x,.554,z+side*(depth+.047),.012,7)


def keyboard(bamboo):
    name = JEGOG if bamboo else SARON
    start(HEIGHT)
    width = .846 if bamboo else .648
    plinth(width,.48 if bamboo else .228,-.302 if bamboo else 0)
    strikes = []
    if bamboo:
        # Open lips, dark inner bores, cane collars and saw-cut tongues.
        for i in range(8):
            x=(i-3.5)*.194
            length=1.97-.114*i
            r=.087-.0025*i
            z=.284-length
            for base in [-.782,.178]:
                box('Felt',x,.655,base,.13,.061,.073,.009)
            y=.674+r
            turned('Spruce',(x,y,z),[(0,r-.012),(length-.01,r-.012),(length,r-.006),
                   (length,r),(.003,r),(0,r-.004),(0,r-.012)],24,(0,0,1))
            for band in [.02,length*.25,length*.54,length-.049]:
                turned('Walnut',(x,y,z+band),[(0,r),(.006,r+.004),(.019,r+.004),(.022,r)],20,(0,0,1))
                turned('Bronze',(x,y,z+band+.009),[(0,r+.004),(.004,r+.005)],20,(0,0,1))
            rod('Ebony',(x,y,z+.032),(x,y,z+.041),r-.012,n=20)
            # Separate resonating blade above the air cavity.
            box('Walnut',x,.857,.008,r*1.56,.036,.478,.008)
            box('Spruce',x,.877,.008,r*1.50,.016,.459,.005)
            for dx in [-.04,.04]:
                ball('Bronze',x+dx,.883,.192,.006)
            strikes.append([x,0,.09])
    else:
        box('Walnut',0,.705,0,1.242,.185,.505,.013)
        box('Ebony',0,.801,0,1.194,.017,.466,.005)
        for z in [-.14,.14]:
            rod('Felt',(-.60,.833,z),(.60,.833,z),.022)
            box('Spruce',0,.818,z,1.18,.032,.042,.006)
        for side in [-1,1]:
            x=side*.61
            box('Walnut',x,.795,0,.094,.286,.599,.018)
            for z in [-.24,.24]:
                for k in range(3):
                    ball('Gilt',x,.857+.061*k,z+side*.018*k,.047-.008*k,12)
            for i in range(7):
                px=.159*(i-3)
                for j in range(8):
                    a=j*pi/4
                    rod('Bronze',(px,.705,.254*side),
                        (px+.057*cos(a),.705+.057*sin(a),.264*side),.012,.003,7)
                ball('Gilt',px,.705,.264*side,.016,9)
        for i in range(10):
            x=(i-4.5)*.112
            length=.484-.018*i
            box('Bronze',x,.867,0,.101,.036,length,.008)
            for z in [-.115,.115]:
                rod('Ebony',(x,.822,z),(x,.896,z),.005)
                ball('Gilt',x,.897,z,.0075)
            for sign in [-1,1]:
                box('Gilt',x,.884,sign*(length*.5-.021),.084,.002,.005)
            strikes.append([x,0,.028])
    # Museum configuration; these are hidden when a player brings live mallets.
    g.section='Parked'
    for side in [-1,1]:
        z=.28 if bamboo else .32
        rod('Walnut',(side*.036,.641,z),(side*.414,.646,z),.012)
        rod('Ebony' if bamboo else 'Spruce',(side*.407,.612,z),(side*.407,.681,z),.042,n=14)
        box('Gilt',side*.211,.634,z,.015,.025,.061,.004)
    g.finish(name,38000)
    (OUT/(name+'.json')).write_text(json.dumps(dict(strikes=strikes)),encoding='utf8')
    g.begin()
    place(name,HEIGHT)
    photograph(name,(1.85,-3.9,2.62) if bamboo else (1.5,-3,2.2),(0,.11,.56))


if __name__=='__main__':
    if not bpy.app.background:
        raise RuntimeError("Background mode required")
    for bamboo in [False,True]:
        keyboard(bamboo)
