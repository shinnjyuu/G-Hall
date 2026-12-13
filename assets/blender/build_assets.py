"""G-Hall stage kit. Blender --background --python assets/blender/build_assets.py
All construction helpers use metres and the DSP's right-handed +Y up/-Z front.
Only the final mesh upload changes coordinates to Blender's +Z up convention.
"""
import bpy
import sys
import math
import random
from pathlib import Path
from math import pi, sin, cos, sqrt
from mathutils import Vector, Matrix
import numpy as np

sys.path.insert(0,str(Path(__file__).resolve().parent))
sys.dont_write_bytecode = True
from surfaces import FAMILY, SCALE, pack

uv_rng = random.Random(3471)
OUT = Path(__file__).resolve().parents[2] / "web" / "public" / "assets"
OUT.mkdir(parents=True, exist_ok=True)
SEED = 1927
TAU = 2 * pi
rng = random.Random(SEED)
matrix = Matrix.Identity(4)
groups = {}
materials = {}
bulbs = []
section = "Architecture"
identity = Matrix.Identity(4)


def begin():
    global section, matrix
    bpy.ops.wm.read_factory_settings(use_empty=True)
    section, matrix = "Architecture", identity
    groups.clear()
    materials.clear()
    bulbs.clear()
    rng.seed(SEED)
    uv_rng.seed(SEED)


def rgb(hexcode):
    return tuple((int(hexcode[i:i+2], 16)/255)**2.2 for i in (0, 2, 4))


def mat(name, color, metal=0., rough=.53, emission=0.):
    # A per-model palette override must keep its exact glTF texture binding.
    # Allocating a second material would silently add Blender's ".001".
    m = materials.get(name) or bpy.data.materials.new(name)
    m.use_backface_culling = True
    surface = m.node_tree.nodes.get("Principled BSDF")
    rgba = (*rgb(color), 1)
    surface.inputs["Base Color"].default_value = rgba
    surface.inputs["Metallic"].default_value = metal
    surface.inputs["Roughness"].default_value = rough
    surface.inputs["Emission Color"].default_value = rgba if emission else (0,0,0,1)
    surface.inputs["Emission Strength"].default_value = emission
    materials[name] = m
    return name


def palette():
    mat('Walnut','865038',rough=.42)
    mat('Oak','b98453',rough=.372)
    mat('Teak','a56a43',rough=.387)
    mat('Maple','e1c6a4',rough=.54)
    mat('Ash','dcb696',rough=.52)
    mat('Gilt','f4b357',.83,.36)
    mat('Bright','ffe5ae',.77,.26)
    mat('Bronze','ae672c',.76,.44)
    mat('Iron','46464c',.74,.4)
    mat('Ebony','1c1b20',.18,.43)
    mat('Shadow','100d0f',.07,.81)
    mat('Velvet','601326',.02,.92)
    mat('Silk','ac3047',.09,.56)
    mat('Leather','38302c',.04,.49)
    mat('Acoustic','383435',.02,.94)
    mat('Glass','23303a',.23,.256)
    mat('Crystal','e6ede7',.87,.085,.19)
    mat('Lamp','ffdb9b',.05,.2,5.7)
    mat('Silver','c6c4b9',.82,.27)


# Batch by finish, not by individual ornament. This keeps draw calls bounded.
class Batch:
    def __init__(self,finish):
        self.family=FAMILY.get(finish)
        self.verts, self.faces, self.uv, self.soft = [], [], [], []

    def add(self, pts, faces, smooth=False, uv=None):
        if self.family and not uv:
            # Planar chart per face for caps, mouldings and small reliefs.
            scale=SCALE[self.family]
            uv=[]
            u,v=uv_rng.random(),uv_rng.random()
            for f in faces:
                a,b,c=(Vector(pts[j]) for j in f[:3])
                n=(b-a).cross(c-a)
                drop=max(range(3),key=lambda k:abs(n[k]))
                uv.append([(u+pts[j][(drop+1)%3]/scale[0], v+pts[j][(drop+2)%3]/scale[1]) for j in f])
        offset = len(self.verts)
        for p in pts:
            x,y,z = matrix @ Vector(p)
            self.verts.append((x,-z,y))
        for i,f in enumerate(faces):
            self.faces.append(tuple(k+offset for k in f))
            self.soft.append(smooth and i < len(faces)-2)
            if uv:
                self.uv.extend(uv[i])

    def upload(self, name, finish, bevel):
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(self.verts, [], self.faces)
        mesh.materials.append(materials[finish])
        if self.uv:
            layer = mesh.uv_layers.new()
            layer.data.foreach_set('uv', np.array(self.uv, dtype='f').ravel())
        mesh.polygons.foreach_set('use_smooth', np.array(self.soft,dtype=bool))
        mesh.update()
        obj = bpy.data.objects.new(name,mesh)
        bpy.context.collection.objects.link(obj)
        if bevel:
            mod = obj.modifiers.new('Edge highlights','BEVEL')
            mod.width = bevel
            mod.segments = 1 if bevel < .004 else 2
            mod.limit_method = 'ANGLE'
            mod.harden_normals = True
        return obj


def batch(m, bevel=0., uv=False):
    key = (section, m, bevel, bool(FAMILY.get(m)))
    if key not in groups:
        groups[key] = Batch(m)
    return groups[key]


def box(m, x,y,z,w,h,d, bevel=0., angle=0., tilt=0.):
    transform = Matrix.Rotation(angle,3,'Y') @ Matrix.Rotation(tilt,3,'X')
    pts = [transform @ Vector((a*w/2,b*h/2,c*d/2)) + Vector((x,y,z))
           for c in (-1,1) for b in (-1,1) for a in (-1,1)]
    faces = [(0,2,3,1),(4,5,7,6),(0,4,6,2),(1,3,7,5),(2,6,7,3),(0,1,5,4)]
    uv = []
    if m in FAMILY:
        su,sv=SCALE[FAMILY[m]]
        u,v = uv_rng.random(),uv_rng.random()
        for f in faces:
            a,b = (pts[f[1]]-pts[f[0]]).length,(pts[f[3]]-pts[f[0]]).length
            # Long grain follows the long edge on each plank.
            uv.append([(u+i/su,v+j/sv) if a>b else (u+j/su,v+i/sv)
                       for i,j in ((0,0),(a,0),(a,b),(0,b))])
    if not bevel and min(w,h,d)>=.045 and max(w,h,d)>=.24 and section not in ('Seats','Floor'):
        bevel=.003
    batch(m,bevel).add(pts,faces,uv=uv)


def rod(m, start, end, r, r2=None, n=12, oval=1.):
    a,b = Vector(start),Vector(end)
    axis = (b-a).normalized()
    t = Vector((0,0,1)) if abs(axis.z)<.94 else Vector((1,0,0))
    u = axis.cross(t).normalized()
    v = axis.cross(u)*oval
    pts = [p + (u*cos(i*TAU/n)+v*sin(i*TAU/n))*radius
           for p,radius in ((a,r),(b,r2 if r2 is not None else r)) for i in range(n)]
    faces = [(i,(i+1)%n,(i+1)%n+n,n+i) for i in range(n)]
    faces.extend([tuple(reversed(range(n))),tuple(range(n,n*2))])
    uv=[]
    if m in FAMILY:
        su,sv=SCALE[FAMILY[m]]
        u0,v0=uv_rng.random(),uv_rng.random()
        length=(a-b).length/su
        step=(TAU*r/sv)/n
        for j in range(n):
            lo,hi=v0+j*step,v0+(j+1)*step
            uv.append([(u0,lo),(u0,hi),(u0+length,hi),(u0+length,lo)])
        for f in faces[-2:]:
            uv.append([(u0+r*cos(j*TAU/n)/su,v0+r*sin(j*TAU/n)/sv) for j in f])
    batch(m).add(pts,faces,True,uv)


