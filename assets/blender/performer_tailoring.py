"""Continuous, weighted costume block in metres, Y up, +Z towards the score.

The bodice has two open scyes. Sleeves grow from those very edges. Similarly,
two inseams share the crotch bridge, rather than capping the legs at the hip.
Catmull-Clark interpolates both the surface and its deform weights.
"""
from math import cos, sin, pi, tau, atan2, sqrt, exp
from mathutils import Vector as V
import bpy
import bmesh
import numpy as np
from mathutils.bvhtree import BVHTree


def texture(material, strands=False):
    """Bake tileable jacquard / combed strand relief into a tangent normal map."""
    n = 512
    v, u = np.mgrid[0:n, 0:n] * (tau / n)
    if strands:
        x = u + .055*np.sin(v+3*u) + .018*np.sin(v*3+u*8)
        h = .22*np.sin(29*x)+.14*np.cos(53*x+np.sin(3*v))+.085*np.cos(91*x+np.sin(v))
    else:
        x = u+.002*np.sin(v*6)
        h = .12*np.sin(71*x)*np.sin(71*v) + .026*np.cos(142*x) + .02*np.sin(142*v)
        # Bias-cut silk has small, directional pulls under the broader folds.
        for k in range(3,12):
            h += .14*np.sin(k*x*2+np.sin(k*v)*.6)*np.cos((k-2)*v)
    def gradient(axis):
        return np.roll(h,1,axis=axis)-np.roll(h,-1,axis=axis)
    dx,dy = gradient(1),gradient(0)
    inv = .5/np.sqrt(1+dx*dx+dy*dy)
    rgba = np.stack([.5+dx*inv,.5+dy*inv,.5+inv,np.ones_like(dx)],axis=-1)
    image = bpy.data.images.new("Combed" if strands else "Crepe",n,n,alpha=False,is_data=True)
    image.pixels.foreach_set(rgba.astype(np.float32).ravel())
    image.pack()
    for mat in material:
        tree = mat.node_tree
        sampler = tree.nodes.new("ShaderNodeTexImage")
        sampler.image = image
        normal = tree.nodes.new("ShaderNodeNormalMap")
        normal.inputs["Strength"].default_value = .78 if strands else .46
        tree.links.new(sampler.outputs["Color"],normal.inputs["Color"])
        tree.links.new(normal.outputs["Normal"],tree.nodes["Principled BSDF"].inputs["Normal"])


def blend(a,b,t):
    t = min(1.,max(0.,t))
    return {a:1-t,b:t} if 0<t<1 else {a if t==0 else b:1.}


def signpow(x,p):
    return (-1 if x<0 else 1)*abs(x)**p


def make_mesh(name, verts, faces, ids, weights, mats, uv):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts,[],faces)
    for mat in mats:
        mesh.materials.append(mat)
    uv_layer = mesh.uv_layers.new(name="Tailor")
    uv_layer.data.foreach_set("uv",np.array(uv,dtype=np.float32).ravel())
    for f,index in zip(mesh.polygons,ids):
        f.material_index = index
        f.use_smooth = True
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.recalc_face_normals(bm,faces=bm.faces[:])
    if name=="Cut":
        assert all(e.is_manifold for e in bm.edges), "open seam in the tailored cage"
        assert len(bm.verts)-len(bm.edges)+len(bm.faces)==2, "disconnected joint"
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name,mesh)
    bpy.context.scene.collection.objects.link(obj)
    groups = {n:obj.vertex_groups.new(name=n) for row in weights for n in row.keys()
              if not obj.vertex_groups.get(n)}
    for i,row in enumerate(weights):
        for key,w in row.items():
            if w>0:
                groups[key].add([i],w,"REPLACE")
    return obj


