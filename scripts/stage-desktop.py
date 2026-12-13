"""Stage Blender GLBs for Godot without flattening instance transforms.

The original files stay byte-identical for Web. Save one prototype per material,
and move EXT_mesh_gpu_instancing into explicit scene metadata. The native
loader reconstructs MultiMeshes, independent of importer extension support.
"""
import json
import hashlib
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "assets/blender"))
from harp_geometry import harp_strings


def write_if_changed(path, contents):
    if not path.exists() or path.read_bytes() != contents:
        path.write_bytes(contents)


def stage_model(source, target, calibration=None):
    data = source.read_bytes()
    magic, version, length, size, tag = struct.unpack_from("<4sIII4s", data)
    assert (magic, version, length, tag) == (b"glTF", 2, len(data), b"JSON")
    doc = json.loads(data[20:20+size])
    binary = memoryview(data)[20+size:]

    def vectors(index, width):
        a = doc["accessors"][index]
        view = doc["bufferViews"][a["bufferView"]]
        assert a["componentType"] == 5126 and a["type"] == f"VEC{width}"
        start = 8 + view.get("byteOffset", 0) + a.get("byteOffset", 0)
        stride = view.get("byteStride", 4 * width)
        return [struct.unpack_from(f"<{width}f", binary, start+i*stride) for i in range(a["count"])]

    batches, transforms = {}, {}
    if calibration is not None:
        # Do not let Godot quantize per-corner UVs on the 6K atlas. New
        # imports inherit project.godot. Migrate existing generated imports.
        settings = target / "model.glb.import"
        if settings.is_file():
            raw = settings.read_bytes()
            write_if_changed(settings,raw.replace(b"meshes/force_disable_compression=false",
                                                  b"meshes/force_disable_compression=true"))
        doc["asset"].setdefault("extras",{})["ghall_lightmap"] = calibration["sha256"][".exr"]
        # Independent reference for Godot import. Sorting tolerates changes in
        # triangle order and vertex splits, but catches a UV flip or chart drift.
        res = calibration["resolution"]
        calibration["uv_grid"] = {}
        for node in doc["nodes"]:
            if "mesh" not in node:
                continue
            prim, = doc["meshes"][node["mesh"]]["primitives"]
            points = vectors(prim["attributes"]["TEXCOORD_1"], 2)
            cells = sorted({round(x*res) + res*round(y*res) for x,y in points})
            if not cells or cells[0] < 0 or cells[-1] >= res*res:
                raise ValueError("Out-of-bounds lightmap UVs")
            digest = hashlib.sha256(struct.pack(f"<{len(cells)}i", *cells))
            calibration["uv_grid"][node["name"].replace(".", "_")] = digest.hexdigest()
    for node in doc["nodes"]:
        extension = node.get("extensions", {}).pop("EXT_mesh_gpu_instancing", None)
        if extension is None:
            continue
        if not node["extensions"]:
            del node["extensions"]
        family = node["name"].split(".")[0]
        node["name"] = node["name"].replace(".", "_")
        attr = extension["attributes"]
        rows = list(zip(vectors(attr["TRANSLATION"], 3), vectors(attr["ROTATION"], 4),
                        vectors(attr["SCALE"], 3), strict=True))
        assert transforms.setdefault(family, rows) == rows
        batches[node["name"]] = family
    # Only the approved instrument soundboard and glass get a thin coat
    # in the desktop renderer. Do not inherit the Web material's lacquer.
    removed = {"EXT_mesh_gpu_instancing", "KHR_materials_sheen", "KHR_materials_clearcoat"}
    for material in doc["materials"]:
        if "extensions" in material:
            for key in removed:
                material["extensions"].pop(key, None)
            if not material["extensions"]:
                del material["extensions"]
    if "extensionsUsed" in doc:
        doc["extensionsUsed"] = [e for e in doc["extensionsUsed"] if e not in removed]
    if batches:
        assert len(transforms["SeatsArray"]) == 460
        metadata = {"batches": batches, "transforms": transforms}
        write_if_changed(target / "instances.json", json.dumps(metadata, separators=(",", ":")).encode())
    header = json.dumps(doc, separators=(",", ":")).encode()
    header += b" " * (-len(header) % 4)
    prefix = struct.pack("<4sIII4s", magic, 2, 20 + len(header) + len(binary), len(header), tag)
    write_if_changed(target / "model.glb", prefix + header + binary.tobytes())
    print("Staged", source.name, {k: len(v) for k, v in transforms.items()})


CATALOG = ROOT / "assets/catalog"
# Distance from the stand base to the acoustic origin, in metres.
ORCHESTRA = {"tubular_bells_v1": 1.45, "concert_cello_v1": .80, "concert_flute_v1": 1.29,
             "gamelan_saron_v1": .885, "bamboo_jegog_v1": .885,
             "taiko_drum_v1": .885, "ceremonial_gong_v1": 1.45}