def pillar(m,x,y,z,r,h,n=12,top=None):
    rod(m,(x,y,z),(x,y+h,z),r,top,n)


def ball(m,x,y,z,r,n=10,stretch=1.):
    pts = [(x+r*cos(i*TAU/n)*sin(j*pi/6),y+r*stretch*cos(j*pi/6),
            z+r*sin(i*TAU/n)*sin(j*pi/6)) for j in range(1,6) for i in range(n)]
    faces = [(a+i,a+(i+1)%n,a+n+(i+1)%n,a+n+i)
             for a in range(0,n*4,n) for i in range(n)]
    faces.extend([tuple(reversed(range(n))),tuple(range(4*n,5*n))])
    batch(m).add(pts,faces,True)


def orb(x,y,z,r):
    ball('Lamp',x,y,z,r)
    bulbs.extend([*list(matrix @ Vector((x,y,z))),r])


def arc(m,x,y,z,r,start,end,width,count=12):
    def point(i):
        a = start+(end-start)*i/count
        return (x+r*cos(a), y+r*sin(a), z)
    for j in range(count):
        rod(m,point(j),point(j+1),width,n=6)


def turned(m, origin, profile, n=16, axis=(0,1,0), smooth=True):
    """Lathe a section (axial distance, radius) around an arbitrary spindle."""
    centre=Vector(origin)
    up=Vector(axis).normalized()
    a=up.cross(Vector((0,0,1)) if abs(up.z)<.95 else Vector((0,1,0))).normalized()
    b=up.cross(a)
    pts=[centre+up*h+radius*(a*cos(i*TAU/n)+b*sin(i*TAU/n))
         for h,radius in profile for i in range(n)]
    sides=[(j*n+i,j*n+(i+1)%n,(j+1)*n+(i+1)%n,(j+1)*n+i)
           for j in range(len(profile)-1) for i in range(n)]
    if not profile[0]==profile[-1]:
        sides.extend([tuple(reversed(range(n))),tuple(range(len(pts)-n,len(pts)))])
    batch(m).add(pts,sides,smooth)


def tube(m,points,radius,n=6):
    """A connected sweep without the visible seams of individual cylinders."""
    line=list(map(Vector,points))
    pts=[]
    normal=Vector((0,0,1))
    for i,p in enumerate(line):
        v=(line[min(i+1,len(line)-1)]-line[max(i-1,0)]).normalized()
        if abs(v.dot(normal))>.98:
            normal=Vector((1,0,0)) if abs(v.x)<.97 else Vector((0,1,0))
        side=v.cross(normal).normalized()
        normal=side.cross(v)
        r=radius if isinstance(radius,(float,int)) else radius[i]
        for k in range(n):
            pts.append(p+r*(normal*cos(TAU*k/n)+side*sin(TAU*k/n)))
    faces=[(j*n+i,j*n+(i+1)%n,(j+1)*n+(i+1)%n,(j+1)*n+i)
           for j in range(len(line)-1) for i in range(n)]
    faces.extend([tuple(reversed(range(n))),tuple(range(len(pts)-n,len(pts)))])
    batch(m).add(pts,faces,True)


def leaf(m,base,tip,width,out):
    a,b=Vector(base),Vector(tip)
    normal=Vector(out).normalized()
    side=normal.cross((b-a).normalized())*width
    mid=a.lerp(b,.48)
    root=a.lerp(b,.24)
    pts=[a,root-side*.69,mid-side,b,mid+side,root+side*.69,mid+normal*width*.9]
    batch(m).add(pts,[(i,(i+1)%6,6) for i in range(6)])


def rosette(centre,r,petals=8,normal=(0,0,1)):
    axis=Vector(normal)
    a=Vector((1,0,0))
    b=axis.cross(a)
    c=Vector(centre)
    for j in range(petals):
        delta=r*(a*cos(TAU*j/petals)+b*sin(TAU*j/petals))
        leaf('Gilt' if j%2 else 'Bright', c+delta*.11, c+delta, r*1.85/petals,axis)
    turned('Gilt',centre,[(0,r*.29),(r*.13,r*.25),(r*.23,r*.09)],8,normal)


def volute(x,y,z,r,side=1,finish='Gilt'):
    path=[]
    for i in range(19):
        t=i/18
        a=3.1*pi*t-pi*.63
        s=r*(1-.93*t)
        path.append((x+side*s*cos(a),y+s*sin(a),z+.04*s*sin(a)))
    tube(finish,path,[r*(.145-.069*i/18) for i in range(19)],5)


def plank(finish,x,y,z,w,d):
    """Bevel only the exposed perimeter. Avoid drawing hidden board bottoms."""
    if w<.006:
        return
    inset=min(.0017,w*.19)
    pts=[]
    for h,t in [(y-.003,0),(y,inset)]:
        pts.extend([(x+i*(w*.5-t),h,z+j*(d*.5-t)) for i,j in [(-1,-1),(-1,1),(1,1),(1,-1)]])
    faces=[(i,(i+1)%4,(i+1)%4+4,i+4) for i in range(4)]+[(4,5,6,7)]
    offset=uv_rng.random()
    uv=[[(offset+(pts[k][0]-x)/2.05,.5+(pts[k][2]-z)/d) for k in f] for f in faces]
    batch(finish).add(pts,faces,uv=uv)


def instances(name,poses,make):
    """Build only one prototype, preserve an instancing group per material in glTF."""
    global section,matrix
    flush()
    old=section,matrix
    section,matrix=name,identity
    make()
    parent=bpy.data.objects.new(name+'Array',None)
    bpy.context.collection.objects.link(parent)
    convert=Matrix.Rotation(pi/2,4,'X')
    frames=[convert @ p @ convert.inverted() for p in poses]
    for (part,finish,bevel,_),g in groups.items():
        proto=g.upload(part+'_'+finish,finish,bevel)
        if proto.modifiers:
            # Applying on every copy gives Blender a distinct mesh per seat
            # and defeats EXT_mesh_gpu_instancing.
            bpy.context.view_layer.objects.active=proto
            bpy.ops.object.modifier_apply(modifier=proto.modifiers[0].name)
        for i,frame in enumerate(frames):
            obj=proto if not i else proto.copy()
            if i:
                bpy.context.collection.objects.link(obj)
            obj.parent=parent
            obj.matrix_local=frame
    groups.clear()
    section,matrix=old


def floor(w,d):
    global section
    section = 'Floor'
    box('Shadow',0,-.035,0,w,.06,d)
    rows = round(d/.21)
    for j in range(rows):
        x = -w/2
        while x < w/2-.003:
            length=min(rng.uniform(1.1,3.2),w/2-x)
            plank('Oak' if rng.random()<.78 else 'Teak',
                  x+length/2,0,-d/2+(j+.5)*d/rows,length-.001,d/rows-.001)
            x += length
    section = 'Architecture'


def flush():
    for (part,finish,bevel,uv),g in groups.items():
        name = part+'_'+finish
        g.upload(name,finish,bevel)
    groups.clear()