def clear_bouts(obj, height):
    """Ease the finished gown or trouser panels around the largest cello.

    The frontal lower bout is 219 mm plus binding per side, at up to 1.25x.
    Keep an air gap at the ribs. Only redistribute leg and skirt material,
    never the bow, fingers, pelvis anchor or lapels. Work in glTF metres.
    """
    def ramp(t):
        t = max(0.,min(1.,t))
        return t*t*(3.-2.*t)
    lower = {g.index for g in obj.vertex_groups if g.name.startswith(("hips","shin_","thigh_"))}
    edge = (.219+.005)*1.25
    mesh = obj.data
    corrected = 0
    for v in mesh.vertices:
        x,minus_z,y = v.co
        h = y+height
        if h<.14 or h>.77 or minus_z>.12 or abs(x)>.52:
            continue
        if not any(group.group in lower for group in v.groups):
            continue
        # Ease in behind the ribs. Blend out below the soundboard and
        # above the lap, preserving the tailored waist and the full hem.
        q = ramp((.12-minus_z)/.12)*ramp((h-.14)/.144)*ramp((.77-h)/.106)
        w = abs(x)
        # Only ease the inner seam, keeping shin and foot centres aligned.
        # A rounded maximum smoothly blends back to the original silhouette.
        shoulder = .5*(w+.287+sqrt((w-.287)**2+.021**2))
        if w<edge and minus_z<0 and .29<h<.66:
            corrected += 1
        v.co.x = x+(1 if x>=0 else -1)*q*(shoulder-w)*ramp(w/.104)
        if minus_z<0. and .29<h<.66:
            assert abs(v.co.x)>edge, f"cloth inside the lower bout at {v.co[:]}"
    print("BOUT eased",corrected,"vertices around 1.25x desk")
    mesh.update()


def shade(obj, palette, face_wash):
    """Bake short-range fold visibility on the finished, subdivided skin.
    Use COLOR_0 so the occlusion moves with the sleeve, including in Godot.
    """
    mesh = obj.data
    # Triangulate cap polygons explicitly before computing MikkTSpace tangents.
    bm=bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.triangulate(bm,faces=[f for f in bm.faces if len(f.verts)>4])
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()
    tree = BVHTree.FromPolygons([v.co for v in mesh.vertices],[f.vertices[:] for f in mesh.polygons])
    colors = mesh.color_attributes.new(name="WeftAO",type='BYTE_COLOR',domain='POINT')
    mesh.color_attributes.active_color = colors
    white = np.ones((len(mesh.vertices),4),np.float32)
    fabric = {i for f in mesh.polygons if f.material_index in palette for i in f.vertices}
    rays = [(cos(i*2.4)*sqrt((i+.5)/12),sin(i*2.4)*sqrt((i+.5)/12),
             sqrt(1-(i+.5)/12)) for i in range(12)]
    for i in fabric:
        v = mesh.vertices[i]
        n = v.normal
        a = n.orthogonal().normalized()
        b = n.cross(a)
        p = v.co+n*.0014
        shade = 0.
        for x,y,z in rays:
            d = tree.ray_cast(p,x*a+y*b+z*n,.069)[3]
            if d is not None:
                shade += 1.-d/.069
        white[i,:3] = 1.-.78*shade/12
    for v in mesh.vertices:
        rgb=face_wash.get(tuple(round(t,5) for t in v.co))
        if rgb:
            white[v.index,:3]=rgb
    colors.data.foreach_set("color",white.ravel())
    # glTF / Godot import four influences per vertex. Normalize explicitly
    # after subdivision to prevent skin shrinkage at the clavicle and wrist.
    for v in mesh.vertices:
        row = sorted(((g.weight,g.group) for g in v.groups),reverse=True)
        assert row, "unweighted skin"
        if len(row)>4 or row[0][0]>1. or abs(sum(w for w,i in row)-1)>1.e-6:
            total = sum(w for w,i in row[:4])
            for w,i in row[4:]:
                obj.vertex_groups[i].remove([v.index])
            for w,i in row[:4]:
                obj.vertex_groups[i].add([v.index],min(1.,w/total),"REPLACE")
    assert not mesh.validate(verbose=True), "invalid character skin"


