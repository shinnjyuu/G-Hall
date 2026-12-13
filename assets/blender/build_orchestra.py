"""Acoustic origins are at the suspension rail's sounding area, bridge and flute keys.
Blender --background --factory-startup --python-exit-code 1 --python assets/blender/build_orchestra.py
"""
import sys
from math import cos, sin, pi
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_assets as g
from build_assets import box, ball, rod, turned, tube

OUT = Path("D:/dev/ghall-desktop/orchestra")
OUT.mkdir(parents=True, exist_ok=True)
g.OUT = OUT


def start(height):
    g.begin()
    g.palette()
    g.mat("Walnut", "69382a", rough=.57)
    g.mat("Spruce", "ab5429", rough=.52)
    g.mat("Gilt", "cca367", .76, .46)
    g.mat("Bronze", "ac754b", .79, .49)
    g.mat("Silver", "dcdedb", .85, .39)
    g.mat("Ebony", "202129", .09, .71)
    g.mat("Iron", "56555e", .61, .55)
    g.mat("Felt", "4c1822", 0, .94)
    g.mat("Vellum", "cdb992", 0, .78)
    g.section = "Instrument"
    g.matrix = Matrix.Translation((0, -height, 0))


def bells():
    start(1.45)
    # A low stepped plinth carries the uprights, foot lever and damper cradle.
    box("Walnut", 0,.101,0, 1.43,.17,.68,.018)
    for h in (.026,.175):
        box("Bronze", 0,h,0, 1.45,.035,.69,.006)
    for side in (-1,1):
        x = side * .644
        for z in (-.246,.246):
            turned("Ebony",(x,0,z),[(0,.055),(.026,.06),(.05,.04)])
            rod("Bronze",(x,.22,z),(x,.62,0),.017)
        box("Ebony",x,.223,0,.119,.067,.62,.01)
        turned("Bronze",(x,.24,0),[(0,.059),(.048,.063),(.08,.039),
               (1.96,.034),(2,.055),(2.07,.054),(2.09,.04)],20)
        for y in (.33,.78,2.19,2.32):
            turned("Gilt",(x,y,0),[(0,.041),(.008,.048),(.018,.04)])
        ball("Gilt",x,2.36,0,.047,16,1.25)
    box("Walnut",0,2.285,0,1.36,.091,.28,.009)
    box("Gilt",0,2.307,.14,1.315,.006,.005)
    for z in (-.166,.166):
        box("Ebony",0,1.025,z,1.28,.052,.066,.006)
        box("Felt",0,1.025,.128*(1 if z>0 else -1),1.19,.052,.018)
    for row, offsets in enumerate((range(10), (.5,1.5,3.5,4.5,5.5,7.5,8.5))):
        y, z = 2.124+row*.092, .074-row*.149
        for i in offsets:
            x = (i-4.5)*.121
            r = .048-.001*i
            length = 1.766-.074*i
            # An open bore, visible return lip and two fine turned bands at the strike cap.
            turned("Gilt" if row else "Bronze",(x,y,z),
                   [(-.06,r-.003),(-length,r-.003),(-length,r),(-.031,r),
                    (-.028,r+.002),(-.009,r+.002),(0,r-.003)],24)
            for dy in (.014,.045,.054,length-.013):
                rod("Gilt",(x,y-dy,z),(x,y-dy+.004,z),r+.0023,n=24)
            for s in (-1,1):
                rod("Ebony",(x+s*r,y-.09,z),(x+s*.054,2.25,z),.0022,n=6)
                ball("Gilt",x+s*.053,2.238,z,.008)
    for x in (-.59,.59):
        rod("Iron",(x,.24,.18),(x,1.025,.18),.009)
        rod("Bronze",(x,.225,.205),(0,.22,.258),.01)
    box("Gilt",0,.216,.277,.092,.021,.14,.007)
    for i in range(7):
        box("Ebony",0,.228,.244+i*.013,.073,.002,.003)
    g.section = "Parked"
    # Pair of rawhide mallets on the upper cradle.
    for s in (-1,1):
        rod("Walnut",(s*.33,1.049,.198),(s*.094,1.045,.224),.011,.009)
        rod("Gilt",(s*.094,1.045,.224),(s*.086,1.045,.224),.012)
        rod("Vellum",(s*.081,1.019,.224),(s*.081,1.073,.224),.021)
    g.finish("tubular_bells_v1", 32000)