def finish(name, budget):
    flush()
    if bulbs:
        anchor = bpy.data.objects.new('LightRig',None)
        anchor['globes'] = bulbs
        bpy.context.collection.objects.link(anchor)
    path = OUT / (name+'.glb')
    bpy.ops.export_scene.gltf(filepath=str(path),export_format='GLB',export_yup=True,
        export_apply=True,export_extras=True,export_animations=False,export_gpu_instances=True,
        export_cameras=False,export_lights=False,export_image_format='JPEG',export_jpeg_quality=88)
    doc=pack(path)
    triangles = draws = 0
    for node in doc['nodes']:
        if 'mesh' not in node:
            continue
        inst = node.get('extensions',{}).get('EXT_mesh_gpu_instancing')
        n = doc['accessors'][next(iter(inst['attributes'].values()))]['count'] if inst else 1
        for p in doc['meshes'][node['mesh']]['primitives']:
            triangles += doc['accessors'][p['indices']]['count']//3*n
            draws += 1
    print(f'ASSET {name}: {path.stat().st_size} bytes, {triangles} triangles (budget {budget}), {draws} draws')
    if triangles > budget:
        raise RuntimeError(f'{name} exceeds triangle budget')


def seating():
    def seat():
        # Steam-bent shell, double-curved seat, piping and oiled wooden armrests.
        def pad(m,w,h,d,y,z,tilt,rise):
            pts=[]
            for x in (-1.,-.82,-.44,0,.44,.82,1.):
                for j in range(8):
                    a=TAU*j/8
                    v=h*.5*sin(a)*(1-.27*x**6)
                    u=d*.5*cos(a)*(1-.15*x**6)
                    pts.append((w*x*.5,y+v+rise*x*x,z-u+v*tilt-.043*x*x))
            faces=[(i*8+j,i*8+(j+1)%8,(i+1)*8+(j+1)%8,(i+1)*8+j)
                   for i in range(6) for j in range(8)]
            faces+=[tuple(reversed(range(8))),tuple(range(48,56))]
            batch(m).add(pts,faces,True)
        pad('Walnut',.55,.68,.12,.635,.14,.13,.018)
        pad('Velvet',.506,.555,.149,.68,.08,.13,.023)
        pad('Velvet',.504,.153,.475,.446,-.118,0,.022)
        pad('Velvet',.45,.439,.065,.674,.185,.13,.02)
        for side in (-1,1):
            box('Walnut',side*.264,.322,-.018,.044,.64,.335)
            box('Walnut',side*.265,.65,-.067,.074,.041,.427,.003)
            box('Bronze',side*.265,.622,-.068,.061,.018,.418)
        tube('Bronze',[(.262*i/4,.974-.043*(i/4)**4,.184-.037*(i/4)**2)
                       for i in range(-4,5)],.011,4)
    frames=[]
    for i in range(23):
        for j in range(20):
            x=(j-9.5)*.61+(-.8 if j<10 else .8)
            z=-8.5+i*1.02-.018*x*x
            frames.append(Matrix.Translation((x,0,z)) @ Matrix.Rotation(.021*x,4,'Y'))
    instances('Seats',frames,seat)


def frieze():
    # Cast leaf-and-scroll brackets, set back below the projecting rail.
    for s in (-1,1):
        x=s*.953
        box('Walnut',x,-.56,.21,.205,.56,.44,.027)
        box('Gilt',x,-.38,.076,.258,.079,.44,.014)
        tube('Bronze',[(x,-.89,.21),(x,-.81,.09),(x,-.72,-.02),
                       (x,-.51,-.037),(x,-.45,-.14)],[.047,.071,.083,.087,.109],8)
        for i in range(-2,3):
            leaf('Gilt',(x,-.849,.026),(x+i*.049,-.46+.013*i*i,-.164),.046,(0,0,-1))
        # Two outward curling acanthus scrolls.
        volute(.59*s,.294,-.197,.177,s)
        tube('Bright',[(s*(.20+t*.86),.265+.139*sin(t*TAU-.76),-.194)
                       for t in np.linspace(0.,1.,13)],.016,5)
        for j in range(7):
            u=.32+j*.13
            a=.265+.139*sin((u-.2)/.86*TAU-.76)
            leaf('Gilt',(s*u,a,-.208),(s*(u+.128),.304+(.185 if j%2 else -.185),-.219),
                 .053,(0,0,-1))
    rosette((0,.28,-.192),.242,12,(0,0,-1))
    for i in range(-4,5):
        x=i*.235
        turned('Gilt',(x,.883,.141),[(0,.034),(.035,.031),(.059,.019),
               (.111,.033),(.157,.017),(.203,.03)],6)


def ceiling_medallion():
    rosette((0,0,0),1.34,16,(0,-1,0))
    for s in (-1,1):
        for t in (-1,1):
            rosette((1.15*s,0,1.27*t),.262,7,(0,-1,0))
    for r in (.5,1.39):
        turned('Bronze',(0,0,0),[(0,r-.025),(-.056,r),(-.044,r+.027),(0,r+.036),(0,r-.025)],36)
    turned('Bright',(0,0,0),[(0,.36),(-.19,.27),(-.21,.32),(-.28,.24),(-.42,.095)],16)


def gallery():
    """Three tiers flowing around the parterre, with a curved rear gallery."""
    global matrix
    path=[(-7.5,-13+i*3.35) for i in range(9)]
    for i in range(1,11):
        path.append((-7.5*cos(i*pi/10),13.8+7.45*sin(i*pi/10)))
    path.extend([(7.5,13.8-i*3.35) for i in range(1,9)])
    panels=[]
    for idx,((x,z),(xx,zz)) in enumerate(zip(path,path[1:])):
        angle = -math.atan2(zz-z,xx-x)
        matrix = Matrix.Translation(((x+xx)/2,0,(z+zz)/2)) @ Matrix.Rotation(angle,4,'Y')
        # Local -Z faces the stalls.
        length = math.hypot(xx-x,zz-z)
        for level,y in enumerate([3.85,8.0,12.15]):
            panels.append(matrix @ Matrix.Translation((0,y,0)) @ Matrix.Diagonal((length/2.51,1.,1.,1.)))
            box('Walnut',0,y-.16,1.20,length+.16,.33,2.42)
            box('Bronze',0,y+.26,0,length+.06,1.02,.17)
            box('Velvet',0,y+.29,-.10,length-.22,.54,.045)
            for dy,h,width,m in [(-.33,.095,.25,'Gilt'),(-.19,.055,.24,'Bright'),
                                 (-.07,.07,.24,'Gilt'),(.63,.068,.26,'Gilt'),
                                 (.78,.13,.32,'Walnut'),(.87,.045,.30,'Bright')]:
                box(m,0,y+dy,-.09,length+.07,h,width)
            # Recessed panel frames, central jewel and repeating dentil band.
            for k in (-1,1):
                box('Gilt',k*(length/2-.2),y+.285,-.14,.055,.52,.046)
                box('Bronze',k*length*.22,y+.29,-.14,length*.29,.045,.04)
            for k in range(12):
                box('Gilt',length*((k+.5)/12-.5),y-.135,-.215,.085,.115,.07)
            for k in range(4):
                a,b = k*pi/2,(k+1)*pi/2
                rod('Gilt',(.47*cos(a),y+.28+.225*sin(a),-.18),
                    (.47*cos(b),y+.28+.225*sin(b),-.18),.028,n=5)
            ball('Bright',0,y+.28,-.173,.093,7)
            for s in [-1,1]:
                for k in range(4):
                    angle=k*pi/2+s*.31
                    cx=s*(length*.5-.34)
                    rod('Bright',(cx,y+.29,-.19),
                        (cx+.112*cos(angle),y+.29+.155*sin(angle),-.195),.039,.015,5)
                rod('Bronze',(s*.38,y+.27,-.16),(s*length*.37,y+.51,-.16),.016,n=5)
                rod('Bronze',(s*.38,y+.27,-.16),(s*length*.37,y+.059,-.16),.016,n=5)
            # Brass safety rail and turned spindles along each gallery.
            box('Gilt',0,y+1.098,.15,length+.02,.047,.043)
            for k in range(5):
                pillar('Bronze',(k-2)*length/5,y+.83,.15,.025,.26,6)
            pillar('Bronze',0,y+.83,-.11,.054,.24,8)
            pillar('Gilt',0,y+.94,-.11,.067,.105,8,.16)
            orb(0,y+1.19,-.11,.185)
            if idx%2==0:
                pillar('Gilt',-length*.5,y+.85,.13,.12,2.97,12,.097)
                for a,b in [(1.,.22),(3.55,.18),(3.64,.24)]:
                    pillar('Bright',-length*.5,y+a,.13,b,.1,8)
        if idx%2==0:
            pillar('Bronze',0,0,.64,.17,3.5,12,.14)
            for a in [.14,.42,3.15,3.34]:
                pillar('Gilt',0,a,.64,.27,.16)
    matrix = identity
    instances('Corbel',panels,frieze)


