"""G-Hall desktop negative. Run with Blender --background --python ... -- [options]."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import sys
import time

import bpy
import numpy as np
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
from cycles_mesh import FINISHES, ROOT, SOURCE, Model, linear
from cycles_atlas import layout

WORK = Path(r'D:\dev\tmp\ghall-cycles')
CACHE = Path(r'D:\dev\ghall-desktop\cycles')
ROOMS = {'hall':'golden_hall_v1', 'studio':'pro_studio_v1'}
# Scene-linear fixture radiance. White balance is set at the sources.
EMIT = {'Lamp':13.,'Crystal':.18,'Gut':.09,'LCD':1.15,'Amber':3.7,'Ice':2.1,
        'Ivory':2.6,'Blue':.74,'Alert':1.35,'Screen':.14,'Track':.72}
CAMERAS = {'hall':((0,2.22,-.15),(0,5.52,-15.7),59),
           'studio':((0,1.64,2.91),(0,1.425,-1.48),40)}
TO_BLENDER = np.array([[1,0,0],[0,0,1],[0,-1,0]],'f')


def log(*args):
    print('GHALL', *args, flush=True)


def setup(backend):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    prefs = bpy.context.preferences.addons['cycles'].preferences
    prefs.compute_device_type = backend
    prefs.get_devices_for_type(backend)
    for device in prefs.devices:
        device.use = device.type == backend and 'RTX 4060' in device.name
    selected = [d.name for d in prefs.devices if d.use]
    if not selected:
        raise RuntimeError(f'No RTX 4060 {backend} device. CPU fallback disabled.')
    scene.render.engine = 'CYCLES'
    scene.cycles.device = 'GPU'
    log('device', scene.cycles.device, backend, selected)
    scene.cycles.seed = 903
    scene.cycles.max_bounces = 7
    scene.cycles.diffuse_bounces = 4
    scene.cycles.glossy_bounces = 3
    scene.cycles.sample_clamp_indirect = 4.
    scene.cycles.use_denoising = True
    scene.cycles.denoising_use_gpu = True
    scene.cycles.denoiser = 'OPENIMAGEDENOISE'
    scene.cycles.use_light_tree = True
    scene.render.resolution_percentage = 100
    scene.view_settings.view_transform = 'AgX'
    scene.view_settings.look = 'AgX - Medium High Contrast'
    scene.world = bpy.data.worlds.new('Black stage')
    scene.world.color = (0,0,0)
    return scene


def xyz(v):
    return Vector((v[0],-v[2],v[1]))


def place(data):
    obj = bpy.data.objects.new(data.name, data)
    bpy.context.collection.objects.link(obj)
    return obj


def fixture(pos, power, color, size, aim=None, beam=0, key=False):
    kind = ('SPOT' if beam else 'AREA') if aim is not None else 'POINT'
    light = bpy.data.lights.new('Live Key' if key else 'Practical',kind)
    light.energy = power
    light.color = color
    obj = place(light)
    obj.location = xyz(pos)
    if kind == 'AREA':
        light.shape = 'DISK'
        light.size = size
    else:
        light.shadow_soft_size = size
    if aim is not None:
        obj.rotation_euler = (xyz(aim) - obj.location).to_track_quat('-Z','Y').to_euler()
    if beam:
        light.spot_size = math.radians(beam)
        light.spot_blend = .75
    return obj


def rig(scene, room):
    pos, aim, vfov = CAMERAS[room]
    cam = place(bpy.data.cameras.new('35 mm gate'))
    cam.location = xyz(pos)
    cam.rotation_euler = (xyz(aim) - cam.location).to_track_quat('-Z','Y').to_euler()
    cam.data.sensor_fit = 'VERTICAL'
    cam.data.sensor_height = 24.
    cam.data.lens = 12 / math.tan(math.radians(vfov*.5))
    cam.data.clip_start = .035
    scene.camera = cam
    cool, warm, white = (.63,.78,1.), (1.,.695,.438), (1.,.892,.736)
    if room == 'studio':
        for x in (-2.11,-.73,.73,2.11):
            edge = abs(x)>1.
            fixture((x,3.135,-2.81),78 if edge else 104,warm,.063,
                    (x,1.88,-3.48 if edge else -3.91),74)
        fixture((-.94,3.115,.66),36,white,1.23,(0,.82,-.34))
        fixture((1.9,3.13,.67),22,warm,.54,(2.8,1.12,-.6))
        fixture((-2.15,3.13,.67),19,warm,.45,(-2.72,1.15,-.14))
        fixture((-1.62,2.37,2.84),28,cool,1.6,(.43,.86,-1.07))
        fixture((1.75,2.47,1.71),18,cool,1.6,(-1.4,1.53,-2.5))
        fixture((.75,3.13,2.87),24,white,.54,(1.81,1.2,1.68))
        return fixture((.75,3.13,2.87),29,white,.085,(1.81,1.2,1.68),86,True)
    for side in (-1,1):
        for y in (2.333,6.333,10.333,14.333):
            for bay in range(10):
                fixture((side*8.83,y,-11.55+3.51*bay),11,warm,.18)
        fixture((side*4,3.25,-18.25),245,(.93,.935,1.),2.55,(side*3,8.6,-23.3))
        fixture((side*6.9,12.7,-16.4),475,cool,3.,(side*2,1.,-14.9))
        fixture((side*6.2,12.4,3.0),530,cool,3.2,(side*8.7,7.1,2.))
    for z in (-9,2,13):
        fixture((0,11,z),1140,white,1.18)
        fixture((0,14.5,z),640,warm,3.6,(0,17.7,z))
    fixture((1,8,-15.7),380,white,3.6,(0,.65,-15.2))
    fixture((3.6,6.45,-17.94),2550,white,.23,(0,1.8,-15.2),37)
    return fixture((-3.15,9.645,-12.7),3900,white,.22,(0,1.845,-15.2),35,True)


class Materials:
    def __init__(self, model):
        self.model = model
        self.images = {}
        self.cache = {}

    def image(self, index):
        source = self.model.doc['textures'][index]['source']
        if source not in self.images:
            spec = self.model.doc['images'][source]
            path = WORK / (self.model.ident + '_' + spec['name'] + '.jpg')
            path.write_bytes(self.model.view(spec['bufferView']))
            im = bpy.data.images.load(str(path))
            if spec['name'].endswith(('_normal','_orm')):
                im.colorspace_settings.name = 'Non-Color'
            self.images[source] = im
        return self.images[source]

    def make(self, part, baking):
        name = part.key + '_' + part.finish
        if name in self.cache:
            return self.cache[name]
        src = part.material
        pbr = src['pbrMetallicRoughness']
        spec = FINISHES[part.finish]
        mat = bpy.data.materials.new(name)
        self.cache[name] = mat
        nodes, link = mat.node_tree.nodes, mat.node_tree.links.new
        bsdf = nodes.get('Principled BSDF')
        inp = bsdf.inputs
        base = np.array(pbr.get('baseColorFactor',[1]*4)[:3]) * spec.get('tint',[1]*3)
        if 'color' in spec:
            base = linear(spec['color'])
        uv = nodes.new('ShaderNodeUVMap')
        uv.uv_map = 'Surface'

        def texture(slot):
            tex = nodes.new('ShaderNodeTexImage')
            tex.image = self.image(slot['index'])
            link(uv.outputs[0],tex.inputs[0])
            return tex.outputs[0]

        if 'baseColorTexture' in pbr:
            tint = nodes.new('ShaderNodeMixRGB')
            tint.blend_type = 'MULTIPLY'
            tint.inputs[0].default_value = 1
            tint.inputs[1].default_value = (*base,1)
            link(texture(pbr['baseColorTexture']),tint.inputs[2])
            link(tint.outputs[0],inp['Base Color'])
        else:
            inp['Base Color'].default_value = (*base,1)
        inp['Metallic'].default_value = spec.get('metal',pbr.get('metallicFactor',1))
        inp['Specular IOR Level'].default_value = spec['spec']
        inp['Coat Weight'].default_value = spec.get('coat',0.)
        inp['Coat Roughness'].default_value = .39
        lo,hi = spec['rough']
        inp['Roughness'].default_value = (lo+hi)*.5
        if 'metallicRoughnessTexture' in pbr:
            separate = nodes.new('ShaderNodeSeparateColor')
            link(texture(pbr['metallicRoughnessTexture']),separate.inputs[0])
            adjust = nodes.new('ShaderNodeMapRange')
            for i,v in enumerate((.53,1.,lo,hi),1):
                adjust.inputs[i].default_value = v
            link(separate.outputs[1],adjust.inputs[0])
            link(adjust.outputs[0],inp['Roughness'])
        if 'normalTexture' in src and not baking:
            normal = nodes.new('ShaderNodeNormalMap')
            normal.uv_map = 'Surface'
            normal.inputs['Strength'].default_value = src['normalTexture']['scale']*.65
            link(texture(src['normalTexture']),normal.inputs['Color'])
            link(normal.outputs[0],inp['Normal'])
        if part.key in EMIT:
            hue = src.get('emissiveFactor',[1,1,1])
            inp['Emission Color'].default_value = (*hue,1)
            inp['Emission Strength'].default_value = EMIT[part.key]
            if 'emissiveTexture' in src:
                link(texture(src['emissiveTexture']),inp['Emission Color'])
        if part.key=='Glass':
            inp['Alpha'].default_value=.14
        return mat


def build_mesh(model, parts, materials, baking=False):
    # One evaluated object per atlas keeps Cycles from recompiling every chair.
    points, normals, triangles, indices, uv, charts = [],[],[],[],[],[]
    used = []
    first = 0
    for part in parts:
        pts = part.vectors('POSITION')
        points.append(pts @ TO_BLENDER)
        normals.append(part.vectors('NORMAL') @ TO_BLENDER)
        faces = part.triangles()
        triangles.append(faces+first)
        first += len(pts)
        mat = materials.make(part,baking)
        if mat not in used:
            used.append(mat)
        indices.append(np.full(len(faces),used.index(mat),dtype='i'))
        uv0 = part.attr.get('TEXCOORD_0')
        uv.append(np.tile(uv0[part.faces].reshape(-1,2),(part.count,1))
                  if uv0 is not None else np.zeros((faces.size,2),'f'))
        if part.uv2 is not None:
            charts.append((part.uv2[None,:,:,:]+part.offsets[:,None,None,:]).reshape(-1,2))
    mesh = bpy.data.meshes.new(model.ident)
    mesh.vertices.add(first)
    mesh.vertices.foreach_set('co',np.concatenate(points).ravel())
    faces = np.concatenate(triangles)
    mesh.loops.add(faces.size)
    mesh.loops.foreach_set('vertex_index',faces.ravel())
    mesh.polygons.add(len(faces))
    mesh.polygons.foreach_set('loop_start',np.arange(0,faces.size,3,dtype='i'))
    mesh.update()
    for m in used:
        mesh.materials.append(m)
    mesh.polygons.foreach_set('material_index',np.concatenate(indices))
    mesh.polygons.foreach_set('use_smooth',np.ones(len(faces),dtype=bool))
    mesh.normals_split_custom_set_from_vertices(np.concatenate(normals))
    for name, data in [('Surface',uv),('Lightmap',charts)]:
        if not data:
            continue
        layer = mesh.uv_layers.new(name=name,do_init=False)
        coords = np.concatenate(data)
        coords[:,1] = 1 - coords[:,1]
        layer.data.foreach_set('uv',coords.ravel())
        mesh.uv_layers.active = layer
        layer.active_render = True
    mesh.update()
    return place(mesh)


def proof_materials(obj, ident):
    """Reload exported UV2 + EXR and render a round-trip proof, not a viewport capture."""
    atlas = bpy.data.images.load(str(CACHE/(ident+'_light.exr')))
    atlas.colorspace_settings.name = 'Non-Color'
    for mat in obj.data.materials:
        if mat.name.startswith('Glass'):
            continue
        nodes, link = mat.node_tree.nodes,mat.node_tree.links.new
        mat.cycles.emission_sampling = 'NONE'
        shader = nodes.get('Principled BSDF')
        coords = nodes.new('ShaderNodeUVMap')
        coords.uv_map = 'Lightmap'
        tex = nodes.new('ShaderNodeTexImage')
        tex.image = atlas
        tex.extension = 'EXTEND'
        link(coords.outputs[0],tex.inputs[0])
        product = nodes.new('ShaderNodeMixRGB')
        product.blend_type = 'MULTIPLY'
        product.inputs[0].default_value = 1.
        link(tex.outputs[0],product.inputs[1])
        base = shader.inputs['Base Color']
        if base.is_linked:
            link(base.links[0].from_socket,product.inputs[2])
        else:
            product.inputs[2].default_value = base.default_value
        emission = nodes.new('ShaderNodeEmission')
        link(product.outputs[0],emission.inputs[0])
        emission.inputs[1].default_value = 1-shader.inputs['Metallic'].default_value*.66
        total = nodes.new('ShaderNodeAddShader')
        link(shader.outputs[0],total.inputs[0])
        link(emission.outputs[0],total.inputs[1])
        link(total.outputs[0],nodes.get('Material Output').inputs[0])


def print_grade(scene, room):
    """In-camera print treatment for the PNG only. Never grade the linear EXR."""
    tree = bpy.data.node_groups.new('Concert print', 'CompositorNodeTree')
    tree.interface.new_socket(name='Image',in_out='OUTPUT',socket_type='NodeSocketColor')
    effect = scene.compositor_effects.new('Concert print')
    effect.node_group = tree
    effect.enable_for_render = True
    nodes,link = tree.nodes,tree.links.new
    output = nodes.new('NodeGroupOutput')
    beauty = nodes.new('CompositorNodeRLayers')
    grade = nodes.new('CompositorNodeColorCorrection')
    grade.inputs['Saturation'].default_value = .89 if room=='studio' else .84
    link(beauty.outputs['Image'],grade.inputs['Image'])
    # Same radial falloff as the Godot lens, applied before the AgX display transform.
    w,h = scene.render.resolution_x, scene.render.resolution_y
    x,y = np.linspace(-1,1,w,dtype='f'),np.linspace(-1,1,h,dtype='f')
    t = np.clip((x**2+y[:,None]**2-.28)/1.67,0,1)
    pixels = np.ones((h,w,4),'f')
    pixels[:,:,:3] = (1.0 - .23*t*t*(3-2*t))[:,:,None]
    aperture = bpy.data.images.new('Lens transmission',width=w,height=h,float_buffer=True,is_data=True)
    aperture.pixels.foreach_set(pixels.ravel())
    mask = nodes.new('CompositorNodeImage')
    mask.image = aperture
    rolloff = nodes.new('ShaderNodeMix')
    rolloff.data_type = 'RGBA'
    rolloff.blend_type = 'MULTIPLY'
    rolloff.inputs[0].default_value = 1
    link(grade.outputs[0],rolloff.inputs[6])
    link(mask.outputs[0],rolloff.inputs[7])
    link(rolloff.outputs[2],output.inputs[0])


def reference(scene, room, model, args):
    proof = args.task == 'proof'
    if proof:
        model = Model(model.ident,CACHE)
        meta = json.loads((CACHE/(model.ident+'_light.json')).read_bytes())
        for p in model.parts:
            p.uv2 = p.attr['TEXCOORD_1'][p.faces]
            if p.family:
                p.offsets = np.array(meta['offsets'][p.family],dtype='f')
        for lamp in scene.objects:
            if lamp.type=='LIGHT' and lamp.name != 'Live Key':
                lamp.hide_render = True
        scene.cycles.diffuse_bounces = 0
    furniture = build_mesh(model,model.parts,Materials(model))
    if proof:
        proof_materials(furniture,model.ident)
    prop = Model('concert_harp_v1')
    harp = build_mesh(prop,prop.parts,Materials(prop))
    score = 'control_room' if room=='studio' else 'recital'
    line = next(line for line in (ROOT/'examples'/(score+'.ghall')).read_text().splitlines()
                if line.startswith('inst harp '))
    item = dict(field.split('=',1) for field in line.split()[2:])
    harp.location = xyz(list(map(float,item['pos'].split(','))))
    harp.rotation_euler[2] = math.radians(180-float(item['rot'].split(',')[0]))
    scene.cycles.samples = args.samples
    scene.render.resolution_x = args.width
    scene.render.resolution_y = round(args.width * 9/16)
    scene.render.image_settings.file_format = 'PNG'
    scene.render.image_settings.color_mode = 'RGB'
    print_grade(scene,room)
    scene.render.filepath = str(WORK/(room+('_proof.png' if proof else '_cycles.png')))
    start = time.perf_counter()
    bpy.ops.render.render(write_still=True)
    log('REFERENCE',room,scene.render.filepath,'seconds',round(time.perf_counter()-start,2))
    for obj in (furniture,harp):
        bpy.data.objects.remove(obj, do_unlink=True)


def bake(scene,model,room,args,key):
    start = time.perf_counter()
    resolution = 4096 if room=='studio' else 6144
    layout(model.parts,resolution)
    if args.task=='layout':
        return
    # Keep one key out of the atlas. In Godot it casts the moving
    # instrument and microphone shadows onto the illuminated architecture.
    key.hide_render = True
    mats = Materials(model)
    obj = build_mesh(model,model.parts,mats,True)
    target = bpy.data.images.new('Irradiance',width=resolution,height=resolution,
                                 float_buffer=True,alpha=False,is_data=True)
    for mat in obj.data.materials:
        nodes = mat.node_tree.nodes
        active = nodes.new('ShaderNodeTexImage')
        active.image = target
        active.select = True
        nodes.active = active
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    scene.cycles.samples = args.bake_samples
    scene.cycles.use_adaptive_sampling = False
    scene.cycles.use_denoising = False
    scene.render.bake.use_pass_color = False
    scene.render.bake.use_pass_direct = True
    scene.render.bake.use_pass_indirect = True
    log('BAKE',room,resolution,args.bake_samples,'spp','triangles',len(obj.data.polygons))
    begin = time.perf_counter()
    result = bpy.ops.object.bake(type='DIFFUSE',pass_filter={'DIRECT','INDIRECT'},uv_layer='Lightmap',
                                 margin_type='EXTEND',margin=2,use_clear=True)
    elapsed = time.perf_counter()-begin
    if result != {'FINISHED'}:
        raise RuntimeError(result)
    log('BAKED',room,round(elapsed,2),'s')
    data = np.empty(resolution*resolution*4,'f')
    target.pixels.foreach_get(data)
    rgb = data.reshape(-1,4)[:,:3]
    if not np.isfinite(rgb).all() or np.count_nonzero(rgb[:,1]>.001)<len(rgb)*.1:
        raise ValueError('Empty or non-finite irradiance atlas')
    log('Linear radiance percentiles',np.percentile(rgb[::71,1],[10,50,75,95,99,100]))
    del rgb,data
    dst = CACHE / (model.ident+'_light.exr')
    config = scene.render.image_settings
    config.file_format = 'OPEN_EXR'
    config.color_mode = 'RGB'
    config.color_depth = '16'
    config.exr_codec = 'ZIP'
    target.save_render(str(dst),scene=scene)
    log('EXR',dst,dst.stat().st_size,'bytes')
    model.save(CACHE / (model.ident+'.glb'))
    meta = dict(resolution=resolution, samples=args.bake_samples, backend=args.backend,
                device='RTX 4060', bake_seconds=round(elapsed,2), total_seconds=round(time.perf_counter()-start,2),
                source=hashlib.sha256((SOURCE/(model.ident+'.glb')).read_bytes()).hexdigest(),
                sha256={path.suffix:hashlib.sha256(path.read_bytes()).hexdigest()
                        for path in [dst,CACHE/(model.ident+'.glb')]},
                finishes=FINISHES, emit=EMIT, key_watts=key.data.energy,
                profiles={p.name.replace('.','_'):p.finish for p in model.parts},
                offsets={p.family:p.offsets.tolist() for p in model.parts if p.family})
    (CACHE/(model.ident+'_light.json')).write_text(json.dumps(meta,separators=(',',':')))
    log('FINISHED',room,meta['total_seconds'],'s')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--room', choices=(*ROOMS,'both'),default='both')
    parser.add_argument('--backend',choices=('OPTIX','CUDA'),default='OPTIX')
    parser.add_argument('--width',type=int,default=1920)
    parser.add_argument('--samples',type=int,default=96)
    parser.add_argument('--bake-samples',type=int,default=72)
    parser.add_argument('--task',choices=('reference','proof','layout','bake','all'),default='all')
    args = parser.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
    for folder in (WORK,CACHE):
        folder.mkdir(parents=True,exist_ok=True)
    for room,ident in ROOMS.items():
        if args.room not in (room,'both'):
            continue
        scene = setup(args.backend)
        key = rig(scene,room)
        model = Model(ident)
        if args.task in ('all','reference','proof'):
            reference(scene,room,model,args)
        if args.task == 'all':
            scene = setup(args.backend)
            key = rig(scene,room)
        if args.task in ('all','layout','bake'):
            bake(scene,model,room,args,key)


if __name__ == '__main__':
    main()