NEW_DESKS = {"concert_malletist_v1": "taiko_drum_v1",
             "concert_percussionist_v1": "ceremonial_gong_v1"}
PACKS = {
    "concert_conductor_v1": ("performer", "指挥家 · 指挥台与总谱"),
    "concert_malletist_v1": ("performer", "双槌演奏者 · 铜片、竹管与太鼓"),
    "taiko_drum_v1": ("instrument", "日本大太鼓 · 桶胴与双槌"),
    "ceremonial_gong_v1": ("instrument", "印尼巨锣 · Gong Ageng"),
    "gamelan_saron_v1": ("instrument", "甘美兰 · 青铜片琴"),
    "bamboo_jegog_v1": ("instrument", "巨型竹管琴 · 低音"),
    "tubular_bells_v1": ("instrument", "古铜交响管钟"),
    "concert_cello_v1": ("instrument", "音乐会弓弦组"),
    "concert_flute_v1": ("instrument", "银质长笛与谱架"),
    "golden_hall_v1": ("venue", "维也纳金色大厅"),
    "pro_studio_v1": ("venue", "专业录音棚"),
    "concert_harp_v1": ("instrument", "音乐会三角竖琴"),
    "concert_harpist_v1": ("performer", "Alice · 音乐会竖琴手"),
    "concert_stringist_v1": ("performer", "弓弦演奏者 · 坐姿"),
    "concert_flutist_v1": ("performer", "长笛演奏者 · 坐姿"),
    "concert_percussionist_v1": ("performer", "吊挂打击乐手 · 管钟与巨锣"),
    "mic_xy_v1": ("mic", "XY 立体声电容麦"),
}
PROJECTS = {
    "air_on_g_transformed": ("air_on_g_transformed", "golden_hall_v1", "G 弦上的咏叹调 · 庄严弦乐版"),
    "neo_gamelan_ritual": ("neo_gamelan_ritual", "golden_hall_v1", "新东京·甘美兰仪式组曲"),
    "abyssal_chimes": ("abyssal_chimes", "golden_hall_v1", "地狱铃声 · 大编制交响"),
    "vienna_recital": ("recital", "golden_hall_v1", "竖琴独奏"),
    "studio_session": ("control_room", "pro_studio_v1", "近场拾音"),
}


