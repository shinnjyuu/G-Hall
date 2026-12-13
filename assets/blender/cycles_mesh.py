"""Read the evaluated G-Hall GLBs without a destructive Blender re-export."""
from pathlib import Path
import json
import struct

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'web/public/assets'
FINISHES = json.loads(Path(__file__).with_name('finishes.json').read_text())
COMPONENTS = {5121:'u1', 5123:'<u2', 5125:'<u4', 5126:'<f4'}
ELEMENTS = {'SCALAR':1, 'VEC2':2, 'VEC3':3, 'VEC4':4}


def surface(key, part):
    if key in ('Oak','Teak','Maple','Ash','Walnut'):
        return 'floor' if part.startswith('Floor_') else 'wood'
    if key in ('Gilt','Bright','Bronze','Glass','Spruce','Rosewood','Leather','Crystal'):
        return key.lower()
    if key in ('Velvet','Acoustic','Silk'):
        return 'cloth'
    if key in ('Iron','Silver'):
        return 'metal'
    if key in ('Matte','Graphite','Ebony','Shadow'):
        return 'black'
    return 'neutral'


def linear(hex_code):
    c = np.array(list(bytes.fromhex(hex_code))) / 255.
    return np.where(c <= .04045, c/12.92, ((c+.055)/1.055)**2.4)


class Model:
    def __init__(self, ident, directory=SOURCE):
        self.ident = ident
        data = (directory / (ident+'.glb')).read_bytes()
        size = struct.unpack_from('<I', data, 12)[0]
        self.doc = json.loads(data[20:20+size])
        self.blob = memoryview(data)[28+size:]
        self.parts = []
        for node in self.doc['nodes']:
            if 'mesh' not in node:
                continue
            assert not any(k in node for k in ('matrix','translation','scale','rotation'))
            primitives = self.doc['meshes'][node['mesh']]['primitives']
            assert len(primitives) == 1
            self.parts.append(Part(self,node,primitives[0]))

    def view(self, i):
        view = self.doc['bufferViews'][i]
        offset = view.get('byteOffset',0)
        return self.blob[offset:offset+view['byteLength']]

    def read(self, index):
        info = self.doc['accessors'][index]
        view = self.doc['bufferViews'][info['bufferView']]
        count = ELEMENTS[info['type']]
        dtype = np.dtype(COMPONENTS[info['componentType']])
        return np.ndarray((info['count'],count), dtype, self.view(info['bufferView']),
                          info.get('byteOffset',0), (view.get('byteStride',count*dtype.itemsize),dtype.itemsize))

    def save(self, path):
        # Retain native surface normals, UV0, materials and instancing. Split
        # only vertices on lightmap seams. Repack so no dead buffers remain.
        doc = self.doc
        raw = bytearray()
        views, accessors = [], []

        def append(data):
            views.append(dict(buffer=0,byteOffset=len(raw),byteLength=len(data)))
            raw.extend(data)
            raw.extend(bytes(-len(raw)%4))
            return len(views)-1

        def attribute(data, kind, position=False):
            kind_id = {np.dtype(v):k for k,v in COMPONENTS.items()}[data.dtype]
            info = dict(bufferView=append(data.tobytes()),type=kind,componentType=kind_id,count=len(data))
            if position:
                info.update(min=data.min(axis=0).tolist(),max=data.max(axis=0).tolist())
            if kind_id==5121:
                info['normalized']=True
            accessors.append(info)
            return len(accessors)-1

        for tex in doc['images']:
            tex['bufferView'] = append(self.view(tex['bufferView']))
        for node in doc['nodes']:
            inst = node.get('extensions',{}).get('EXT_mesh_gpu_instancing')
            if inst:
                for k,i in inst['attributes'].items():
                    inst['attributes'][k]=attribute(self.read(i),doc['accessors'][i]['type'])
        for p in self.parts:
            corners = p.faces.ravel()
            uv = p.uv2.reshape(-1,2)
            keys = (p.island.repeat(3).astype('int64') << 32) | corners
            _,keep,index = np.unique(keys,return_index=True,return_inverse=True)
            assert np.array_equal(uv[keep[index]],uv)
            vertices = corners[keep]
            attrs = p.prim['attributes']
            for k,a in p.attr.items():
                attrs[k] = attribute(a[vertices],f'VEC{a.shape[1]}', k=='POSITION')
            if 'TEXCOORD_0' not in attrs:
                attrs['TEXCOORD_0'] = attribute(np.zeros((len(keep),2),'f'),'VEC2')
            attrs['TEXCOORD_1'] = attribute(uv[keep],'VEC2')
            p.prim['indices'] = attribute(index.astype('<u4' if len(keep)>=65535 else '<u2'),'SCALAR')
        doc.update(bufferViews=views,accessors=accessors,buffers=[dict(byteLength=len(raw))])
        hdr = json.dumps(doc,separators=(',',':')).encode()
        hdr += b' '*(-len(hdr)%4)
        with path.open('wb') as f:
            f.write(struct.pack('<4sIII4s',b'glTF',2,28+len(hdr)+len(raw),len(hdr),b'JSON'))
            f.write(hdr)
            f.write(struct.pack('<I4s',len(raw),b'BIN\0'))
            f.write(raw)


class Part:
    def __init__(self, model, node, prim):
        self.name = node['name']
        self.prim = prim
        self.material = model.doc['materials'][prim['material']]
        self.key = self.material['name']
        self.finish = surface(self.key,self.name)
        self.attr = {k:model.read(v) for k,v in prim['attributes'].items()}
        self.faces = model.read(prim['indices']).astype('i').reshape(-1,3)
        self.family = ''
        self.count = 1
        self.uv2 = None
        self.offsets = np.zeros((1,2),'f')
        inst = node.get('extensions',{}).get('EXT_mesh_gpu_instancing')
        if inst:
            self.family = self.name.split('.')[0]
            self.tr, self.q, self.scale = (model.read(inst['attributes'][k]) for k in ('TRANSLATION','ROTATION','SCALE'))
            self.count = len(self.tr)
            assert (self.scale > 0).all()

    def vectors(self, attr):
        a = self.attr[attr]
        if self.family:
            if attr == 'POSITION':
                a = a * self.scale[:,None,:]
            else:
                a = a / self.scale[:,None,:]
                a /= np.maximum(np.linalg.norm(a,axis=2,keepdims=True),1e-8)
            q = self.q[:,None,:3]
            t = 2 * np.cross(q,a)
            a = a + self.q[:,None,3:] * t + np.cross(q,t)
            if attr == 'POSITION':
                a += self.tr[:,None,:]
        return a.reshape(-1,3)

    def triangles(self):
        return (self.faces + (np.arange(self.count,dtype='i')*len(self.attr['POSITION']))[:,None,None]).reshape(-1,3)