def stand(height, radius):
    for i in range(3):
        a = i*2*pi/3+.45
        p = (radius*cos(a),.023,radius*sin(a))
        rod("Ebony",(0,.194,0),p,.012)
        rod("Iron",(0,.094,0),(p[0]*.52,.106,p[2]*.52),.004)
        ball("Ebony",*p,.022,stretch=.94)
    turned("Iron",(0,.044,0),[(0,.017),(.147,.017),(.152,.023),(.176,.023),
           (.183,.014),(.59*height,.014),(.59*height,.01),(height-.044,.01)])
    for y in (.21,.59*height+.044):
        rod("Ebony",(0,y-.014,0),(0,y+.014,0),.024)
        rod("Silver",(0,y,0),(.033,y,0),.004)
        box("Ebony",.036,y,0,.014,.012,.033,.004)


def cello():
    start(.8)
    g.section = "Parked"
    stand(.88,.275)
    g.section = "Instrument"
    # Shape half-bouts with a nonuniform spline. Both plates arch smoothly
    # across the ribs. Keep UVs continuous over each plate for the spruce grain.
    profile = [(.24,.005),(.251,.086),(.282,.161),(.346,.21),(.459,.219),
               (.535,.197),(.576,.157),(.596,.161),(.613,.134),(.654,.117),
               (.689,.118),(.724,.136),(.746,.154),(.758,.142),(.823,.166),
               (.902,.158),(.969,.101),(.997,.058),(1.006,.008)]
    outline = []
    for i in range(len(profile)-1):
        a,b,c,d = [Vector(profile[min(max(j,0),len(profile)-1)]) for j in range(i-1,i+3)]
        for k in range(4):
            t = k/4
            outline.append(.5*(2*b+(c-a)*t+(2*a-5*b+4*c-d)*t*t+(3*b-3*c+d-a)*t**3))
    outline.append(Vector(profile[-1]))
    for side in (1,-1):
        points, faces = [], []
        for y,w in outline:
            arch = sin(pi*(y-.24)/.766)
            for j in range(-8,9):
                points.append((j*w/8,y,.095+side*(.062+.033*arch*(1-(j/8)**2))))
        for i in range(len(outline)-1):
            for k in range(i*17,i*17+16):
                f = (k,k+1,k+18,k+17)
                faces.append(f if side==1 else f[::-1])
        uv = [[(points[k][1]/1.25,points[k][0]/.61) for k in f] for f in faces]
        g.batch("Spruce" if side==1 else "Walnut").add(points,faces,True,uv)
        tube("Walnut",[(w*side,y,.157) for y,w in outline],.005)
        tube("Ebony",[(w*side*.942,y,.158+.004*sin(pi*(y-.24)/.766)) for y,w in outline],.0014)
    loop = [(w,y) for y,w in outline]+[(-w,y) for y,w in reversed(outline)]
    n = len(loop)
    g.batch("Walnut").add([(w,y,z) for z in (.033,.157) for w,y in loop],
                          [(k,(k+1)%n,(k+1)%n+n,k+n) for k in range(n)],True)
    for s in (-1,1):
        # C-bout sound holes, notches, eyes and a shaped bridge.
        hole = [(.089,.526),(.098,.533),(.086,.545),(.077,.567),(.068,.631),(.058,.664),(.047,.671)]
        tube("Ebony",[(s*x,y,.185) for x,y in hole],.0042)
        for x,y in (hole[0],hole[-1]):
            ball("Ebony",s*x,y,.185,.008)
        box("Ebony",s*.074,.598,.182,.017,.002,.005)
        box("Vellum",s*.034,.609,.205,.012,.008,.044,.002)
        rod("Vellum",(s*.035,.609,.203),(s*.018,.609,.231),.006)
        g.section = "Parked"
        tube("Ebony",[(0,.34,0),(s*.206,.309,.066),(s*.2,.312,.19),(s*.183,.36,.202)],.013)
        g.section = "Instrument"
    box("Vellum",0,.609,.234,.086,.007,.017,.002)
    rod("Walnut",(0,.9,.13),(0,1.401,.139),.037,.026,n=18)
    rod("Ebony",(0,.657,.204),(0,1.367,.16),.043,.021,n=18,oval=.27)
    rod("Ebony",(0,.258,.169),(0,.477,.209),.017,.041,oval=.33)
    g.section = "Endpin"
    rod("Silver",(0,.019,.095),(0,.252,.095),.006)
    ball("Ebony",0,.018,.095,.018)
    g.section = "Instrument"
    rod("Ebony",(0,.246,.095),(0,.28,.095),.023)
    for i in range(4):
        x = (i-1.5)*.016
        s = (-1)**i
        y = 1.352+.032*i
        tube("Silver",[(x,.455,.224),(x,.61,.244),(x*.56,1.344,.17),(s*.024,y,.141)],.00078)
        ball("Gilt",x,.452,.224,.006)
        rod("Ebony",(-s*.033,y,.136),(s*.056,y,.136),.006)
        ball("Ebony",s*.061,y,.136,.015,stretch=.68)
    box("Walnut",0,1.408,.128,.049,.134,.052,.009)
    for s in (-1,1):
        tube("Walnut",[(s*.023,1.50+(.045-i*.00091)*cos(i*.295),.14+(.045-i*.00091)*sin(i*.295))
                       for i in range(44)],.012,10)
    g.section = "Parked"
    # Bow with a cambered stick, frog, screw and tensioned hair, clipped on the stand.
    rod("Iron",(0,.64,0),(.288,.64,0),.009)
    tube("Walnut",[(.28+.014*sin(i*pi/22),.341+i*.032,.018) for i in range(23)],.005)
    rod("Vellum",(.309,.433,.02),(.309,1.047,.02),.0025)
    box("Ebony",.295,.418,.02,.037,.059,.015,.004)
    box("Walnut",.295,1.045,.02,.034,.012,.01,.002)
    rod("Silver",(.28,.347,.018),(.28,.38,.018),.007)
    g.finish("concert_cello_v1", 20000)