def dump(path, data):
    write_if_changed(path, (json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode())


def manifest(name, kind, title):
    return dict(schema=1, id=name, version="1.0.0", kind=kind, title=title, dependencies=[])


def stage(out):
    cache = out.parent / "cycles"
    finishes = json.loads((ROOT / "assets/blender/finishes.json").read_bytes())
    out.mkdir(parents=True, exist_ok=True)
    dump(out / "finishes.json", finishes)
    # Keep stock listener paths accessible even with a missing venue pack.
    dump(out / "camera_defaults.json", [
        json.loads((CATALOG / (name + ".json")).read_bytes())
        for name, (kind, _) in PACKS.items() if kind == "venue"
    ])
    for name, (kind, title) in PACKS.items():
        dest = out / (kind + "s") / name
        dest.mkdir(parents=True, exist_ok=True)
        source = ROOT / "web/public/assets" / (name + ".glb")
        entry = manifest(name, kind, title)
        files = entry["files"] = dict(model="model.glb", preview="preview.jpg")
        if kind == "performer":
            # Preserve skins, bone hierarchy and inverse bind matrices verbatim.
            files.update(model=name+".glb", anchors="anchors.json")
            for path in files.values():
                source = out.parent / "performers" / (name+Path(path).suffix)
                data = source.read_bytes()
                if path == files["anchors"] and name in NEW_DESKS:
                    # Add compatible desks without modifying the R20 rig cache.
                    rig = json.loads(data)
                    supported = rig.setdefault("instruments", [rig["instrument"]])
                    if NEW_DESKS[name] not in supported:
                        supported.append(NEW_DESKS[name])
                    dump(dest / path, rig)
                else:
                    write_if_changed(dest / path, data)
            if name != "concert_conductor_v1":
                files["alternate"] = name + "_alt.glb"
                source = out.parent / "performers" / files["alternate"]
                write_if_changed(dest / files["alternate"], source.read_bytes())
            dump(dest / "manifest.json", entry)
            print("Staged performer", files["model"])
            continue
        previews = CATALOG
        if name in ORCHESTRA:
            previews = out.parent / "orchestra"
            source = previews / (name + ".glb")
        write_if_changed(dest / "preview.jpg", (previews / (name + ".jpg")).read_bytes())
        spec = None
        if kind == "venue":
            spec = json.loads((cache / (name + "_light.json")).read_bytes())
            if spec["source"] != hashlib.sha256(source.read_bytes()).hexdigest() or spec["finishes"] != finishes:
                raise ValueError(f"{name} changed. Rebuild with -BakeLightmaps.")
            source = cache / source.name
            light = cache / (name + "_light.exr")
            for file in (source, light):
                if hashlib.sha256(file.read_bytes()).hexdigest() != spec["sha256"][file.suffix]:
                    raise ValueError(f"Incomplete Cycles bake for {name}. Rebuild with -BakeLightmaps.")
            files.update(light="light.exr", cameras="cameras.json", calibration="calibration.json")
            write_if_changed(dest / files["light"], light.read_bytes())
            write_if_changed(dest / files["cameras"], (CATALOG / (name + ".json")).read_bytes())
            if name == "golden_hall_v1":
                files["instances"] = "instances.json"
            print("Reusing Cycles", light.name, spec["resolution"], spec["sha256"][".exr"])
        else:
            files["anchors"] = "anchors.json"
            anchors = dict(origin=[0, 0, 0], units="m",
                           role="soundboard" if kind == "instrument" else "capsules",
                           yaw_deg=180 if kind == "instrument" else 0)
            if name == "concert_harp_v1":
                anchors["strands"] = list(harp_strings())
            if name in ORCHESTRA:
                anchors.update(role="source", height_m=ORCHESTRA[name])
                if name in ("gamelan_saron_v1", "bamboo_jegog_v1") or name in NEW_DESKS.values():
                    anchors.update(json.loads((previews/(name+".json")).read_bytes()))
            dump(dest / files["anchors"], anchors)
        stage_model(source, dest, spec)
        if spec:
            write_if_changed(dest / files["calibration"], json.dumps(spec, separators=(",", ":")).encode())
        dump(dest / "manifest.json", entry)

    # Projects are portable data, never imported scenes. Keep .import sidecars
    # out of these folders and read covers identically from disk and user://.
    projects = out / "projects"
    projects.mkdir(exist_ok=True)
    write_if_changed(projects / ".gdignore", b"")
    for name, (example, venue, track) in PROJECTS.items():
        dest = projects / name
        dest.mkdir(exist_ok=True)
        score = (ROOT / "examples" / (example + ".ghall")).read_bytes()
        lines = score.decode().splitlines()
        params = dict(word.split("=") for word in next(s for s in lines if s.startswith("score ")).split()[1:])
        beats, unit = map(int, params["meter"].split("/"))
        title = PACKS[venue][1]
        concerts = {
            "abyssal_chimes": ("地狱铃声", "ABYSSAL CHIMES", "原创交响短章。双钟、八席弓弦、双长笛与双竖琴。"),
            "air_on_g_transformed": ("G 弦上的咏叹调", "AIR  /  FOR TWELVE STRINGS", "J. S. Bach · BWV 1068 第二乐章。十二席弓弦以慢板铺开四声部，低音在八度间缓步下行。"),
            "neo_gamelan_ritual": ("新东京", "NEO TOKYO  /  RITE OF THE TIDES", "原创甘美兰仪式组曲。六席青铜键交错疾行，三座竹管琴与三面太鼓轮流落重拍，两面巨锣在停顿中长鸣。"),
        }
        if name in concerts:
            cover = out.parent / "orchestra" / (name + ".jpg")
            entry = manifest(name, "project", track)
            short, subtitle, description = concerts[name]
            entry.update(description=description, short=short, subtitle=subtitle,
                         desks=sum(line.startswith('inst ') for line in lines), bars=int(params["bars"]))
        else:
            cover = CATALOG / (venue + ".jpg")
            entry = manifest(name, "project", title + " · " + track)
        entry.update(venue=title, track=track, duration_s=round(
            240 * int(params["bars"]) * beats / (unit * int(params["bpm"])), 3))
        ids = dict.fromkeys(word[7:] for line in lines for word in line.split() if word.startswith("visual="))
        assert venue in ids
        entry["dependencies"] = [dict(kind=PACKS[key][0], id=key, version="1.0.0") for key in ids]
        write_if_changed(dest / "project.ghall", score)
        write_if_changed(dest / "cover.jpg", cover.read_bytes())
        dump(dest / "manifest.json", entry)
        if {p.name for p in dest.iterdir()} != {"manifest.json", "project.ghall", "cover.jpg"}:
            raise ValueError(f"Unexpected files in {dest}, refusing to remove them")
        print("Project", name, entry["duration_s"], "s", len(ids), "dependencies")


if __name__ == "__main__":
    stage(Path(sys.argv[1]))