def organ():
    # Five graduated towers and three ranks of illuminated flue pipes.
    box('Shadow',0,8,-24.17,18.9,16,.39)
    for s in (-1,1):
        for j in range(12):
            pillar('Velvet',s*(5.93+j*.285),.64,-23.87+.026*sin(1.84*j),.189,13.27,12,.185)
        box('Bronze',s*7.55,13.98,-23.79,3.66,.16,.42,.022)
        box('Gilt',s*7.55,13.88,-23.7,3.66,.06,.43)
    box('Walnut',0,3.58,-23.72,13,5.2,.6)
    for i in range(-6,7):
        x = i*.96
        box('Bronze',x,3.62,-23.39,.81,3.86,.09,.03)
        box('Walnut',x,3.62,-23.33,.70,3.71,.065)
        box('Gilt',x,3.62,-23.29,.053,3.36,.045)
        for s in (-1,1):
            box('Gilt',x+s*.31,3.62,-23.29,.018,3.54,.036)
            for j in (-1,1):
                rod('Gilt',(x,3.62+j*.74,-23.24),(x+s*.29,3.62,-23.24),.015,n=6)
        rosette((x,3.62,-23.235),.196,10)
        for h in (2.358,4.88):
            volute(x,h,-23.24,.235,1 if h<3 else -1)
            for k in (-1,1):
                leaf('Gilt',(x,h,-23.259),(x+k*.28,h+(.44 if h<3 else -.44),-23.22),.074,(0,0,1))
    for i in range(-2,3):
        x = 2.35*i
        peak = (13.8,11.15,12.6)[abs(i)]
        z = (-23.04,-23.45,-23.2)[abs(i)]
        box('Walnut',x,(peak+5)/2,z-.37,2.39,peak-5,.39)
        for j in range(-5,6):
            px = x+j*.186
            top = peak-.43-.23*abs(j)
            radius=.092-.005*abs(j)
            pillar('Silver' if j%3 else 'Bright',px,6.24,z,radius,top-6.24,24)
            for height in (6.55,top-.15):
                pillar('Bronze',px,height,z,radius+.004,.018,16)
            box('Bright',px,6.49,z+radius,.11,.018,.011,tilt=.34)
            pillar('Gilt',px,5.77,z,.029,.47,12,.089)
            pillar('Bright',px,6.18,z,.098,.047)
            box('Shadow',px,6.39,z+radius,.091,.074,.01)
            pillar('Gilt',px,top,z,.096,.06)
        for s in (-1,1):
            pillar('Gilt',x+s*1.114,5.32,z+.04,.112,peak-5.7)
            rod('Bright',(x+s*1.22,peak-.93,z+.09),(x,peak+.12,z+.09),.102)
            rod('Gilt',(x+s*1.22,peak-.68,z+.08),(x,peak+.34,z+.08),.15)
            for k in range(3):
                box('Bright',x+s*1.105,peak-1.37+k*.13,z,.29+k*.062,.105,.35)
        for t in (-1,1):
            volute(x+t*.455,peak-.058,z+.237,.224,t)
            volute(x+t*.91,5.017,z+.35,.22,-t)
            for i in range(6):
                box('Bronze',x+t*(i+.5)*.188,5.464,z+.341,.099,.177,.106,.004)
            for h in (5.125,5.78):
                box('Walnut',x,h,z+.031,2.36,.195,.445,.036)
        rosette((x,peak-.037,z+.244),.262,12)
        ball('Gilt',x,peak+.52,z,.2)
        pillar('Bright',x,peak+.64,z,.11,.69,10,.012)
        for h in [5.24,5.6,5.79]:
            box('Gilt',x,h,z+.12,2.4,.11,.22,.02)
    # Classical colonnade, side porticoes and pleated velvet drapes.
    for sign in (-1,1):
        for i in range(3):
            x,z=sign*(6.17+i*1.23),-22.75+i*1.14
            box('Walnut',x,1.48,z,1.09,1.82,1.19,.055)
            pillar('Gilt',x,2.22,z,.396,10.16,24,.33)
            for k in range(12):
                c,t=cos(k*TAU/12),sin(k*TAU/12)
                rod('Bright',(x+.39*c,2.23,z+.39*t),(x+.33*c,12.29,z+.33*t),.039,n=6)
            for h,r in [(2.08,.57),(2.22,.5),(2.4,.45),(11.91,.45),(12.08,.49),(12.37,.6)]:
                pillar('Bright',x,h,z,r,.143,20)
            for k in range(8):
                ball('Gilt',x+.39*cos(k*pi/4),12.25,z+.39*sin(k*pi/4),.16,8,2)
            box('Bronze',x,12.78,z,1.35,.48,1.45,.045)
            box('Bright',x,13.03,z,1.61,.09,1.69)
            # Torus mouldings, acanthus leaves and twin ionic scrolls.
            turned('Bronze',(x,1.97,z),[(0,.59),(.077,.63),(.114,.56),(.18,.53),
                   (.23,.578),(.38,.45),(.5,.491),(.54,.392)],32)
            for j in range(16):
                c,t=cos(j*pi/8),sin(j*pi/8)
                leaf('Gilt',(x+.36*c,11.56,z+.36*t),(x+.58*c,12.44,z+.58*t),.115,(c,0,t))
            for side in (-1,1):
                volute(x+side*.392,12.32,z+.536,.227,side,'Bright')
                volute(x+side*.33,2.044,z+.595,.115,side)
            rosette((x,1.54,z+.608),.346,10)
        drape(sign)
        for i in range(5):
            tube('Bronze',[(sign*(8.116-.124*i),15.08-.56*i-.58*sin(t*pi),-20.5+7.85*t)
                           for t in np.linspace(0,1,19)],.079,7)
    for k in range(2):
        arc('Gilt' if k else 'Bronze',0,8.58,-22.57,8.46-k*.33,.08,pi-.08,.15,48)
    for j in range(29):
        a=.11+j*(pi-.22)/28
        ball('Bright',8.3*cos(a),8.58+8.3*sin(a),-22.54,.093)
    box('Walnut',0,1.05,-21.9,14.9,.96,2.6)
    for i in range(4):
        box('Oak',0,.71+.21*i,-19.28-i*.41,14.88,.24,.47,.013)
        box('Gilt',0,.81+.21*i,-19.06-i*.41,14.91,.034,.04)