def flute():
    start(1.29)
    g.section = "Lectern"
    stand(1.13,.317)
    box("Ebony",0,1.079,0,.55,.335,.018,.006,tilt=-.16)
    box("Ebony",0,.913,.046,.55,.016,.08,.004)
    for s in (-1,1):
        x = s*.121
        box("Vellum",x,1.07,.017,.237,.298,.005,.001,tilt=-.16)
        for j in range(6):
            y = 1.178-j*.041
            for k in range(5):
                yy = y-k*.0034
                box("Iron",x,yy,.022+(1.07-yy)*.161,.2,.00055,.0007)
            for i in range(12):
                yy = y-.008+.009*sin(i*.85+j*1.7)*s
                box("Ebony",x-.098+i*.017,yy,.023+(1.07-yy)*.161,.005,.004,.001)
        g.section = "Parked"
        tube("Iron",[(s*.196,1.21,-.02),(s*.196,1.305,-.02),(s*.196,1.305,.04),
                     (s*.196,1.274,.067),(s*.196,1.274,.088),(s*.196,1.299,.098)],.0045)
        g.section = "Lectern"
    g.section = "Flute"
    axis = (1,0,0)
    turned("Silver",(0,1.29,.077),[(-.34,.013),(-.332,.013),(-.329,.0096),(-.15,.0098),
           (.332,.0104),(.334,.012),(.338,.012),(.338,.0089),(.268,.0089)],32,axis)
    for x in (-.338,-.325,-.161,-.152,.198,.209,.329):
        rod("Gilt",(x,1.29,.077),(x+.0023,1.29,.077),.0125,n=24)
    box("Silver",-.267,1.3,.081,.037,.006,.021,.002)
    ball("Ebony",-.267,1.303,.082,.006,16,.25)
    for z in (.07,.082):
        rod("Silver",(-.147,1.309,z),(.298,1.309,z),.0017)
    for i in range(17):
        x = -.136+i*.0261
        rod("Silver",(x,1.29,.082),(x,1.296,.09),.0082)
        rod("Iron",(x,1.296,.09),(x,1.296,.092),.008)
        turned("Silver",(x,1.296,.092),[(0,.009),(.002,.009),(.003,.007),(.003,.004),(.002,.003)],16,(0,0,1))
        tube("Silver",[(x-.009,1.31,.071),(x-.007,1.31,.089),(x,1.296,.095)],.0017)
        rod("Silver",(x,1.296,.078),(x,1.311,.078),.002)
        if i in (1,5,7,11,13,16):
            rod("Silver",(x,1.307,.082),(x+.021,1.319,.082),.0018)
            ball("Silver",x+.021,1.319,.082,.005,stretch=.53)
    g.finish("concert_flute_v1", 24000)


