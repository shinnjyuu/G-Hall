"""Shared skin, stage rigs and isolated catalogue images. No venue or lightmap baking.
Run with Blender --background --factory-startup --python-exit-code 1 --python assets/blender/build_performer.py
Append -- followed by one or more keys from ROLES for incremental exports.
"""
from math import cos, sin, pi, sqrt, tau, exp
from pathlib import Path
import json
import sys

import bpy

from mathutils import Vector as V, Matrix

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from harp_geometry import harp_strings
import performer_tailoring as cut

ROOT = Path(__file__).resolve().parents[2]
OUT = Path("D:/dev/ghall-desktop/performers")
OUT.mkdir(exist_ok=True, parents=True)
ROLES = {
    "harpist": ("concert_harp_v1",1.2),
    "stringist": ("concert_cello_v1",.80),
    "flutist": ("concert_flute_v1",1.29),
    "percussionist": ("tubular_bells_v1",1.45),
    "conductor": (None,0.),
    "malletist": ("gamelan_saron_v1",.885),
}


def local(p):
    x, y, z = V(p) - origin
    return (x, -z, y)


def stage(p):
    x,y,z = p
    if role == "conductor":
        return V((x,y+.165,z))
    if role == "malletist":
        return V((-x,y,.725-z))
    return V((-x,y,.83-z)) if role == "percussionist" else V(p)


def string_anchor(i):
    strand = list(harp_strings())[i]
    x,lo,hi = strand["x"],strand["bottom"],strand["top"]
    w = min(.80,max(.23,(1.083+.014*(i-14)-lo)/(hi-lo)))
    return V((x,lo+(hi-lo)*w,strand["z0"]+(strand["z1"]-strand["z0"])*w))


def mat(name, rgb, rough, metal=0., spec=.2):
    m = bpy.data.materials.new(name)
    node = m.node_tree.nodes.get("Principled BSDF")
    m.diffuse_color = (*rgb, 1)
    node.inputs["Base Color"].default_value = m.diffuse_color
    node.inputs["Roughness"].default_value = rough
    node.inputs["Specular IOR Level"].default_value = spec
    node.inputs["Metallic"].default_value = metal
    mats.append(m)
    return len(mats)-1


def palette():
    global velvet, satin, skin, lip, hair, lock, ink, pearl, gold, wood, hide, shirt, lid_tone, iris_tone, sclera
    colour = (.012,.012,.021) if not gown else (
        (.046,.009,.021) if variant else (.012,.023,.03) if role=="flutist" else (.022,.012,.032))
    velvet = mat("Midnight crepe",colour,.89,spec=.22)
    satin = mat("Silk selvedge",tuple(v*1.83 for v in colour),.813,spec=.32)
    shirt = mat("Pique",(.72,.70,.64),.89)
    skin = mat("Porcelain", (.51,.252,.167) if gown else (.435,.218,.142), .815,spec=.15)
    lid_tone = mat("Contour",(.385,.159,.106),.85)
    lip = mat("Rose", (.343,.11,.085) if gown else (.31,.121,.079),.81)
    hair = mat("Chestnut",(.032,.014,.01) if not variant else (.016,.009,.007),.625)
    lock = mat("Auburn",(.06,.024,.015) if not variant else (.035,.019,.014),.61)
    if role=="conductor":
        # Silver at the temples, with the same dry combed strand relief.
        for m,colour in [(hair,(.049,.039,.035)),(lock,(.176,.152,.134))]:
            mats[m].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value=(*colour,1)
    ink = mat("Lash",(.004,.002,.003),.78)
    iris_tone = mat("Iris",(.071,.031,.014),.6)
    sclera = mat("Sclera",(.251,.199,.16),.66)
    pearl = mat("Pearl",(.73,.699,.62),.41)
    cut.texture([mats[velvet],mats[satin],mats[shirt]])
    cut.texture([mats[hair],mats[lock]],True)
    gold = mat("Brushed brass", (.56, .319, .117), .42, .82)
    wood = mat("Walnut", (.11, .04, .021), .57)
    hide = mat("Leather", (.027, .018, .018), .74)


def bone(name, a, b, parent=None):
    bones[name] = (local(stage(a)), local(stage(b)), parent)
    return name


def surface(rows, material, group, caps=True):
    """Periodic loft. A row may carry its own joint weights."""
    n, off = len(rows[0]), len(verts)
    for j, row in enumerate(rows):
        assert len(row) == n
        w = group[j] if isinstance(group, list) else group
        for i, point in enumerate(row):
            verts.append(local(stage(point)))
            weights.append({w: 1} if isinstance(w, str) else w)
            if j:
                a, b = off+j*n+i, off+j*n+(i+1)%n
                faces.append((a-n, b-n, b, a))
                ids.append(material)
                u,v = i/n,j/(len(rows)-1)
                p,q = (i+1)/n,(j-1)/(len(rows)-1)
                uv.extend([(u,q),(p,q),(p,v),(u,v)])
    if caps:
        faces.extend([tuple(range(off, off+n)), tuple(range(len(verts)-n, len(verts)))])
        ids.extend([material, material])
        uv.extend([(0.,0.)]*(2*n))


def loft(m, g, rings, n=32, folds=0, depth=.035, power=1.):
    def signed(a):
        return (1 if a > 0 else -1)*abs(a)**power
    rows = []
    for j, (x, y, z, rx, rz) in enumerate(rings):
        row = []
        for i in range(n):
            a = tau*i/n
            d = 1+depth*sin(a*folds+.24*j) if folds else 1
            row.append((x+rx*signed(cos(a))*d, y, z+rz*signed(sin(a))*d))
        rows.append(row)
    surface(rows, m, g)