class Tailor:
    def __init__(self,a,hip_y,seat_z,shoulder_y,shoulder_z,center):
        self.a = a
        self.gown = a.gown
        self.harp = a.role=="harpist"
        self.tall = a.role not in ("harpist","stringist","flutist")
        self.y,self.z = hip_y,seat_z
        self.sy,self.sz = shoulder_y,shoulder_z
        self.center = V(center)
        self.verts,self.faces,self.weights,self.ids,self.uv = [],[],[],[],[]
        self.block()

    def world(self,p):
        x,y,z = p
        return V((.61-z,y,.11+x)) if self.harp else V(p)

    def pt(self,p):
        x,y,z = p
        return V((z-.11,y,.61-x)) if self.harp else V(p)

    def vertex(self,p,weight):
        self.verts.append(self.a.local(self.a.stage(self.world(p))))
        self.weights.append({weight:1} if isinstance(weight,str) else weight)
        return len(self.verts)-1

    def face(self,ids,mat,uv=None):
        self.faces.append(tuple(ids))
        self.ids.append(mat)
        self.uv.extend(uv if uv else [(0.,0.)]*len(ids))

    def stitch(self,A,B,mat,v=0.,length=.12,skip=(),repeat=2.):
        n = len(A)
        assert n==len(B)
        for j in range(n):
            if j in skip:
                continue
            u,h = repeat*j/n,repeat*(j+1)/n
            k = (j+1)%n
            self.face([A[j],A[k],B[k],B[j]],mat,
                      [(u,v),(h,v),(h,v+length),(u,v+length)])

    def ring(self,pts,weight):
        return [self.vertex(p,weight) for p in pts]

    def spine(self,y):
        t = (y-self.y)/(self.sy-self.y)
        return self.z+(self.sz-self.z)*max(0.,t)**1.3-.012*sin(t*pi)

    def body(self,h,rx,rz,u):
        y = self.sy+h
        side = abs(cos(u))
        d = 1.+.028*sin(7*u+17*h)*exp(-((h+.234)/.105)**2)
        # Acromion falls away from the neck. Bias the chest fullness forward.
        y -= .035*side**3*exp(-((h-.046)/.077)**2)
        z = self.spine(y) + rz*signpow(sin(u),.87)*d
        z += .018*max(0.,sin(u))**3*exp(-((h+.094)/.086)**2)
        return V((rx*cos(u)*d,y,z))

    def block(self):
        a = self.a
        f = self.gown
        sy = self.sy
        r = self.y-sy
        self.profile = [
            (r-.033,.184,.124),(r+.047,.193,.14),(r+.124,.175,.123),
            (r+.166,.151,.112),(-.299,.118 if f else .148,.106),
            (-.262,.122 if f else .148,.104),(-.231,.128 if f else .15,.107),
            (-.192,.142 if f else .157,.114),(-.144,.158 if f else .174,.121),
            (-.11,.17 if f else .18,.125),(-.064,.184 if f else .199,.12),
            (-.017,.199 if f else .214,.110),(.023,.206 if f else .225,.10),
            (.06,.177 if f else .197,.088),(.072,.142,.078),(.084,.084,.065)]
        # 32 columns. Scyes span six columns and four rows = 20 edges per arm.
        self.rings = []
        for i,(h,w,d) in enumerate(self.profile):
            y = h+sy
            if i<4:
                weights = blend("hips","spine",(i-1)*.31)
            elif i<=8:
                weights = blend("spine","chest",(i-4)*.25)
            else:
                weights = {"chest":1}
            row = []
            for j in range(32):
                u = j*tau/32
                if 9<i<13 and min(j%16,16-j%16)<3:
                    row.append(None)
                    continue
                wt = weights
                if 10<=i<=14:
                    side = "L" if cos(u)>0 else "R"
                    wt = blend("chest","clavicle_"+side, .68*abs(cos(u))**4)
                row.append(self.vertex(self.body(h,w,d,u),wt))
            if i:
                skip = [k for k in range(32) if k%16 in (13,14,15,0,1,2)] if 9<i<=13 else []
                m = a.velvet
                if i==5 and f:
                    m=a.satin
                if f and i>=14:
                    m=a.skin
                self.stitch(self.rings[-1],row,m,3*y,(h-self.profile[i-1][0])*3,skip,3)
            self.rings.append(row)
        # Narrow, tilted neck, upper surface disappears into the mandible.
        cur = row
        for h,w,d,t in [(.09,.059,.058,.1),(.106,.053,.05,.33),(.159,.044,.044,.69),(.193,.056,.055,1)]:
            c = V((0,sy+h,self.sz+.021)).lerp(V((self.center.x,sy+h,self.center.z-.027)),t)
            row=self.ring([c+V((w*cos(tau*i/32),.003*sin(tau*i/16),d*sin(tau*i/32))) for i in range(32)],
                          blend("chest","neck",t*3) if t<.4 else blend("neck","head",2*(t-.53)))
            self.stitch(cur,row,a.skin if f or h>.09 else a.shirt)
            cur=row
        self.face(row,a.skin)
        # One shared row from front to back at the crotch.
        self.bridge=[]
        for i in range(1,8):
            t=i/8
            self.bridge.append(self.vertex((0,self.y-.033-.049*sin(pi*t),self.z+.124*cos(pi*t)),"hips"))
        self.trim()
        if f:
            self.drape()

    def drape(self):
        # A silk overskirt above the connected underdress. At a harp/cello
        # desk each bias panel falls to its own side of the soundboard.
        a=self.a
        split = self.harp or a.role=="stringist"
        if a.role=="stringist":
            # Recess the centre gore behind the cello. At the knee the fabric
            # stretches diagonally to the two side panels, then drops in folds.
            folds=[]
            for k in range(18):
                t=k/17
                front=[]
                for i in range(49):
                    u=(i-24)/24
                    x=u*(.252+.044*t)
                    h=.635-.534*t-.079*(1-t)*(1-u*u)
                    d=.013*sin(14*u+.72*t)+.007*sin(24*u-t)
                    z=-.208+.212*abs(u)**2+.132*t**2+d
                    front.append(V((x,h,z)))
                folds.append(front+[p-V((0,0,.003)) for p in front[::-1]])
            a.surface(folds,a.velvet,"hips")
        for side in ([-1,1] if split else [0]):
            z = self.z
            if self.tall:
                pattern = [(1.205,.148,.115,0,.12),(1.116,.174,.131,0,.17),
                           (.997,.21,.152,.008,.27),(.864,.229,.169,.011,.45),
                           (.702,.242,.191,.019,.61),(.51,.266,.22,.023,.76),
                           (.28,.311,.251,.026,.92),(.094,.34,.28,.03,1.)]
            else:
                width = .195 if split else .298
                pattern = [(.794,.129 if self.gown else .15,.106,.048,.01),
                           (.748,.153,.133,.048,.07),(.701,.19,.175,.074,.15),
                           (.666,.232,.294,.168,.26),(.641,.255,.332,.195,.31),
                           (.609,.274,.364,.202,.43),(.558,.262,.384,.202,.51),
                           (.499,.252,.392,.212,.62),(.431,.232,.331,.27,.67),
                           (.336,.213,.274,.301,.74),(.221,.208,.254,.315,.81),
                           (.137,.215,.27,.307,.94),(.068,width+.044,.291,.3,1.)]
            if split:
                reach = (self.pt((.184,.536,.342 if side>0 else -.19)).x if self.harp else side*.338)
            rows=[]
            for h,w,d,forward,drop in pattern:
                row=[]
                for k in range(84):
                    u=tau*k/84
                    ripple=(.017*sin(14*u+.84*sin(u*4+drop*4))+.011*sin(9*u-drop*1.67)
                            +.006*cos(27*u+drop))*(.22+drop)
                    lateral = signpow(cos(u),.78)
                    front = signpow(sin(u),.75)
                    height=h + (.006*sin(7*u+drop*2)+.005*sin(3*u))*(drop**2)
                    if split:
                        # A gathered train spilling from the outside of each knee.
                        opening = min(1.,drop*1.93)*(.94+.09*front)
                        center = reach*opening
                        width = w*(1.-(.27 if self.harp else .453)*opening)
                        center *= 1.-.56*max(0.,-front)**1.7
                        width *= 1.-.21*max(0.,-front)
                        if not self.harp:
                            center-=side*.06*drop*drop*max(0.,-lateral*side)
                        x=center+(width+ripple)*lateral
                    else:
                        width=w if self.tall else w*.88+min(.069,drop*.128)
                        x=(width+ripple)*lateral
                    depth=z+forward+(d+ripple)*front
                    if a.role=="stringist":
                        # Both halves originate at the waist. Draw each panel
                        # to its own side before easing around the lower bout.
                        pull=min(1.,max(0.,(depth+.18)/.16))
                        x+=side*pull*pull*(3.-2.*pull)*max(0.,.114-side*x)
                    row.append(self.world((x,height,depth)))
                rows.append(row)
            # Support the hem, including its contrasting rolled silk binding.
            rows.insert(-1,[p.lerp(q,.84) for p,q in zip(rows[-2],rows[-1])])
            rows.append([p+V((0,.005,-.002)) for p in rows[-1]])
            group=["spine",{"spine":.55,"hips":.45}]+["hips"]*(len(rows)-2)
            a.surface(rows,a.velvet,group)
            a.tube(a.satin,"hips",rows[-2]+[rows[-2][0]],.0038,5)

    def at(self,h,x,offset=.0):
        # Pattern positions sampled on the same chest, even at the cutaway.
        for p,q in zip(self.profile,self.profile[1:]):
            if h<=q[0]:
                break
        t = min(1.,max(0.,(h-p[0])/(q[0]-p[0])))
        w,d = [p[i]+t*(q[i]-p[i]) for i in (1,2)]
        u = np.arccos(max(-.997,min(.997,x/w)))
        v = self.body(h,w,d,u)
        v.z += offset
        return self.world(v)

    def trim(self):
        a = self.a
        def patch(m, rows, offset, side=1):
            # Turned-back edge with thickness, tapered ends and a raised roll.
            panels=[]
            for h,x,w in rows:
                panels.append([self.at(h,side*(x+t*w),offset+rise)
                    for t,rise in [(0,0),(.12,.004),(.50,.007),(.92,.006),(1,.003),(.99,-.004),(.01,-.005)]])
            a.surface(panels,m,["spine" if h<-.258 else "chest" for h,*rest in rows])
        if self.gown:
            # Draped boat-neck folded diagonally into a jewelled sash.
            for s in [-1,1]:
                patch(a.satin,[(.051,.094,.045),(.032,.084,.061),(.006,.048,.086),
                          (-.037,-.019,.097),(-.074,-.055,.092),(-.136,-.108,.085),
                          (-.206,-.109,.048),(-.251,-.109,.023)],.007+.005*s,s)
                for j in range(2):
                    rows=[(.042,.118),(.013,.094),(-.026,.05),(-.076,-.027),(-.141,-.088),(-.21,-.102)]
                    a.tube(a.velvet,"chest",[self.at(h-.009*j,s*(x+.012*j),.020 if s>0 else .01) for h,x in rows],
                           [.001,.002,.0028,.0028,.0019,.0002],6)
            for i in range(29):
                u=(i-14)/14
                p=self.at(.041+.022*u*u,.108*u,.007)
                a.oval(a.pearl,"chest",p,(.0037,)*3,6)
            p=self.at(-.282,-.043,.005)
            a.oval(a.gold,"spine",p,(.012,.013,.012),10)
            a.oval(a.pearl,"spine",p+self.world((0,0,.009))-self.world((0,0,0)),(.007,)*3,8)
            return
        # Starched bib, low waistcoat and sculpted satin peak lapels.
        patch(a.shirt,[(.075,-.048,.096),(.056,-.082,.164),(.017,-.101,.202),
                       (-.052,-.092,.184),(-.145,-.061,.122),(-.231,-.006,.012)],.005)
        for s in [-1,1]:
            patch(a.hide,[(-.108,.059,.046),(-.174,.024,.066),(-.206,0,.081),
                      (-.284,-.005,.058),(-.386,-.009,.05),(-.413,.004,.023)],.01,s)
            patch(a.satin,[(.069,.047,.044),(.047,.070,.049),(.010,.084,.052),
                      (-.012,.080,.024),(.004,.095,.056),(-.047,.075,.068),
                      (-.14,.042,.061),(-.235,.018,.046),(-.318,.0,.026),
                      (-.343,.004,.006)],.019,s)
            patch(a.shirt,[(.09,.013,.034),(.071,.006,.055),(.05,.023,.046),
                      (.014,.037,.039),(-.009,.04,.005)],.017,s)
            a.tube(a.ink,"chest",[self.at(.042,s*x,.030) for x in (0,.018,.042,.054)],
                   [.007,.011,.016,.014],12,1.27)
        a.oval(a.satin,"chest",self.at(.042,0,.037),(.014,.012,.012),12)
        for i in range(3):
            a.oval(a.ink,"chest",self.at(-.01-i*.052,0,.014),(.0045,)*3,8)
            a.oval(a.hide,"spine",self.at(-.295-i*.058,0,.02),(.007,)*3,8)
        if self.tall:
            # Two vented silk panels wrap the back of the waist, fall free
            # of the seat and taper to the hem. Roll the edge by 3 mm.
            for sign in [-1,1]:
                rows = []
                for h,rx,rz,z,split in [(1.267,.145,.094,.017,0),(1.211,.154,.108,.013,0),
                        (1.139,.17,.117,.009,0),(1.078,.185,.135,.006,0),
                        (1.012,.198,.149,.003,0),(.935,.206,.155,0,.006),
                        (.862,.213,.151,-.014,.012),(.741,.214,.141,-.052,.027),
                        (.64,.218,.135,-.067,.039),(.59,.219,.134,-.074,.045)]:
                    row=[]
                    for k in range(19):
                        t=k/18
                        u=split+(1.95-max(0.,1.148-h)*1.44)*t
                        w=.004*sin(u*12+h*4)+.003*cos(7*u-h*5)
                        y=h+max(0.,1.08-h)*.29*t**4
                        row.append(V((sign*(rx+w)*sin(u),y,self.z+z-(rz+w)*cos(u))))
                    rows.append(row+[v+V((0,0,.003)) for v in row[::-1]])
                a.surface(rows,a.velvet,["spine","spine",{"hips":.5,"spine":.5}]+["hips"]*7)
                a.oval(a.hide,"hips",rows[3][4],(.008,.008,.005),8)

    def leg(self,side,hip,knee,ankle):
        a = self.a
        sign = 1 if side=="L" else -1
        hip,knee,ankle = map(self.pt,(hip,knee,ankle))
        thigh,shin = "thigh_"+side,"shin_"+side
        row = [self.rings[0][(24+sign*j)%32] for j in range(17)]+self.bridge
        # Eight out of twenty-four edges form the inseam. Parameterize that
        # arc separately, distributing the extra circumference over the lap.
        def loop(c,rx,rz,bend,wt,depth,phase,mat,drag=0.):
            nonlocal row
            points = []
            for i in range(24):
                u=tau*(i-8)/24
                f = .72*cos(6*u+.7*sin(phase*2+u))+.28*sin(10*u+phase*.81)
                edge = max(0.,cos(phase*3+u+.3))**7
                q = 1+depth*(f-.48*edge)
                z = sin(u)*rz*q
                x = sign*rx*signpow(cos(u),.94)*q
                # Silk falls back from the knee in heavier asymmetric folds.
                back = max(0.,-sin(u))**1.8
                p = V(c)+V((x,z*sin(bend),z*cos(bend)-drag*back))
                if self.gown and not self.tall:
                    p.x+=sign*(.004*sin(phase+u*2)-drag*.32*back)
                points.append(p)
            band=self.ring(points,wt)
            self.stitch(row,band,mat,phase*.13,.14,repeat=1.9)
            row=band

        if self.tall:
            for k,t in enumerate([.16,.24,.33,.5,.72,.81,.9,.96,1.]):
                w=[.107,.101,.096,.093,.084,.081,.085,.08,.084][k]
                c=hip.lerp(knee,t)
                # Trousers are cut straight and pressed, with break at the shoe.
                wt=blend("hips",thigh,t*2.6) if t<.42 else blend(thigh,shin,(t-.82)*2.6)
                loop(c,w,w*1.14,0,wt,.025 if k<5 else .054,k,a.velvet)
        else:
            for k,t in enumerate([.19,.34,.52,.71,.85,.934,1.]):
                w=[.117,.118,.11,.1,.095,.092,.09][k]
                c=hip.lerp(knee,t)
                wt=blend("hips",thigh,t*2.1) if t<.49 else blend(thigh,shin,(t-.78)*1.7)
                curve=[1.04,1.45,1.55,1.55,1.42,1.29,1.09][k]
                if self.gown:
                    w-=.013
                loop(c,w,w*.96,curve,wt,.05 if self.gown else .021,k,a.velvet)
        if self.gown:
            for k,(t,w,d,drag) in enumerate([
                    (.035,.124,.125,.013),(.12,.128,.121,.084),(.26,.126,.116,.173),
                    (.49,.135,.118,.233),(.71,.149,.125,.248),(.87,.166,.139,.276),
                    (.935,.17,.14,.29),(.966,.17,.14,.286),(.97,.157,.131,.27)]):
                c=knee.lerp(ankle,t)
                if a.role=="flutist":
                    c.x=sign*(.109+.013*t)
                    w*=.68
                if self.harp:
                    c.y += (.093-ankle.y)*t
                if a.role=="stringist":
                    c.x+=.027*sign
                loop(c,w*.77,d*.75,.76*exp(-t*10),blend(thigh,shin,.47+t*2.8),
                     .092+.067*t,k*.67+5,a.velvet,drag*.68)
        else:
            for k,(t,w) in enumerate([(.07,.079),(.14,.081),(.21,.077),(.4,.078),
                                      (.68,.074),(.82,.073),(.888,.078),(.927,.068),
                                      (.965,.081),(1.01,.079),(1.05,.079),(1.06,.073)]):
                loop(knee.lerp(ankle,t),w,w*1.076,.72*exp(-t*12) if not self.tall else 0.,
                     blend(thigh,shin,.53+t*2.8),.118 if k>4 else .065,k+7,a.velvet)
        self.face(row,a.velvet)

    def arm(self,side,shoulder,elbow,wrist,palm,digits):
        """Grow an articulated sleeve, an inset cuff and the hand as one surface."""
        a=self.a
        shoulder,elbow,wrist,palm = map(self.pt,(shoulder,elbow,wrist,palm))
        sign = 1 if side=="L" else -1
        upper,lower,hand = "upper_"+side,"lower_"+side,"hand_"+side
        def edge(j,i):
            return self.rings[j][(i if sign>0 else 16-i)%32]
        # Start in the posterior axilla and proceed across the underarm,
        # upwards along the front seam, and back over the shoulder.
        row = ([edge(9,i) for i in range(-3,3)]+[edge(j,3) for j in range(9,13)]
              +[edge(13,i) for i in range(3,-3,-1)]+[edge(j,-3) for j in range(13,9,-1)])
        n = len(row)
        uaxis=V((0,0,1))
        vaxis=V((0,1,0))
        arm = (elbow-shoulder).normalized()
        fore = (wrist-elbow).normalized()
        # Parallel transport keeps all quads untwisted under forearm pronation.
        axis=V((sign,0,0))
        def circle(c,w,h,axis_next,wt,mat,phase,fold=0.,cap=False):
            nonlocal row,uaxis,vaxis,axis
            axis_next=axis_next.normalized()
            q=axis.rotation_difference(axis_next)
            uaxis=q@uaxis
            vaxis=q@vaxis
            axis=axis_next
            pts=[]
            for k in range(n):
                t=tau*(k-8)/n
                d=1+.016*sin(5*t+phase*.23)+fold*(.58*sin(4*t+phase*1.2)+.42*cos(2*t-phase))
                # Ridges spiral around the compressed inner elbow, becoming
                # shallow diagonal pulls along the forearm.
                bias = sin(t*2+.27*phase)
                d += fold*(.57*cos(2.85*phase+1.33*bias)+.25*sin(phase+t*3))
                p=c+d*(w*cos(t)*uaxis+h*sin(t)*vaxis)+axis_next*(.047*fold*bias)
                if cap:
                    # Round the sleeve head over the shoulder, not around it.
                    p.x+=sign*.011*max(0.,sin(t))
                    p.y+=-.011*max(0.,sin(t))
                pts.append(p)
            ring = self.ring(pts,wt)
            self.stitch(row,ring,mat,phase*.103,.104,repeat=1.15)
            row=ring
        width = .89 if self.gown else .984
        for k,(t,w,f) in enumerate([(.048,.073,0.),(.134,.074,.013),(.253,.069,.039),(.44,.068,.028),
                       (.64,.063,.069),(.76,.061,.115),(.816,.067,.123),(.868,.054,.155),
                       (.91,.063,.097),(.953,.056,.082),(1.,.058,.037)]):
            c=shoulder.lerp(elbow,t)
            # Round over the cap and the elbow on a short Bezier fillet.
            if k<3:
                c+=V((sign*.005,0,0))*(1-k*.28)
                c.y-=[.023,.018,.006][k]
                wt=blend("clavicle_"+side,upper,[.32,.65,.91][k])
                direction=V((sign,0,0)).lerp(arm,[.32,.72,.98][k])
            else:
                b=max(0.,(t-.81)/.38)
                wt=blend(upper,lower,b)
                direction=arm.lerp(fore,b)
                c+=(fore-arm)*.016*(b*2)**2
            circle(c,width*w,w*width*.966,direction,wt,a.velvet,k,f,k<2)
        for j,(t,w,f) in enumerate([(.063,.057,.046),(.119,.064,.132),(.19,.054,.136),(.25,.059,.107),
                       (.37,.054,.049),(.55,.05,.027),(.72,.045,.024),(.825,.044,.017),
                       (.855,.045,.015),(.877,.044,0.),(.881,.038,0.),(.925,.037,0.),(.931,.028,0.)]):
            b=min(1.,.5+t*2.63)
            c=elbow.lerp(wrist,t)+(fore-arm)*.015*(2-2*b)**2
            cloth= a.velvet if j<8 else (a.satin if self.gown or j<10 else a.shirt)
            circle(c,w*width,w*width*.95,arm.lerp(fore,b),blend(upper,lower,b),cloth,j+11,f)
        # Three working cuff buttons set into the outer sleeve.
        for j in range(3):
            p=elbow.lerp(wrist,.676+j*.069)
            axis_out=V((sign,0,0))
            outward=axis_out-fore*axis_out.dot(fore)
            a.oval(a.pearl if self.gown else a.hide,lower,self.world(p+outward.normalized()*.045*width),
                   (.0046,)*3,8)
        fingers=[self.pt(p) for p in digits]
        spread=(fingers[0]-fingers[3]).normalized()
        lead=(palm-wrist).normalized()
        for j,t in enumerate([-.12,0.,.21,.47,.77,1.,1.096]):
            middle=wrist.lerp(palm,t)
            orientation=fore.lerp(lead,[.1,.42,.67,.92,1.,1.,1.][j]).normalized()
            uaxis=axis.rotation_difference(orientation)@uaxis
            vaxis=axis.rotation_difference(orientation)@vaxis
            axis=orientation
            k=max(0.,min(1.,t*1.65))
            pts=[]
            for i in range(n):
                t0=tau*(i-8)/n
                delta=cos(t0)*uaxis+sin(t0)*vaxis
                # Oval metacarpal section. The knuckles dictate palm width.
                radius=[.025,.023,.024,.025,.024,.022,.013][j]
                h=delta*radius+spread*spread.dot(delta)*k*.016
                pts.append(middle+h)
            ring=self.ring(pts,blend(lower,hand,.45+t*1.73))
            self.stitch(row,ring,a.skin)
            row=ring
        self.face(row,a.skin)

    def finish(self):
        obj = make_mesh("Cut",self.verts,self.faces,self.ids,self.weights,self.a.mats,self.uv)
        bpy.context.view_layer.objects.active = obj
        mod = obj.modifiers.new("Continuous tailoring","SUBSURF")
        mod.levels=1
        mod.subdivision_type="CATMULL_CLARK"
        mod.uv_smooth="PRESERVE_BOUNDARIES"
        bpy.ops.object.modifier_apply(modifier=mod.name)
        return obj