def place(name, height, offset=0, azimuth=0):
    bpy.ops.import_scene.gltf(filepath=str(OUT / (name + ".glb")))
    transform = Matrix.Translation((offset,0,height)) @ Matrix.Rotation(azimuth,4,'Z')
    for obj in bpy.context.selected_objects:
        if not obj.parent:
            obj.matrix_world = transform @ obj.matrix_world


def photograph(name, eye, target, cover=False):
    # Preview only. No venue scenes or Cycles lightmaps are accessed.
    scene = bpy.context.scene
    scene.render.engine = 'CYCLES'
    scene.cycles.samples = 10 if cover else 5
    scene.cycles.use_denoising = True
    scene.render.threads_mode = 'FIXED'
    scene.render.threads = 5
    scene.world = bpy.data.worlds.new("Twilight")
    scene.world.node_tree.nodes.get("Background").inputs[0].default_value = (.008,.015,.037,1)
    bpy.ops.mesh.primitive_plane_add(size=60)
    bpy.context.object.data.materials.append(bpy.data.materials.new("Charcoal"))
    surface = bpy.context.object.active_material.node_tree.nodes.get("Principled BSDF")
    surface.inputs["Base Color"].default_value = (.008,.011,.018,1)
    surface.inputs["Roughness"].default_value = .69
    scene.view_settings.look = "AgX - Medium High Contrast"
    for pos,rgb,watts,width in [((-2,-2,3.7),(1,.66,.4),270,2.2),
                                ((2,1,2.4),(.49,.69,1),440,1.2),
                                ((1,-3,1.65),(1,.87,.7),110,1.2)]:
        bpy.ops.object.light_add(type="AREA",location=pos)
        light = bpy.context.object
        light.data.energy, light.data.color = watts, rgb
        light.data.shape = "RECTANGLE"
        light.data.size, light.data.size_y = width*.45, width*2
        if cover:
            light.data.size *= .24
            light.data.energy *= .95 if pos[1] == 1 else .67
            if pos[0] == -2:
                light.data.color = (.26,.49,1)
            if pos[1] == -3:
                light.data.color = (1,.5,.19)
        light.rotation_euler = (Vector(target)-light.location).to_track_quat('-Z','Y').to_euler()
    if cover:
        bpy.ops.object.light_add(type="AREA", location=(-1.7,.41,1.7))
        rim = bpy.context.object
        rim.data.color = (1,.43,.12)
        rim.data.energy = 98
        rim.data.shape = "RECTANGLE"
        rim.data.size, rim.data.size_y = .2, 1.9
        rim.rotation_euler = (Vector((0,0,1.25))-rim.location).to_track_quat('-Z','Y').to_euler()
        scene.view_settings.exposure = .69
    bpy.ops.object.camera_add(location=eye)
    scene.camera = bpy.context.object
    scene.camera.rotation_euler = (Vector(target)-Vector(eye)).to_track_quat('-Z','Y').to_euler()
    scene.camera.data.lens = 55 if cover else 51
    if cover:
        scene.camera.rotation_euler.rotate_axis('Z',.10)
        scene.camera.data.dof.use_dof = True
        scene.camera.data.dof.focus_distance = (Vector((-.73,-.165,1.02))-Vector(eye)).length
        scene.camera.data.dof.aperture_fstop = 2.2
    scene.render.resolution_x,scene.render.resolution_y = (1280,720) if cover else (640,360)
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = 'JPEG'
    scene.render.image_settings.quality = 91
    scene.render.filepath = str(OUT / (name+".jpg"))
    bpy.ops.render.render(write_still=True)


if __name__ == "__main__":
    if not bpy.app.background:
        raise RuntimeError("Run in background only")
    for maker, name, h, eye, y in [
            (bells, "tubular_bells_v1",1.45,(1.67,-6.72,2.18),1.23),
            (cello, "concert_cello_v1",.80,(1.04,-4.34,1.21),.79),
            (flute, "concert_flute_v1",1.29,(.72,-1.86,1.505),1.128)]:
        maker()
        g.begin()
        place(name,h)
        photograph(name,eye,(0,0,y))
    g.begin()
    place("tubular_bells_v1",1.45,.19,-.45)
    place("concert_cello_v1",.8,-.73,.3)
    photograph("abyssal_chimes",(-1.63,-2.63,1.44),(-.26,0,1.11),True)