def oval(m, g, pos, r, n=16):
    x, y, z = pos
    rx, ry, rz = r
    v = [-1.56 + 3.12*j/(n//2) for j in range(n//2+1)]
    loft(m, g, [(x, y+ry*sin(t), z, rx*cos(t), rz*cos(t)) for t in v], n)


def tube(m, g, points, radii, n=12, flat=1.):
    pts = [V(p) for p in points]
    rows = []
    for j, p in enumerate(pts):
        t = (pts[min(j+1, len(pts)-1)]-pts[max(0, j-1)]).normalized()
        if j == 0:
            u = V((0, 0, 1)) if abs(t.z) < .95 else V((1, 0, 0))
        v = t.cross(u).normalized()
        u = v.cross(t)
        r = radii[j] if isinstance(radii, list) else radii
        rows.append([p+r*(u*cos(tau*k/n)+flat*v*sin(tau*k/n)) for k in range(n)])
    surface(rows, m, g)


def portrait(head, center, yaw, tilt):
    """One smooth skin loft for chin, cheeks, nose, brow and upper lip.
    The projected accessories use the same analytic skin surface.
    """
    detailed = role in ("harpist","conductor")
    rotation = Matrix.Rotation(yaw,3,"Y") @ Matrix.Rotation(tilt,3,"X")

    def face(d, h, u=0.):
        return V(center) + rotation @ V((u*(.942 if gown else .994),h,d))

    # Vertical cubic Hermite profile: chin, jaw, cheek, eye socket, temples.
    profile = [(-.111,.045,.011,.013),(-.107,.041,.026,.027),(-.095,.029,.054,.040 if gown else .048),
               (-.078,.014,.074,.056 if gown else .064),(-.052,.001,.084,.071),(-.027,-.001,.09,.081),
               (.006,-.004,.091,.083),(.030,-.006,.096,.084),(.062,-.009,.092,.081),
               (.091,-.012,.069,.065),(.103,-.015,.046,.044),(.108,-.016,.016,.014)]

    def section(h):
        i = next((j for j in range(len(profile)-1) if h<=profile[j+1][0]),len(profile)-2)
        a,b,c,d = (profile[min(max(k,0),len(profile)-1)] for k in range(i-1,i+3))
        span = c[0]-b[0]
        t = (h-b[0])/span
        return tuple(b[k] + (c[k]-b[k])*t*t*(3-2*t) + span*t*(1-t)*(
            (1-t)*(c[k]-a[k])/(c[0]-a[0])-t*(d[k]-b[k])/(d[0]-b[0])) for k in (1,2,3))

    def shape(h,u):
        def bell(x,y,w,r):
            return exp(-((abs(u)-x)/w)**2-((h-y)/r)**2)
        # Broad alae blend continuously into the cheeks. Avoid intermeshing
        # nose primitives and the hard shadow edges they introduce.
        return (.010*bell(0,-.007,.011,.033)+.016*bell(0,-.027,.009,.010)
                +.007*bell(.010,-.032,.0067,.006)+.005*bell(.038,-.026,.027,.024)
                -.005*bell(.032,.004,.02,.014)+.0048*bell(.027,.021,.028,.012)
                +.0045*bell(0,-.056,.027,.017)+.0038*bell(0,-.091,.022,.013)
                -.0019*bell(0,-.07,.016,.006)+.0017*bell(.005,-.046,.003,.008)
                +.0021*bell(.033,-.006,.015,.004)+.001*bell(.033,.008,.018,.003))

    def point(h,u,extra=0.):
        center_z,r,w = section(h)
        return face(center_z+r*sqrt(max(0,1-(u/w)**2))+shape(h,u)+extra,h,u)

    # Spend vertices in the portrait area, not on the back of the head.
    n = 88 if detailed else 64
    angles = [pi*(i/n*2-1)-.73*sin(pi*(i/n*2-1)) for i in range(n)]
    heights = [-.114 + (i+.04)*.222/(n*.65+.08) for i in range(int(n*.65)+1)]
    rows = []
    for h in heights:
        d,r,w = section(h)
        rows.append([face(d+r*cos(t)+(shape(h,w*sin(t)) if cos(t)>0 else 0.),h,w*sin(t))
                     for t in angles])
    # A soft warm wash on the cheek and a cool orbit, baked into the same
    # vertex colour channel as the garment occlusion. No makeup decals.
    global face_wash
    face_wash = {}
    for j,h in enumerate(heights):
        for p in rows[j]:
            q = rotation.transposed() @ (p-V(center))
            if q.z < .029:
                continue
            cheek = exp(-((abs(q.x)-.044)/.022)**2-((h+.024)/.019)**2)
            orbit = exp(-((abs(q.x)-.032)/.023)**2-((h-.005)/.011)**2)
            face_wash[tuple(round(t,5) for t in local(stage(p)))] = (
                1.-.24*orbit,1.-.23*cheek-.32*orbit,1.-.13*cheek-.24*orbit)
    surface(rows,skin,head)
    xs = [j/10 for j in range(-10,11)]
    for s in (-1,1):
        u = .032*s
        eye = point(.002,u)
        bone("eye_"+("L" if s>0 else "R"),eye,point(.002,u,.016),head)
        # Downcast almond lids. All outlines taper into the skin.
        def lid(t,k):
            return point(.002+.00048*t+k*(1-t*t),s*(.032+.015*t),.0004+.0027*(1-t*t))
        surface([[lid(t,.00345*cos(tau*i/8))+rotation@V((0,0,.0012*sin(tau*i/8)))
                  for i in range(8)] for t in xs],sclera,head)
        for m,r,depth in [(iris_tone,.00574,.00457),(ink,.0031,.00482)]:
            iris = []
            for i in range(13):
                x = (i/6-1)*r
                t = (x-.0007)/.015
                hh = .002+.00048*t
                radius = sqrt(max(0.,r*r-x*x))
                lower = max(+.00146-radius,hh-.00325*(1-t*t))
                upper = max(lower+.0001,min(+.00146+radius,hh+.0033*(1-t*t)))
                iris.append([point((upper+lower)/2+(upper-lower)*.5*cos(a),s*(.032+.015*t),
                              depth+.00012*sin(a)) for a in [tau*k/6 for k in range(6)]])
            surface(iris,m,head)
        oval(pearl,head,point(.00245,s*.031+.001,.0052),(.00067,)*3,8)
        for m,h,r in [(skin,-.0041,.00159),(lid_tone,.0056,.0022),(ink,.00389,.00078)]:
            tube(m,head,[lid(t,h) for t in xs],[.00016+r*(1-t*t) for t in xs],7)
        for j in range(3):
            tube(hair if j==0 else lid_tone,head,[point(.020-.0031*t*t-.0012*t+.00083*j,s*(.033+.023*t),.00062)
                 for t in xs],[.00012+((.00114 if gown else .00161) if j==0 else .00036)*(1-t*t)*(1-t*.6) for t in xs],6)
        # Nostrils sit on the underside of the continuous rounded nose.
        tube(lip,head,[point(-.035+.0007*t*t,s*(.008+.0022*t),.00022)
             for t in xs[::2]],.00058,6)
        oval(skin,head,face(-.012,-.017,s*.081),(.011,.022,.012))
        if gown:
            oval(gold,head,face(-.009,-.03,s*.09),(.004,.005,.004),10)
            tube(gold,head,[face(-.009,-.03,s*.09),face(-.009,-.051,s*.09)],.001,6)
            oval(pearl,head,face(-.009,-.052,s*.09),(.005,.007,.005),10)
    # Lips taper into the face at their corners, without a black outline.
    for k in [-1,1]:
        curve=[]
        for t in xs:
            h=.00085*t*t-.058
            b=(.0034+.0027*sin(pi*abs(t)) if k>0 else .0051)*(1-t*t)
            curve.append([point(h+k*b*(.5+.5*cos(u)),t*.0215,.00007+(1-t*t)*(.00122+.00168*sin(u)))
                          for u in (tau*i/10 for i in range(10))])
        surface(curve,lip,head)
    # A side part sweeps back from the brow; each lock follows that flow
    # independently. The cross-strand tangent map carries the fine keratin.
    part = {"conductor":.63,"flutist":.28,"malletist":-.22,"percussionist":.41}.get(role,-.38)
    if variant:
        part = -.95*part
    short = not gown
    def sweep(a,v,lift=0.):
        side = sin(a-part)/sqrt(.002+sin(a-part)**2)
        edge = 1.96-(1.076 if short else 1.008)*cos(a) + .047*sin(3*a) - .058*exp(-((2*sin((a-part)*.5))/.19)**2)
        t = .012 + v*edge
        phi = a + (.74 if short else .58)*(1.-v)*cos(a) + .12*sin(4*v+a)
        phi += .042*sin(v*pi*2+a)*sin(t)+.29*side*max(0.,cos(a))**2*sin(pi*v)
        front = max(0.,cos(a))**3
        wave = (.0012*cos(19*a+.67*sin(5*v)) + .0007*sin(33*a+v*3))*sin(t)
        amp = .008*front*(1.+side*.4)*sin(pi*v) + wave + lift
        x = (.097+amp)*sin(phi)*sin(t)
        y = .021+(.106+amp)*cos(t)
        z = -.012+(.122+amp)*cos(phi)*sin(t)
        return face(z,y,x)
    n=90 if detailed else 62
    cap = [[sweep(tau*i/n,j/18) for i in range(n)] for j in range(19)]
    cap.append([sweep(tau*i/n,1,-.013) for i in range(n)])
    surface(cap,hair,head)
    # Never cross the crown with transverse lines. Locks split at the same
    # side part as the cap, flowing back under the chignon in small bundles.
    nlocks = 56 if detailed else 36
    for i in range(nlocks):
        a = tau*(i+.48+.24*sin(5.3*i))/nlocks+part
        path=[]
        for k in range(16):
            t=k/15
            v=.048+.945*t
            path.append(sweep(a+.021*sin(v*8+a*3),v,.00038-.001*cos(2*pi*t)))
        thick = .00083+.00059*(.5+.5*sin(i*1.7))
        tube(lock if i%5==1 else hair,head,path,[.00013+thick*abs(sin(pi*k/15))**.84 for k in range(16)],5,.64)
    for s in [-1,1]:
        for j in range(3):
            path=[face(.046+.003*j-.031*t-.008*sin(5*t),
                       .070-(.081 if short else .108)*t-.005*j,.059*s+s*.031*sin(t*2.4)+s*.002*j) for t in [k/12 for k in range(13)]]
            tube(hair if j!=1 else lock,head,path,[.00013+.0044*sin(pi*(k+1)/14)**.7*(1-k/12)**.52 for k in range(13)],6)
    if not short:
        height = -.035 if variant or role=="flutist" else .019
        oval(hair,head,face(-.13,height),(.056,.054,.05),18)
        for j in range(13):
            a=tau*j/13
            path=[face(-.128-.057*cos(t),height+.064*sin(t)*cos(a+1.35*t),
                       .062*sin(t)*sin(a+1.35*t)) for t in [.11+k*.148 for k in range(17)]]
            tube(lock if j%4==0 else hair,head,path,[.003+.008*sin(pi*k/16) for k in range(17)],7,.67)
        for j in range(5):
            oval(pearl,head,face(-.130,height+.056*cos(j*.31),.063*sin(j*.31)),(.004,)*3,8)
    return point(-.058,0,.003)


def podium(root):
    # Roundover edges, inlaid rails and two score pages on a telescoping stand.
    steel = mat("Burnished steel", (.089,.101,.115), .48, .76)
    for m,h,w,d,t in [(hide,-.163,.516,.399,.024),(wood,-.14,.505,.39,.113),
                      (gold,-.05,.511,.395,.009),(wood,-.027,.521,.404,.027),
                      (velvet,0,.475,.364,.005)]:
        loft(m,root,[(0,h+t*dy,0,w*k,d*k) for dy,k in [(0,.98),(.12,1),(.88,1),(1,.98)]],
             40,power=.19)
    for s in [-1,1]:
        tube(steel,root,[(s*.36,.015,-.34),(s*.36,.015,.34),
                         (s*.36,.2,.352),(s*.308,.81,.352)], [.018,.018,.014,.012],12)
        tube(gold,root,[(s*.307,.793,.352),(s*.307,.836,.352)],.015,10)
    tube(steel,root,[(-.31,.821,.352),(.31,.821,.352)],.015)
    tube(steel,root,[(0,.014,.322),(0,.09,.322),(0,.76,.322),(0,1.03,.535)],
         [.073,.025,.023,.014],18)
    for h in [.13,.545,.719]:
        tube(gold,root,[(0,h,.322),(0,h+.024,.322)],.027,14)
    def book(x,t,lift=0):
        return V((x,.928+.55*t+lift,.387+.835*t))
    for s in [-1,1]:
        # Chamfered tray and slightly upturned ivory leaves.
        for m,depth,span,dz in [(steel,0,.342,.019),(pearl,.024,.311,.0045)]:
            rows=[]
            for x in [.002,.014,span*.91,span]:
                p = depth+.014*(x/span)**3
                rows.append([book(x*s,t,p+h) for t,h in
                             [(0,0),(.413,0),(.413,dz),(0,dz)]])
            surface(rows,m,root)
        for staff in range(5):
            for line in range(5):
                t=.048+.072*staff+.006*line
                tube(ink,root,[book(s*x,t,.030+.014*(x/.311)**3)
                     for x in (.024,.17,.26,.29)],.00062,4)
            for i in range(9):
                x=.039+.028*i
                oval(ink,root,book(s*x,t-.006*(i*3%5),.031+.014*(x/.311)**3),(.004,.0017,.003),6)
    tube(gold,root,[book(-.344,0,.016),book(.344,0,.016)],.009,12)


def section_player():
    conducting = role == "conductor"
    keyboard = role == "malletist"
    standing = role in ("percussionist","malletist","conductor")
    flute = role == "flutist"
    strings = role == "stringist"
    hip_y = .955 if standing else .56
    seat_z = 0 if standing else (-.23 if flute else -.31)
    lean = .059 if standing else (.063 if flute else .119)
    shoulder_y = hip_y + (.57 if flute else .534)
    shoulder_z = seat_z+lean
    root = bone("base",(0,0,seat_z),(0,.17,seat_z))
    hips = bone("hips",(0,hip_y,seat_z),(0,hip_y+.145,seat_z),root)
    spine = bone("spine",(0,hip_y+.145,seat_z),(0,hip_y+.32,seat_z+.03),hips)
    chest = bone("chest",(0,hip_y+.32,seat_z+.03),(0,shoulder_y+.046,shoulder_z),spine)
    neck = bone("neck",(0,shoulder_y+.046,shoulder_z),(0,shoulder_y+.15,shoulder_z+.035),chest)
    center = V((.01,1.364,-.089) if flute else
               ((.086,1.33,-.102) if strings else (.012,1.705,.116)))
    head = bone("head",center+V((0,-.101,0)),center+V((0,.106,0)),neck)
    mouth = portrait(head,center,-.105 if flute else (-.305 if strings else .113),.081 if flute else (.224 if strings else .157))
    anchors["mouth"] = list(stage(mouth)-origin)
    if conducting:
        podium(root)
    pattern = cut.Tailor(sys.modules[__name__],hip_y,seat_z,shoulder_y,shoulder_z,center)
    if not standing:
        # Padded musician's stool. The cello's end pin has its own floor pad.
        for h, m in [(.418,wood),(.464,hide)]:
            loft(m,root,[(0,h+dh,seat_z,.218*k,.187*k)
                         for dh,k in [(-.023,.9),(-.017,1),(.016,1),(.024,.92)]],20,power=.33)
        for x in [-.174,.174]:
            for z in (-.147,.147):
                tube(wood,root,[(x*1.17,.001,seat_z+z*1.1),(x*1.14,.08,seat_z+z),
                                (x,.424,seat_z+z)],[.016,.019,.025],10)
                tube(gold,root,[(x*1.17,.012,seat_z+z*1.1),(x*1.17,.026,seat_z+z*1.1)],.017,8)

    for side,s in [("L",1),("R",-1)]:
        hip = V((s*.098,hip_y,seat_z))
        if standing:
            knee = V((s*.127,.533,.034+s*.033))
            ankle = V((s*.158,.093,-.003+s*.067))
        else:
            knee = V((s*(.371 if strings else .116),.52,seat_z+(.402 if strings else .445)))
            ankle = V((s*(.366 if strings else .116),.084,knee.z-.057+s*.042))
        toe = ankle+V((s*.038,-.045,.148))
        upper = bone("thigh_"+side,hip,knee,hips)
        lower = bone("shin_"+side,knee,ankle,upper)
        foot = bone("foot_"+side,ankle,toe,lower)
        pattern.leg(side,hip,knee,ankle)
        # Rounded toe cap, vamp, waist and welt in one tapering shoe last.
        last=[]
        for z,w,y,d in [(-.069,.012,.054,.025),(-.055,.039,.062,.049),(-.019,.046,.074,.064),
                         (.018,.049,.075,.061),(.058,.051,.061,.048),(.086,.054,.049,.037),
                         (.132,.057,.042,.031),(.177,.051,.036,.022),(.195,.043,.033,.016),
                         (.212,.018,.029,.009),(.214,.006,.028,.003)]:
            last.append([(ankle.x+s*z*.17+w*cut.signpow(cos(k*tau/16),.82),
                          y+d*cut.signpow(sin(k*tau/16),.62),ankle.z+z) for k in range(16)])
        surface(last,hide,foot)
        loft(ink,foot,[(ankle.x+.012*s,h,ankle.z+.074,.054*k,.141*k)
                         for h,k in [(.001,.96),(.008,1.),(.019,.992),(.021,.94)]],22,power=.54)
        for h in [.058,.071,.084]:
            tube(ink,foot,[(ankle.x+s*.012+k*.032,.113-h*.35-.013*k*k,ankle.z+h)
                          for k in (-1.,-.5,0,.5,1.)],.0018,5)
    for side,s in [("L",1),("R",-1)]:
        left = s>0
        shoulder = V(((.175 if gown else .189)*s,shoulder_y,shoulder_z))
        if strings:
            wrist = V((.111,1.036,.106) if left else (-.348,.696,.204))
            palm = V((.067,1.087,.166) if left else (-.303,.68,.269))
            elbow = V((.287,.825,-.026) if left else (-.358,.845,-.036))
        elif flute:
            wrist = V((-.041,1.179,.043) if left else (-.459,1.187,-.062))
            palm = V((-.137,1.255,.037) if left else (-.45,1.281,-.045))
            elbow = V((.216,.912,.058) if left else (-.412,.923,-.148))
        elif keyboard:
            wrist = V((s*.213,1.16,.317))
            palm = V((s*.209,1.115,.386))
            elbow = V((s*.243,1.212,.133))
        elif conducting:
            wrist = V((s*.267,1.392 if left else 1.41,.387))
            palm = wrist+V((-s*.025,.028,.069))
            elbow = V((s*.298,1.203,.169))
        else:
            wrist = V((s*.225,1.38,.302))
            palm = V((s*.21,1.426,.364))
            elbow = V((s*.267,1.208,.09))
        clav = bone("clavicle_"+side,(s*.04,shoulder_y+.021,shoulder_z),shoulder,chest)
        upper = bone("upper_"+side,shoulder,elbow,clav)
        lower = bone("lower_"+side,elbow,wrist,upper)
        hand = bone("hand_"+side,wrist,palm,lower)
        if conducting and not left:
            tip = palm+V((.116,.267,.256))
            axis = (tip-palm).normalized()
            tube(wood,hand,[palm-axis*.074,palm-axis*.05,palm+axis*.03],
                 [.008,.015,.009],14)
            tube(gold,hand,[palm+axis*.03,palm+axis*.048],.009,14)
            tube(pearl,hand,[palm+axis*.047,tip],[.005,.0023],12)
            bone("tip_baton",tip,tip+axis*.012,hand)
        elif keyboard:
            # Both handles pivot from the wrist; anchors are on the striking faces.
            center_hit = V((s*.218,1.014,.673))
            axis = (center_hit-palm).normalized()
            tube(wood,hand,[palm-axis*.105,palm,center_hit],[.014,.012,.009],12)
            tube(gold,hand,[center_hit-axis*.075,center_hit-axis*.042],.011)
            oval(hide,hand,center_hit,(.044,.045,.044),16)
            tube(wood,hand,[center_hit+V((-.009,0,0)),center_hit+V((.009,0,0))],.046,16)
            marker = center_hit-V((0,.046,0))
            bone("tip_mallet_"+side,marker,marker+V((0,-.01,0)),hand)
        elif role=="percussionist":
            # The tip marker follows the striking face, not the hammer centre.
            center_hit = V((s*.206,1.687,.657))
            axis = (center_hit-palm).normalized()
            tube(wood,hand,[palm-axis*.107,palm,center_hit],[.013,.011,.008],12)
            tube(gold,hand,[center_hit-axis*.057,center_hit-axis*.026],.011,10)
            oval(pearl,hand,center_hit,(.033,.033,.033),16)
            tube(hide,hand,[center_hit+V((-.009,0,0)),center_hit+V((.009,0,0))],.0335,16)
            marker = center_hit+V((0,0,.0335))
            bone("tip_mallet_"+side,marker,marker+V((0,0,.009)),hand)
        if strings and not left:
            # Bow in hand. The tip marker lies at the midpoint of the hair.
            tube(wood,hand,[(-.396+k*.034,.666,.28-.012*sin(k*pi/21)) for k in range(22)],.005,10)
            tube(pearl,hand,[(-.319,.666,.242),(.324,.666,.242)],.0027,8)
            tube(hide,hand,[(-.332,.666,.259),(-.27,.666,.258)],.015,10)
            tube(gold,hand,[(-.392,.666,.28),(-.373,.666,.28)],.008,8)
            tube(wood,hand,[(.322,.666,.28),(.324,.666,.242)],.006,8)
            bone("tip_bow", (0,.666,.242),(.01,.666,.242),hand)

        bases=[]
        for j,name in enumerate(("index","middle","ring","little","thumb")):
            if flute:
                # Five fingers curve over the real key cups. The thumb supports the tube.
                key = ([0,1,2,3,1] if left else [11,12,13,14,13])[j]
                x = -.267-(-.136+key*.0261)
                a = palm+V(((1.5-j)*.016,.013,-.004))
                end = V((x,1.303,-.0045))
                bend = V((0,.039,.012 if left else -.009))
                if j==4:
                    a = palm.lerp(wrist,.35)
                    end = V((x,1.274,.013))
                    bend = V((.012,-.006,.008))
            elif conducting and left:
                a = palm+V(((j-1.5)*.016,0,.012))
                end = a+V(((j-1.5)*.011,.028,.074-.009*abs(j-1)))
                bend = V((0,.012,0))
                if j==4:
                    a = palm.lerp(wrist,.36)
                    end = palm+V((-.055,.032,.024))
                    bend = V((-.007,.012,.009))
            elif strings and left:
                a = palm+V((0,(1.5-j)*.017,0))
                end = V((.017-.009*j,1.127-j*.022,.187+j*.0028))
                bend = V((0,.008,.029))
                if j==4:
                    a = palm.lerp(wrist,.4)
                    end = V((-.006,1.071,.112))
                    bend = V((0,-.01,-.018))
            elif strings:
                a = palm+V(((1.5-j)*.017,.012,0))
                end = V((a.x,.656,.263))
                bend = V((0,.005,.036))
                if j==4:
                    a = palm.lerp(wrist,.45)
                    end = V((-.306,.65,.252))
                    bend = V((.015,-.01,-.01))
            else:
                a = palm+V((.014*s,(1.5-j)*.016,0))
                end = palm+V((-.011*s,(1.5-j)*.015,-.014))
                bend = V((s*.007,0,.032))
                if j==4:
                    a = palm.lerp(wrist,.55)
                    end = palm+V((.004*s,.034,.013))
                    bend = V((-.029*s,.015,.01))
            bases.append(a)
            b = a.lerp(end,.44)+bend
            c = a.lerp(end,.83)+bend*.58
            digit = bone(name+"_"+side,a,b,hand)
            distal = bone(name+"2_"+side,b,end,digit)
            bone("tip_"+name+"_"+side,end,end+V((0,.004,0)),distal)
            tube(skin,[hand, {hand:.65,digit:.35},digit,{digit:.44,distal:.56},distal,distal,distal,distal],
                 [a.lerp(palm,.83),a.lerp(palm,.35),a,a.lerp(b,.82),b.lerp(c,.38),c,c.lerp(end,.86),end],
                 [.0085,.009,.0083,.0077,.0073,.0066,.0055,.0018],8,.927)
        pattern.arm(side,shoulder,elbow,wrist,palm,bases)
    if keyboard:
        anchors["instruments"] = ["gamelan_saron_v1","bamboo_jegog_v1"]
    if role=="percussionist":
        anchors["pipes"] = [[(i-4.5)*.121, .074+.048-.001*i] for i in range(10)]
    if flute:
        anchors["lip"] = [0,.010,-.0015]
        anchors["held"] = [-.267,0,.09]
        anchors["lectern"] = [0,0,.54]
    return pattern.finish()


def harpist():
    strings = [dict(midi=24+12*(i//7)+(0, 2, 4, 5, 7, 9, 11)[i % 7],
                    pos=list(string_anchor(i)-origin)) for i in range(44)]
    pedals = [[-.382+i*.077, .068-1.2, .298] for i in range(7)]
    anchors.update(instrument="concert_harp_v1", strings=strings, pedals=pedals, units="m")
    root = bone("seat", (.61, .43, .11), (.61, .49, .11))
    pelvis = bone("hips", (.61, .56, .11), (.59, .72, .11), root)
    spine = bone("spine", (.59, .72, .11), (.55, .90, .125), pelvis)
    chest = bone("chest", (.55, .90, .125), (.51, 1.118, .132), spine)
    neck = bone("neck", (.51, 1.118, .132), (.531, 1.246, .166), chest)
    head = bone("head", (.531, 1.246, .166), (.528, 1.443, .175), neck)
    # Piano bench with a rolled leather cushion, piping, stretchers and brass ferrules.
    for h, d, r, m in [(.40, .041, .185, wood), (.44, .044, .195, hide), (.453, .003, .196, wood)]:
        loft(m, root, [(.61, h+d*u, .11, r*k, .292*k) for u, k in
                       [(0,.93),(.1,.99),(.28,1),(.8,1),(.95,.97),(1,.9)]], 40, power=.23)
    for s in [-1, 1]:
        for f in [-1, 1]:
            def leg(y):
                return (.61+f*(.158-.034*y), y, .11+s*(.252-.033*y))
            tube(wood, root, [leg(y) for y in (0, .05, .32, .355, .396, .412)],
                 [.015, .018, .024, .03, .024, .03], 16)
            for h in (.024, .36):
                tube(gold, root, [leg(h-.006), leg(h+.006)], .02 if h < .1 else .031, 16)
        tube(wood, root, [(.46, .21, .11+s*.245), (.76, .21, .11+s*.245)], .014)
    tube(wood, root, [(.61,.21,-.14),(.61,.21,.36)], .017)
    pattern = cut.Tailor(sys.modules[__name__],.56,0,1.084,.103,(.087,1.322,.091))
    # Seated silhouette. The two divided skirt panels clear the soundbox and pedal action.
    for side, s, z, toe_z in [("L", 1, .342, .298), ("R", -1, -.19, -.267)]:
        hip = V((.61,.57,.11+s*.089))
        knee = V((.184,.536,z))
        ankle = V((.159,.131 if s>0 else .089,toe_z))
        toe = V((.004,.089 if s>0 else .036,toe_z))
        thigh = bone("thigh_"+side, hip, knee, pelvis)
        shin = bone("shin_"+side, knee, ankle, thigh)
        foot = bone("foot_"+side, ankle, toe, shin)
        tip = bone("toe_"+side, toe, toe+V((-.034,0,0)), foot)
        pattern.leg(side,hip,knee,ankle)
        tube(skin, shin, [ankle, ankle+V((0,.15,0))], [.029,.043])
        tube(hide, foot, [ankle+V((.032,-.018,0)), ankle-V((0,.017,0)), toe, toe-V((.046,0,0))],
             [.027,.04,.046,.022], 18, .53)
        tube(hide, foot, [(.17,.004,toe_z),ankle], [.011,.018])
        oval(gold, tip, toe+V((.008,.023,0)), (.01,.003,.028))
    portrait(head,(.519,1.322,.197),-1.221,.139)
    for side, s, start in [("L",1,14),("R",-1,21)]:
        shoulder = V((.497,1.084,.132+s*.174))
        middle = string_anchor(start+2)
        wrist = middle+V((.132,.052,s*.143))
        arm = wrist-shoulder
        d = arm.length
        h = (.316**2-.274**2+d*d)/(2*d)
        pole = V((.12,-1,s*.44))
        elbow = shoulder+arm.normalized()*h+(pole-pole.project(arm)).normalized()*sqrt(.316**2-h*h)
        clav = bone("clavicle_"+side,(.51,1.102,.132+s*.041),shoulder,chest)
        upper = bone("upper_"+side,shoulder,elbow,clav)
        lower = bone("lower_"+side,elbow,wrist,upper)
        palm = middle+V((.062,.023,s*.083))
        hand = bone("hand_"+side,wrist,palm,lower)
        bases=[]
        for j, name in enumerate(("little","ring","middle","index","thumb")):
            target = string_anchor(start+2*(j-1))
            if j==0:
                target = middle+V((.018,-.056,s*.034))
            elif j==4:
                target = middle+V((.049,.071,s*.017))
            a = palm+V((.006*(j-2),.015*(j-2),s*.002*(j-2)))
            if j == 4:
                a = wrist.lerp(palm,.54)+V((0,.019,0))
            bases.append(a)
            b = a.lerp(target,.42)+V((-.013,.004,s*.013))
            c = a.lerp(target,.75)+V((-.009,.003,s*.009))
            t = target+V((0,0,s*.005))
            label = name+"_"+side
            first = bone(label,a,b,hand)
            second = bone(name+"2_"+side,b,c,first)
            third = bone(name+"3_"+side,c,target,second)
            bone("tip_"+label,target,target+V((0,0,-s*.005)),third)
            r = .010 if j == 4 else .0086
            tube(skin,[hand,{hand:.38,first:.62},first,{first:.48,second:.52},second,
                       {second:.42,third:.58},third,third,third],
                 [a.lerp(palm,.83),a.lerp(palm,.42),a,a.lerp(b,.8),b.lerp(c,.21),b.lerp(c,.88),c,t,target],
                 [r,r*.98,r*.96,r*.9,r*.87,r*.78,r*.77,r*.61,.002],9)
        pattern.arm(side,shoulder,elbow,wrist,palm,bases)
    return pattern.finish()


def export(body):
    rig = bpy.data.objects.new(ID,bpy.data.armatures.new("Concert"))
    scene.collection.objects.link(rig)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    for name,(a,b,parent) in bones.items():
        joint = rig.data.edit_bones.new(name)
        joint.head, joint.tail = a,b
        if parent:
            joint.parent = rig.data.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")
    trim = cut.make_mesh("Accessories",verts,faces,ids,weights,mats,uv)
    bpy.ops.object.select_all(action="DESELECT")
    trim.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active=body
    bpy.ops.object.join()
    body.name="Recital"
    body.parent=rig
    if role=="stringist":
        cut.clear_bouts(body,anchors["height_m"])
    cut.shade(body,{velvet,satin,shirt},face_wash)
    body.modifiers.new("Skin","ARMATURE").object = rig
    glb = OUT/(ID+".glb")
    bpy.ops.export_scene.gltf(filepath=str(glb),export_format="GLB",export_yup=True,
                              export_animations=False,export_skins=True,export_cameras=False,
                              export_vertex_color='ACTIVE',export_tangents=True)
    print("PERFORMER", ID, glb.stat().st_size,"bytes",len(bones),"bones",len(body.data.vertices),
          "vertices",len(body.data.loop_triangles),"triangles",len(mats),"materials")
    if not variant:
        (OUT / (ID+".json")).write_text(json.dumps(anchors,indent=2)+"\n",encoding="utf-8")


def cycles(scene, width, height, samples):
    scene.render.engine = "CYCLES"
    prefs = bpy.context.preferences.addons["cycles"].preferences
    for backend in ("OPTIX","CUDA"):
        prefs.compute_device_type = backend
        prefs.get_devices_for_type(backend)
        for d in prefs.devices:
            d.use = d.type==backend and "4060" in d.name
        if any(d.use for d in prefs.devices):
            scene.cycles.device = "GPU"
            break
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    scene.render.threads_mode = "FIXED"
    scene.render.threads = 6
    scene.render.resolution_x,scene.render.resolution_y = width,height
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "JPEG"
    scene.render.image_settings.quality = 96
    scene.view_settings.view_transform="AgX"
    scene.view_settings.look="AgX - Medium High Contrast"


def preview():
    # Re-import the exported skins and pair them with their actual instrument.
    # The instrument stays a separate pack. Rest transforms match the live rig.
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    bpy.ops.import_scene.gltf(filepath=str(OUT/(ID+".glb")))
    path = ROOT/"web/public/assets" if role=="harpist" else OUT.parent/"orchestra"
    if anchors["instrument"]:
        bpy.ops.import_scene.gltf(filepath=str(path/(anchors["instrument"]+".glb")))
    for obj in bpy.context.selected_objects:
        if obj.name.startswith("Parked_"):
            obj.hide_render = True
        if obj.name.startswith(("Flute_","Lectern_")):
            offset = (-.267,-.09,0) if obj.name.startswith("Flute_") else (0,-.54,0)
            obj.matrix_world = Matrix.Translation(offset) @ Matrix.Rotation(pi,4,"Z") @ obj.matrix_world
    bpy.ops.mesh.primitive_plane_add(size=1000,location=local((0,0,0)))
    floor = bpy.data.materials.new("Slate")
    floor.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value = (.036,.033,.041,1.)
    bpy.context.object.data.materials.append(floor)
    # The backdrop is lit only by the portrait softboxes.
    bpy.ops.mesh.primitive_uv_sphere_add(segments=48,ring_count=32,radius=6,location=local((0,1,0)))
    bpy.context.object.data.materials.append(floor)
    for face in bpy.context.object.data.polygons:
        face.use_smooth = True
    scene.world = bpy.data.worlds.new("Backdrop")
    scene.world.node_tree.nodes.get("Background").inputs[0].default_value = (.049,.066,.098,1)
    for p, watts, size, color in [((-1.6,2.65,1.7),119,1.16,(1.,.84,.69)),
                                   ((1.4,2.03,-1),184,1.24,(.68,.81,1.)),
                                   ((1.4,1.04,2.25),49,1.65,(1.,.87,.76))]:
        bpy.ops.object.light_add(type="AREA",location=local(p))
        light = bpy.context.object
        light.data.energy, light.data.size, light.data.color = watts,size,color
        light.rotation_euler = (V(local((.14,1.,0)))-light.location).to_track_quat("-Z","Y").to_euler()
    bpy.ops.object.camera_add()
    camera = scene.camera = bpy.context.object
    cycles(scene,1600,1200,32)

    def shot(name,eye,aim,lens):
        camera.location = local(eye)
        camera.data.lens = lens
        camera.rotation_euler = (V(local(aim))-camera.location).to_track_quat("-Z","Y").to_euler()
        scene.render.filepath = str(OUT/(name+".jpg"))
        bpy.ops.render.render(write_still=True)

    if role == "harpist":
        shot(ID,(-1.18,1.38,3.03),(.124,.976,.045),35)
        if not variant:
            scene.cycles.samples = 42
            shot("alice_portrait",(-.195,1.425,.849),(.52,1.308,.222),69)
    elif role == "conductor":
        shot(ID,(1.48,1.51,3.61),(0,1.036,.105),44)
    elif role == "malletist":
        shot(ID,(1.7,1.53,-3.02),(0,.892,.27),42)
    elif role == "stringist":
        shot(ID,(1.51,1.33,3.06),(-.04,.761,-.01),47)
    elif role == "flutist":
        shot(ID,(2.01,1.56,1.96),(-.112,.766,.018),38)
    else:
        shot(ID,(3.22,2.08,3.36),(0,1.165,.26),41)


def build(key,alt=False,photo=True):
    global role, origin, ID, scene, anchors, mats, bones, verts, faces, ids, weights, uv, variant, gown
    role,variant = key,alt
    gown = role=="harpist" or ((role=="flutist") != variant)
    instrument, height = ROLES[role]
    ID = "concert_"+role+"_v1"+("_alt" if variant else "")
    origin = V((0,height,0))
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    anchors = dict(instrument=instrument, role=role, units="m", height_m=height)
    mats = []
    bones, verts, faces, ids, weights, uv = {}, [], [], [], [], []
    palette()
    body=harpist() if role=="harpist" else section_player()
    export(body)
    if photo:
        preview()


if __name__ == "__main__":
    if not bpy.app.background:
        raise RuntimeError("Background mode required")
    args = sys.argv[sys.argv.index("--")+1:] if "--" in sys.argv else []
    for key in (args or ROLES):
        build(key)
        if key!="conductor":
            build(key,True,False)