def chandelier():
    """Suspended graduated brass hoops, curled arms and faceted prism chains."""
    turned('Bronze',(0,0,0),[(-1.38,.063),(-.95,.175),(-.42,.12),(.46,.096),
           (.68,.234),(.83,.195),(.91,.05),(3.98,.036),(4.28,.36)],16)
    def drop(x,y,z,w,h):
        turned('Crystal',(x,y,z),[(-h,.005),(-.31*h,w),(-.12*h,.74*w),(0,.009)],5,smooth=False)
    for y,r,count in [(0,1.49,18),(-.55,1.07,13),(-1.06,.657,9)]:
        turned('Gilt',(0,y,0),[(-.13,r-.05),(-.125,r+.035),(-.047,r+.037),
               (.024,r+.052),(.068,r-.037),(-.13,r-.05)],44)
        for j in range(count):
            a=TAU*j/count
            def p(rad,h):
                return (rad*cos(a),y+h,rad*sin(a))
            tube('Gilt',[p(r-.1,.01),p(r+.145,-.021),p(r+.216,.041),p(r+.228,.171)],.019,5)
            turned('Bright',p(r+.228,.174),[(0,.024),(.027,.11),(.069,.055)],8)
            pillar('Maple',*p(r+.228,.235),.024,.128,7)
            ball('Lamp',*p(r+.228,.429),.059,7,1.7)
            for k in range(3):
                b=a+TAU*k/(3*count)
                drop(r*cos(b),y-.137,r*sin(b),.052,.29+.067*(k%2))
            if j%2==0:
                tube('Bronze',[p(r*t**.75,1.47*(1-t)**1.46) for t in np.linspace(.04,1.,7)],.012,4)
                for t in np.linspace(.15,.93,9):
                    drop(*p(r*t**.75,1.47*(1-t)**1.46),.042,.121)
    ball('Lamp',0,-1.42,0,.175,12,1.28)
    drop(0,-1.57,0,.128,.47)


