"""Cycles cast proof. Run capture_ensemble.gd after building the desktop packs.
Replays the actual Godot linear skin matrices. Never writes to the lightmap cache.
"""
from pathlib import Path
from math import pi
import json
import sys

import bpy
from mathutils import Matrix
import numpy as np

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import bake_cycles as hall

OUTPUT = Path("D:/dev/tmp/ghall-r20")
CONTENT = hall.CACHE.parent / "content"
C = Matrix.Rotation(pi/2,4,"X")


def blender(rows):
    return C @ Matrix(rows) @ C.transposed()


def meshes(path):
    bpy.ops.import_scene.gltf(filepath=str(path))
    return [o for o in bpy.context.selected_objects if o.type == "MESH"]


def actor(item):
    folder = CONTENT / "performers" / ("concert_"+item["role"]+"_v1")
    filename = folder.name + ("_alt.glb" if item["alternate"] else ".glb")
    obj, = meshes(folder / filename)
    mesh = obj.data
    vertices = mesh.vertices
    count = len(vertices)
    assert len(mesh.polygons)==item["triangles"], "Restage before posing this cast"
    ids = np.zeros((count,4),dtype=np.int32)
    weights = np.zeros((count,4),dtype=np.float32)
    for v in vertices:
        for j,g in enumerate(v.groups):
            ids[v.index,j], weights[v.index,j] = g.group, g.weight
    assert np.allclose(weights.sum(axis=1),1,atol=.0001)
    skin = np.array([blender(item["bones"][g.name]) for g in obj.vertex_groups])
    rest = np.ones((count,4))
    rest[:,:3] = [v.co[:] for v in vertices]
    rest = rest @ np.array(obj.matrix_world).T
    xyz = np.einsum('nijk,nk,ni->nj',skin[ids],rest,weights)
    obj.modifiers.clear()
    obj.parent = None
    obj.matrix_world = blender(item["transform"])
    vertices.foreach_set("co",np.ascontiguousarray(xyz[:,:3],dtype=np.float32).ravel())
    mesh.update()
    if mesh.has_custom_normals:
        mesh.normals_split_custom_set_from_vertices([(0.,0.,0.)]*count)
    for mat in mesh.materials:
        color = item["colors"].get(mat.name.split(".")[0])
        if color is not None:
            # glTF multiplies baseColorFactor with the AO vertex colors.
            base = mat.node_tree.nodes.get("Principled BSDF").inputs["Base Color"]
            if base.is_linked:
                mix = base.links[0].from_node
                for socket in mix.inputs:
                    if socket.enabled and socket.type=="RGBA" and not socket.is_linked:
                        socket.default_value = (*color,1.)
            else:
                base.default_value = (*color,1.)


def instrument(item,cache):
    key = item["instrument"]
    if key not in cache:
        # Preserve the exact node names before Blender starts adding copy suffixes.
        parts = meshes(CONTENT / "instruments" / key / "model.glb")
        cache[key] = {}
        for obj in parts:
            name = obj.name.replace(".","_")
            cache[key][name] = obj.data
            obj.name = "Source"
            obj.hide_render = True
    for name,mesh in cache[key].items():
        offset = item["adjust"][name]
        if offset is None and key!="concert_harp_v1":
            continue
        obj = hall.place(mesh)
        obj.name = "Prop"
        obj.matrix_world = blender(item["desk"]) @ (blender(offset) if offset else Matrix.Identity(4))


def main():
    if not bpy.app.background:
        raise RuntimeError("Background mode required")
    data = json.loads((OUTPUT / "ensemble.json").read_bytes())
    assert len(data["cast"])==15
    hall.WORK = OUTPUT
    scene = hall.setup("OPTIX")
    hall.rig(scene,"hall")
    model = hall.Model("golden_hall_v1", hall.CACHE)
    hall.build_mesh(model,model.parts,hall.Materials(model))
    cache = {}
    for item in data["cast"]:
        actor(item)
        if "instrument" in item:
            instrument(item,cache)
    for x in (-4.,4.):
        hall.fixture((x,5.4,-12),450,(1.,.86,.74),4.,(x,1.2,-14.8))
    hall.fixture((0,5,-9),370,(.77,.87,1.),5.,(0,1.7,-14.5))
    camera = scene.camera
    camera.location = hall.xyz((0,5.65,-3.55))
    camera.rotation_euler = (hall.xyz((0,1.67,-14.75))-camera.location).to_track_quat("-Z","Y").to_euler()
    camera.data.sensor_fit="HORIZONTAL"
    camera.data.sensor_width=36
    camera.data.lens=28
    scene.render.resolution_x, scene.render.resolution_y = 2880,1440
    scene.cycles.samples=36
    scene.render.image_settings.file_format="JPEG"
    scene.render.image_settings.quality=96
    scene.render.filepath = str(OUTPUT/"ensemble.jpg")
    hall.log("R20",data["frame"],len(data["cast"]),"actors")
    bpy.ops.render.render(write_still=True)


if __name__ == "__main__":
    main()