def drape(sign):
    # Continuous fluted nap with a pulled waist and a weighted double hem.
    rows=12
    cols=204
    pts=[]
    for j in range(rows+1):
        t=j/rows
        for i in range(cols+1):
            u=i/cols
            a=(u*23.5+.31*sin(t*pi)+.043*sin(13*u+5*t))*TAU
            depth=.174*cos(a)+.054*cos(2*a)+.13*sin(u*8*pi)+.115*sin(t*pi)
            x=sign*(8.53+depth-.35*sin(2.2*pi*u)*sin(t*pi))
            z=-20.78+8.28*u+.45*t*sin(pi*u)
            pts.append((x,.661+14.93*t+.074*cos(u*24)*((1-t)**6),z))
    faces=[]
    uv=[]
    for i in range(cols):
        for j in range(rows):
            k=j*(cols+1)+i
            f=(k,k+1,k+cols+2,k+cols+1)
            if sign<0:
                f=f[::-1]
            faces.append(f)
            uv.append([((n%(cols+1))*.075,(n//(cols+1))*1.57) for n in f])
    batch('Velvet').add(pts,faces,True,uv)
    for h in (.1,.166):
        tube('Gilt',[(x-.017*sign,y+h,z) for x,y,z in pts[:cols+1]],.016,5)


def sconce():
    # Backplate, hanging ornament, knurled escutcheon, gooseneck and socket.
    turned('Bronze',(0,0,0),[(0,.168),(.032,.189),(.063,.148),(.074,.068)],20,(0,0,1))
    for k in (-1,1):
        leaf('Gilt',(0,.06*k,.036),(0,.344*k,.042),.074,(0,0,1))
        volute(.086*k,-.09,.021,.092,k)
    tube('Gilt',[(0,.01,.076),(0,-.12,.128),(0,-.214,.21),
         (0,-.214,.242),(0,-.193,.267),(0,-.127,.267)],.028,8)
    turned('Bright',(0,-.164,.267),[(0,.038),(.037,.046),(.067,.115),(.093,.091)],16)


def hall():
    global section
    begin()
    palette()
    floor(19.1,48.9)
    fixtures=[]
    # Clear interior spans between inside faces.
    for s in [-1,1]:
        box('Walnut',s*9.595,8.875,0,.09,17.75,48.9)
        for j in range(10):
            z=-11.55+j*3.51
            box('Shadow',s*9.51,8.42,z,.05,16.4,3.04)
            for y in (2.,6.,10.,14.):
                box('Velvet',s*9.472,y,z,.07,3.16,2.5)
                box('Bronze',s*9.416,y,z,.1,2.71,1.96)
                box('Walnut',s*9.36,y,z,.04,2.48,1.72)
                fixtures.append(Matrix.Translation((s*9.338,y+.333,z)) @ Matrix.Rotation(-s*pi/2,4,'Y'))
                orb(s*9.071,y+.333,z,.111)
    box('Walnut',0,8.875,24.49,19.1,17.75,.08)
    box('Walnut',0,8.875,-24.49,19.1,17.75,.08)
    # Stage and three steps.
    section='Floor'
    box('Walnut',0,.30,-17.94,18.96,.6,12.97)
    for i in range(64):
        x=-9.4
        while x<9.398:
            length=min(rng.uniform(1.55,3.87),9.4-x)
            plank('Oak' if rng.random()>.21 else 'Teak',x+length*.5,.645,-24.28+i*.2015,length-.001,.2005)
            x+=length
    for j in range(3):
        box('Oak',0,.10+j*.205,-10.7-j*.342,15,.21,.36,.013)
        box('Gilt',0,.18+j*.205,-10.515-j*.342,15,.029,.04)
    for z in (-11.53,-11.68,-18.83):
        box('Bronze',0,.647,z,18.8,.003,.046)
    box('Velvet',0,.006,5.85,1.52,.01,32.76)
    for s in [-1,1]:
        box('Bronze',s*.67,.013,5.85,.035,.004,32.76)
    # Brass, ebony and maple marquetry. The inlay is flush with the stage.
    for s in (-1,1):
        for off,m in [(0,'Walnut'),(.078,'Bright'),(.122,'Walnut')]:
            box(m,0,.645,-15.2+s*(3.15+off),14.4+2*off,.003,.026)
            box(m,s*(7.2+off),.645,-15.2,.026,.003,6.3+2*off)
    for i in range(64):
        a=TAU*i/64
        b=a+pi/64
        delta=lambda angle,radius:(radius*cos(angle),.647,-15.2+radius*sin(angle))
        pts=[delta(a,1.78),delta(b,1.65),delta(a+TAU/64,1.78),delta(b,1.91)]
        batch('Teak' if i%2 else 'Walnut').add(pts,[(0,1,2,3)])
    for r,m in [(1.91,'Gilt'),(1.945,'Walnut'),(1.624,'Walnut'),(1.653,'Bronze')]:
        tube(m,[(r*cos(a),.646,-15.2+r*sin(a)) for a in np.linspace(0,TAU,97)],.008,5)
    section='Architecture'
    organ()
    gallery()
    section='Ceiling'
    box('Walnut',0,17.81,0,19.1,.12,48.9)
    for i in range(12):
        z=-22+i*4.
        for j in range(5):
            x=(j-2)*3.65
            box('Bronze',x,17.67,z,3.62,.19,3.93)
            box('Walnut',x,17.55,z,3.37,.135,3.66)
            box('Gilt',x,17.46,z,3.14,.085,3.46)
            box('Velvet',x,17.395,z,3.01,.06,3.31)
            for s in (-1,1):
                box('Bright',x+1.65*s,17.27,z,.052,.306,3.84)
                box('Walnut',x,17.19,z+1.88*s,3.65,.49,.144,.024)
    for s in (-1,1):
        for h,r in [(15.9,.3),(16.15,.15),(16.38,.11),(16.68,.34)]:
            box('Gilt' if r<.2 else 'Bronze',s*8.53,h,0,2.02,r,48.8)
    instances('Coffer',[Matrix.Translation(((j-2)*3.65,17.359,-22+i*4)) for j in range(5) for i in range(12)],ceiling_medallion)
    instances('Lustre',[Matrix.Translation((0,12.89,z)) for z in (-9.,2.,13.)],chandelier)
    instances('Sconce',fixtures,sconce)
    seating()
    finish('golden_hall_v1',1020000)


def speaker(x,y,z,r):
    # Turn the acoustic waveguide, rubber half-roll, concave diaphragm and
    # domed dust cap in actual section. A fine wire guard follows the dome.
    def spin(m,profile):
        turned(m,(x,y,z),[(a*r,b*r) for a,b in profile],32,(0,0,1))
    spin('Iron',[(0,1),(.042,1),(.058,.965),(.058,.89),(.035,.83),(0,.78),(0,1)])
    spin('Graphite',[(.01,.87),(.068,.84),(.097,.796),(.089,.758),(.056,.72),
                     (.012,.595),(.006,.43),(.023,.28),(.008,.17)])
    spin('Ebony',[(.024,.312),(.074,.294),(.128,.221),(.159,.084),(.161,.003)])
    for i in range(8):
        a=TAU*i/8
        rod('Matte',(x+.932*r*cos(a),y+.932*r*sin(a),z+.051*r),
            (x+.932*r*cos(a),y+.932*r*sin(a),z+.066*r),r*.026,n=6)
    for j in range(-9,10):
        u=j*.043
        v=sqrt(.418**2-u**2)
        for k in (0,1):
            wire=lambda s:(x+r*(s if k else u),y+r*(u if k else s),z+r*(.19-.68*(s*s+u*u)+k*.006))
            tube('Matte',[wire(s*v) for s in (-1,-.5,0,.5,1)],r*.0044,4)


def vu(x):
    box('Bronze',x,1.025,-.719,.213,.117,.014,.003)
    box('Ivory',x,1.025,-.708,.198,.102,.012,.002)
    for j in range(25):
        a=-.976+1.952*j/24
        lo=.082 if j%4 else .073
        rod('Shadow' if j<19 else 'Alert',(x+lo*sin(a),.973+lo*cos(a),-.699),
            (x+.09*sin(a),.973+.09*cos(a),-.699),.00115,n=5)
    arc('Shadow',x,.973,-.70,.092,.61,2.53,.00084,22)
    rod('Alert',(x,.98,-.696),(x+(.043 if x>0 else -.011),1.06,-.696),.00142,n=5)
    box('Ebony',x,.982,-.695,.045,.015,.007,.002)
    box('Glass',x,1.025,-.684,.20,.105,.003)


def console():
    global matrix
    box('Ebony',0,.55,-.27,3.87,.42,1.43,.044)
    for s in (-1,1):
        box('Iron',s*1.58,.27,-.27,.32,.52,1.1,.026)
        box('Walnut',s*1.98,.697,-.27,.124,.30,1.49,.03,tilt=.123)
    box('Leather',0,.695,.477,3.94,.145,.186,.052)
    for j in range(163):
        box('Walnut',(j-81)*.0235,.755,.539,.013,.002,.002)
    box('Iron',0,.61,.485,3.97,.039,.159,.012)
    for wing in (-1,1):
        matrix = Matrix.Translation((wing*1.109,.826,-.264)) @ Matrix.Rotation(.118,4,'X')
        box('Graphite',0,-.03,0,1.59,.079,1.33,.018)
        box('Iron',0,.135,-.573,1.60,.287,.135,.013,tilt=-.19)
        box('Glass',0,.144,-.446,1.574,.219,.004,tilt=-.19)
        for channel in range(24):
            x = (channel-11.5)*.064
            if channel%6==0:
                box('Ebony',x-.031,.011,.04,.009,.004,1.11)
            box('Shadow',x,.019,.353,.011,.012,.36)
            z=rng.uniform(.273,.458)
            box('Silver',x,.036,z,.046,.026,.079,.005)
            box('Matte',x,.05,z,.044,.002,.005)
            for step in (-1,1):
                box('Silver',x,.054,z+step*.026,.048,.012,.017,.002)
            for k in range(9):
                box('Silver',x+.018,.012,.235+k*.033,.011,.002,.0025)
            for j in range(6):
                z=.075-j*.091
                turned('Matte',(x,.011,z),[(0,.023),(.008,.024),(.032,.021),(.036,.018)],12)
                pillar(('Bronze','Silver','Blue','Silver','Track','Silver')[j],x,.047,z,.017,.003,12)
                a=rng.uniform(-1.83,1.83)
                box('Maple',x+.011*sin(a),.051,z+.011*cos(a),.003,.002,.021,angle=a)
                for k in range(5):
                    t=k*1.2-.83
                    box('Silver',x+.027*cos(t),.0105,z-.027*sin(t),.003,.001,.006,angle=t)
            box('Screen',x,.023,.144,.042,.014,.032)
            box('Amber' if channel%7==3 else 'Ice',x,.022,.194,.024,.012,.018)
            box('Shadow',x,.143,-.495,.047,.223,.026,tilt=-.19)
            for k in range(rng.randint(2,7)):
                box('Amber' if k>4 else 'Ice',x,.079+.021*k,-.466-.004*k,.022,.012,.005)
        matrix = identity
    box('Iron',0,.806,-.23,.602,.152,1.33,.016,tilt=.118)
    for i in range(7):
        for j in range(5):
            z=.042*j+.03
            box(['Silver','Graphite','Amber','Ebony'][rng.randrange(4)],(i-3)*.055,.851-z*.117,z,
                .045,.015,.033,tilt=.118)
    pillar('Silver',.14,.847,-.19,.078,.06,28)
    pillar('Ebony',.14,.9,-.19,.072,.015,28)
    box('Shadow',0,1.004,-.767,.54,.226,.09,.023)
    for x in (-.121,.121):
        vu(x)
    for k in range(40):
        a=TAU*k/40
        box('Silver',.14+.069*cos(a),.914,-.19+.069*sin(a),.002,.004,.009,angle=-a)
    pillar('Matte',.158,.912,-.224,.017,.014,16)
    for i in range(6):
        x=-.217+.087*i
        box('Ebony',x,.842,.327,.076,.026,.067,.006,tilt=.121)
        box('Alert' if i==5 else 'Ice',x,.857,.332,.029,.003,.007)
    for j in range(5):
        for i in range(5):
            z=-.395+j*.058
            box('Matte',-.212+i*.044,.919-.117*(z+.29),z,.034,.025,.044,.003,tilt=.118)
            box('Ice',-.212+i*.044,.935-.117*(z+.29),z,.014,.002,.003)
    # Nearfields and a multitrack display.
    for x in (-1.08,1.08):
        pillar('Iron',x,0,-1.33,.04,1.22)
        box('Ebony',x,1.268,-1.33,.66,.33,.29,.027)
        for a,r in [(-.174,.118),(0,.055),(.174,.118)]:
            speaker(x+a,1.27,-1.18,r)
        box('Ice',x,1.194,-1.177,.02,.005,.008)
    pillar('Graphite',0,.57,-1.61,.057,.94)
    box('Ebony',0,1.55,-1.57,1.43,.81,.088,.02)
    # One emissive screen quad in place of hundreds of tiny LED boxes.
    batch('LCD').add([(-.679,1.186,-1.511),(.679,1.186,-1.511),
                      (.679,1.914,-1.511),(-.679,1.914,-1.511)],
                     [(0,1,2,3)],uv=[[(0,0),(1,0),(1,1),(0,1)]])
    box('Glass',0,1.55,-1.487,1.367,.742,.003)


def studio():
    global matrix,section
    begin()
    palette()
    mat('Graphite','42424a',.43,.46)
    mat('Matte','313237',.47,.39)
    mat('Ivory','ffca85',.02,.32,1.62)
    mat('Alert','e64823',.35,.41,.49)
    mat('Ice','b2e7ff',.03,.27,1.66)
    mat('Amber','ffc36e',.03,.31,2.15)
    mat('Track','378c89',.1,.38,.49)
    mat('Blue','4b72b6',.1,.38,.57)
    mat('BrassLED','c3793e',.1,.38,.54)
    mat('TrackLight','d1f1eb',.08,.28,.57)
    mat('Screen','1f303e',.18,.28,.57)
    mat('LCD','ffffff',.05,.39,.93)
    floor(6.,8.)
    for s in (-1,1):
        box('Shadow',s*3.04,1.75,0,.08,3.5,8.)
        box('Ebony',0,1.75,s*4.04,6.,3.5,.08)
        for end in (-1,1):
            box('Acoustic',s*2.749,1.604,3.27*end,.621,3.17,.32,.058,angle=-s*end*.67)
            for h in (.198,1.58,3.043):
                box('Walnut',s*2.749,h,3.27*end,.664,.038,.35,.009,angle=-s*end*.67)
        for j in range(6):
            z = -2.65+j*1.19
            box('Walnut',s*2.935,1.53,z,.121,2.94,1.095,.013)
            box('Acoustic',s*2.86,1.66,z,.104,2.40,1.,.022)
            for a in range(11):
                box('Oak',s*2.769,1.73,z-.445+a*.089,.108,2.15,.043)
            box('Amber',s*2.78,.112,z,.021,.011,1.08)
    for k in range(24):
        box('Oak',-2.875+.25*k,1.68,3.83,.207,3.2,rng.uniform(.11,.31))
    # Three splayed walls, horizontal solid timber of independent depth.
    for s in (-1,0,1):
        angle=-.406*s
        matrix = Matrix.Translation((s*2.045,0,-3.556 if s else -3.941)) @ Matrix.Rotation(angle,4,'Y')
        width=1.999 if s else 2.255
        box('Acoustic',0,1.75,0,width,3.5,.07)
        for j in range(25):
            x=-width/2
            while x<width/2-.004:
                w=min(rng.uniform(.32,1.31),width/2-x)
                thick=rng.uniform(.055,.153)
                box(rng.choice(['Ash','Ash','Oak','Maple','Ash']),x+w/2,.07+j*.14,thick/2+.023,
                    max(.006,w-.0042),.135,thick,.003)
                x+=w
        if s:
            box('Shadow',0,1.875,.18,1.004,.896,.115,.017)
            box('Ebony',0,1.875,.24,.953,.84,.052,.022)
            speaker(-s*.113,1.874,.265,.287)
            for h in (1.68,2.05):
                speaker(s*.264,h,.265,.108)
            box('Ice',.391,1.507,.269,.026,.007,.003)
        else:
            box('Walnut',0,1.612,.189,2.156,1.47,.171,.025)
            box('Shadow',0,1.612,.278,2.027,1.344,.03)
            box('Ebony',0,1.612,.301,1.975,1.289,.03)
            box('Iron',0,2.641,.225,.982,.372,.16,.017)
            for i in (-1,0,1):
                speaker(i*.295,2.641,.308,.142 if i==0 else .098)
        matrix = identity
    section='Ceiling'
    box('Ebony',0,3.54,0,6,.08,8)
    for j in range(4):
        box('Walnut',0,3.39,-3.+1.96*j,5.96,.197,1.87,.011)
        box('Graphite',0,3.256,-2.58+1.96*j,3.97,.088,.81,.032)
    for z in [-2.81,.67,2.96]:
        for x in [-2.11,-.73,.73,2.11]:
            turned('Iron',(x,3.174,z),[(0,.127),(.036,.127),(.108,.098),(.112,.061),
                   (.06,.058),(.008,.093),(0,.107),(0,.127)],28)
            turned('Silver',(x,3.174,z),[(.017,.096),(.06,.055),(.055,.061),(.017,.096)],24)
            pillar('Lamp',x,3.174,z,.088,.013,24)
            bulbs.extend([x,3.15,z,.058])
    section='Console'
    console()
    finish('pro_studio_v1',205000)


def harp():
    global matrix
    begin()
    palette()
    mat('Rosewood','863828',.09,.244)
    mat('Spruce','ecc687',.02,.344)
    mat('Gut','e4d6b8',.08,.67)
    mat('Ruby','b94e41',.09,.62)
    mat('Indigo','3e6390',.11,.62)
    # The zero of the glTF is the vibrating centre, 1.2 m above the feet.
    matrix=Matrix.Translation((0,-1.2,0))
    for h,t,r,m in [(0,.042,.46,'Ebony'),(.042,.038,.47,'Gilt'),(.08,.092,.445,'Rosewood'),
                    (.172,.022,.438,'Bright'),(.194,.082,.406,'Walnut')]:
        edge=min(.005,t*.32)
        rod(m,(-.16,h,0),(-.16,h+edge,0),r-edge,r,n=48,oval=.53)
        rod(m,(-.16,h+edge,0),(-.16,h+t-edge,0),r,n=48,oval=.53)
        rod(m,(-.16,h+t-edge,0),(-.16,h+t,0),r,r-edge,n=48,oval=.53)
    for i in range(7):
        x=-.382+i*.077
        z=.235*sqrt(1-((x+.16)/.447)**2)
        box('Bronze',x,.122,z,.059,.087,.024,.006)
        box('Velvet',x,.122,z+.012,.039,.074,.013,.003)
        rod('Gilt',(x,.135,z),(x,.057,.292),.009,.013,n=12)
        for k in range(5):
            box('Bronze',x,.069,.276+k*.011,.036,.002,.002)
        box('Bright',x,.054,.298,.046,.028,.071,.006)
    # Angled, tapering resonator with spruce soundboard and binding.
    rod('Rosewood',(-.168,.241,0),(.586,1.613,0),.218,.064,42,.92)
    for s in (-1,1):
        rod('Bright',(-.267,.279,s*.174),(.577,1.61,s*.064),.016,.008)
        rod('Gilt',(-.291,.303,s*.159),(.54,1.609,s*.048),.018,.009)
    rod('Spruce',(-.346,.33,0),(.51,1.64,0),.069,.033,22,2.25)
    rod('Gilt',(-.392,.363,0),(.474,1.651,0),.013,n=16)
    for i in range(7):
        f=i/8
        ball('Bright',-.154+.76*f,.293+1.337*f,.22-.155*f,.017,10)
    for side in (-1,1):
        for i in range(11):
            t=i*.074
            x=-.181+t*.773
            y=.359+t*1.335
            z=side*(.222-t*.163)
            leaf('Gilt',(x,y,z),(x+.041,y+.078,z-side*.009),.014,(0,0,side))
            leaf('Bright',(x,y,z),(x+.052,y+.027,z-side*.006),.011,(0,0,side))
    # Fluted, slightly bowed forepillar with machined collars.
    def curve(t):
        return -.513-.049*sin(pi*t),.245+1.596*t
    for j in range(10):
        x,y=curve(j/10)
        a,b=curve((j+1)/10)
        rod('Gilt',(x,y,0),(a,b,0),.078-.016*j/10,.078-.016*(j+1)/10,24)
        for i in range(12):
            u=i*pi/6
            r=.081-.016*j/10
            rod('Bright',(x+r*cos(u),y,r*sin(u)),(a+(r-.0016)*cos(u),b,(r-.0016)*sin(u)),.005,n=6)
    for t in [.019,.064,.101,.158,.174,.854,.869,.905,.95,.991]:
        x,y=curve(t)
        pillar('Gilt',x,y-.023,0,.105,.037,32,.092)
        pillar('Bright',x,y+.014,0,.113,.009,36)
    for i in range(9):
        a=i*TAU/9
        ball('Bright',-.53+.085*cos(a),1.748,.085*sin(a),.033,10,2.38)
    for t in (.184,.282,.777,.857):
        cx,cy=curve(t)
        for side in (-1,1):
            volute(cx,cy,.094*side,.048,side)
            for k in range(5):
                leaf('Gilt',(cx,cy,.087*side),(cx+.024*(k-2),cy+.126,.087*side),.012,(0,0,side))
    turned('Gilt',(-.512,1.82,0),[(0,.097),(.034,.131),(.057,.129),(.09,.103),
             (.117,.109),(.133,.092),(.161,.034),(.188,.048),(.234,.008)],32)
    for i in range(12):
        a=TAU*i/12
        c,t=cos(a),sin(a)
        leaf('Bright',(-.512+.122*c,1.872,.122*t),(-.512+.091*c,2.011,.091*t),.031,(c,0,t))
        ball('Gilt',-.512+.091*c,2.011,.091*t,.012,8)
    ball('Bright',-.512,2.051,0,.024,14,1.7)
    # Use a continuous neck spline for the brass plate, tuning pins and strings.
    from harp_geometry import neck, harp_strings
    for m,dy,dz,r in [('Rosewood',0,0,.071),('Gilt',-.013,.049,.036),
                      ('Bright',.047,.048,.012),('Gilt',-.047,-.026,.021),
                      ('Bright',.022,-.067,.004)]:
        tube(m,[(neck(t)[0],neck(t)[1]+dy,dz) for t in np.linspace(0,1,72)],r,24)
    for strand in harp_strings():
        x,y,bottom = strand['x'],strand['top']+.013,strand['bottom']
        rod(strand['finish'],(x,bottom,strand['z0']),(x,strand['top'],strand['z1']),strand['radius'],n=12)
        rod('Bright',(x,y-.013,.041),(x,y-.013,.101),.008,n=8)
        turned('Bronze',(x,y-.013,.098),[(0,.009),(.006,.009),(.008,.005),(.014,.005)],8,(0,0,1))
        rod('Bright',(x,y+.022,.058),(x,y+.022,.093),.0046,n=10)
        rod('Gilt',(x,y+.022,-.039),(x,y+.022,-.088),.0058,n=8)
        box('Bronze',x,y+.022,-.093,.008,.013,.014,.001)
        ball('Bright',x,bottom,.03,.008,8)
    matrix=identity
    finish('concert_harp_v1',56000)


def microphone():
    global section
    begin()
    palette()
    # Powder-coated housings and bead-blasted nickel retain diffuse fill
    # when the pair is silhouetted against the key light.
    mat('Matte','45484c',.26,.44)
    mat('Iron','656971',.52,.38)
    mat('Silver','e1dcd2',.43,.45)
    mat('Enamel','ece4cc',.04,.48)
    # Keep the pickup centre at (0,0,0). The lower stem telescopes, so an
    # edit to pickup height never scales the capsules or the tripod feet.
    section='Tripod'
    for i in range(3):
        x,z=.384*cos(i*TAU/3),.384*sin(i*TAU/3)
        rod('Matte',(0,-.966,0),(x,-1.174,z),.019,.014)
        rod('Iron',(0,-1.117,0),(x*.72,-1.114,z*.72),.005)
        pillar('Ebony',x,-1.2,z,.027,.048)
    for y in [-1.144,-.992,-.365,-.14]:
        section='Tripod' if y<-.9 else 'Capsule'
        pillar('Iron',0,y,0,.03,.065,24)
        for j in range(7):
            pillar('Matte',0,y+.007*j,0,.032,.003,20)
    section='Stem'
    pillar('Matte',0,-1.176,0,.022,.872,20)
    section='Capsule'
    pillar('Silver',0,-.33,0,.012,.225,20)
    box('Iron',0,-.089,0,.263,.024,.048,.005)
    for j in range(-24,25):
        length=.014 if j%5==0 else .006
        for side in (-1,1):
            box('Enamel',j*.005,-.082-length/2,side*.0241,.00086,length,.0003)
        box('Enamel',j*.005,-.0769,0,.00086,.0003,length)
    for h in (-.958,-.339,-.123):
        section='Tripod' if h<-.9 else 'Capsule'
        turned('Matte',(0,h,0),[(.022,.007),(.053,.007),(.058,.024),(.074,.024),(.077,.018)],24,(1,0,0))
        for j in range(18):
            a=TAU*j/18
            rod('Iron',(.059,h+.024*cos(a),.024*sin(a)),(.073,h+.024*cos(a),.024*sin(a)),.0016,n=5)
    for s in (-1,1):
        def point(distance):
            return Vector((-s*distance*.707,s*.017,distance*.707))
        pillar('Matte',-s*.096,-.084,.012,.012,.087+s*.017)
        rod('Matte',(-s*.096,s*.017,.012),point(.135),.012)
        for mat_id,a,b,r in [('Matte',.029,.218,.016),('Bronze',.024,.032,.0165),
                             ('Silver',-.014,.024,.016),('Iron',.219,.258,.01),
                             ('Iron',.1,.153,.022)]:
            rod(mat_id,point(a),point(b),r,n=24)
        axis=(point(.2)-point(0)).normalized()
        def radial(a):
            return Vector((.7071*cos(a),sin(a),s*.7071*cos(a)))
        # Rolled end rims close off the cut edges of the braided sleeve.
        for d in (-.014,.023):
            turned('Silver',point(d),[(-.001,.015),(-.0004,.0171),(.001,.0171),
                   (.0014,.0157)],24,axis)
        for j in range(-8,9):
            offset=j*.0017
            half=sqrt(.015**2-offset**2)
            for a in (pi/4,-pi/4):
                mid=point(-.0151)+radial(a)*offset
                span=radial(a+pi/2)*half
                rod('Iron',mid-span,mid+span,.00031,n=4)
        # Two helical wire families cross over the fine gauze of the capsule.
        for j in range(16):
            for twist in (-1,1):
                path=[]
                for k in range(12):
                    t=k/11
                    a=TAU*j/16+twist*t*1.76
                    path.append(point(-.014+.038*t)+radial(a)*(.01656+twist*.00013))
                tube('Iron',path,.000365,4)
        for d in (.085,.161):
            turned('Matte',point(d),[(-.003,.036),(.003,.036),(.003,.032),
                   (-.003,.032),(-.003,.036)],24,axis)
            turned('Iron',point(d),[(-.003,.019),(.003,.019),(.003,.015),
                   (-.003,.015),(-.003,.019)],24,axis)
            for i in range(8):
                a=i*pi/4
                for twist in (-1,1):
                    rod('Ebony',point(d)+radial(a)*.034,point(d)+radial(a+twist*.78)*.018,.0011,n=5)
        for a in (0,pi):
            rod('Iron',point(.085)+radial(a)*.034,point(.161)+radial(a)*.034,.0025,n=6)
        rod('Gilt',point(.047),point(.05),.0165,n=20)
        prev=point(.257)
        for i in range(1,16):
            t=i/15
            q=point(.26*(1-t)+.064*sin(pi*t))
            q.y-=.48*t
            rod('Ebony',prev,q,.003,n=6)
            prev=q
    finish('mic_xy_v1',20000)


if __name__ == '__main__':
    if not bpy.app.background:
        raise RuntimeError('Use Blender in background mode only.')
    builders={'hall':hall,'studio':studio,'harp':harp,'mic':microphone}
    requested=sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else builders
    for key in requested:
        builders[key]()
