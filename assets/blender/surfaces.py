"""Tileable material baking and glTF 2.0 packing for G-Hall.

Generate linear data maps directly at texel centres in Blender's Python
runtime. One RGB image holds occlusion, roughness and metalness (ORM).
Every finish of the same family reuses three image buffer views per GLB.
"""
from functools import lru_cache
import json
import struct
from pathlib import Path
from tempfile import TemporaryDirectory

import bpy
from mathutils.bvhtree import BVHTree
import numpy as np

FAMILY = {
    'Oak':'Timber', 'Walnut':'Timber', 'Ash':'Timber', 'Rosewood':'Timber',
    'Spruce':'Timber', 'Teak':'Timber', 'Maple':'Timber',
    'Gilt':'Leaf', 'Bright':'Leaf', 'Bronze':'Leaf',
    'Velvet':'Velour', 'Silk':'Velour',
    'Iron':'Brushed', 'Matte':'Brushed', 'Graphite':'Brushed', 'Silver':'Brushed',
    'Leather':'Hide', 'Acoustic':'Linen',
}
SCALE = {'Timber':(2.05,.53), 'Leaf':(.62,.62), 'Velour':(.48,.48),
         'Brushed':(.37,.37), 'Hide':(.29,.29), 'Linen':(.38,.38)}
NORMAL = {'Timber':.68,'Leaf':.49,'Velour':.63,'Brushed':.34,'Hide':.71,'Linen':.82}


def encode(label, data):
    """Blender writes raw channel values. The glTF consumer decodes only base as sRGB."""
    h,w = data.shape[:2]
    with TemporaryDirectory(prefix='ghall-') as tmp:
        path = Path(tmp) / (label+'.jpg')
        image = bpy.data.images.new(label,width=w,height=h,alpha=False,is_data=True)
        rgba = np.ones((h,w,4),np.float32)
        rgba[:,:,:3] = np.clip(data,0,1)
        image.pixels.foreach_set(rgba.ravel())
        image.filepath_raw = str(path)
        image.file_format = 'JPEG'
        image.save(quality=91)
        bpy.data.images.remove(image)
        return path.read_bytes()


@lru_cache(None)
def bake(family):
    """Relief, micro-occlusion and varnish masks derive from the same height field."""
    w,h = (2048,1024) if family=='Timber' else (1024,1024)
    rng = np.random.default_rng(534+sum(ord(c) for c in family))
    y,x = np.mgrid[:h,:w].astype('f')
    x/=w
    y/=h
    tau = np.float32(2*np.pi)

    def noise(nx,ny):
        grid = rng.uniform(-1,1,(ny,nx)).astype('f')
        u,v = x*nx,y*ny
        i,j = u.astype('i'),v.astype('i')
        u-=i
        v-=j
        u=u*u*(3-2*u)
        v=v*v*(3-2*v)
        a,b = (i+1)%nx,(j+1)%ny
        return ((1-u)*grid[j,i]+u*grid[j,a])*(1-v)+((1-u)*grid[b,i]+u*grid[b,a])*v

    fine=rng.uniform(-1,1,(h,w)).astype('f')
    cloud=noise(8,8)*.58+noise(24,24)*.29+noise(86,86)*.13
    tint=np.array([1.,1.,1.],dtype='f')
    metal=np.ones_like(x)
    cavities=np.zeros_like(x)
    if family=='Timber':
        # Quarter-sawn fibres, growth rings deflected around knots, open pores
        # and a recessed join. Deck UVs place this join at actual board edges.
        warp=.009*noise(4,9)+.003*noise(10,7)+.0015*noise(16,24)
        knots=np.zeros_like(x)
        for cx,cy,a,b in [(.34,.28,.079,.060),(.77,.66,.047,.04),(.12,.91,.032,.028)]:
            d=((x-cx)/a)**2+((y-cy)/b)**2
            warp+=(y-cy)*1.65*np.exp(-d)
            knots+=np.exp(-d*5)*(.55+.4*np.cos(d*65))
        rings=(y+warp)*tau*31
        grain=np.sin(rings)*.43+np.sin(2*rings+.3)*.21+np.sin(.5+rings*4)*.12
        fibre=noise(13,423)*.72+noise(42,763)*.28
        pores=np.maximum(0,noise(92,587)-.42)**2
        line=np.maximum(0,np.cos(rings))**14
        seam=np.exp(-(np.minimum(y,1-y)*270)**2)
        color=.858+.168*grain+.155*fibre+.074*noise(4,21)+.023*fine-.16*line-.55*pores-.38*knots-.23*seam
        tint=np.stack([1+.02*grain,1+.032*cloud,1+.062*cloud],-1)
        height=.41*grain+.27*fibre-.30*line-2.1*seam-.6*pores-.55*knots+.027*fine
        rough=.76+.16*fibre+.135*cloud+.09*line+.31*seam+.23*pores
        cavities=.31*seam+.21*knots+.18*pores
    elif family=='Leaf':
        # Hammered leaf with leaf boundaries, tarnish lodged in pits and
        # streaks of fine polishing scratches (grain varies across the leaf).
        hammer=noise(79,73)+.34*noise(176,177)
        creases=np.exp(-np.abs(noise(18,19))*31)
        scratches=np.maximum(0,noise(13,671)-.52)*np.maximum(0,.7+cloud)
        pits=np.maximum(0,-hammer-.49)
        color=.913+.066*hammer+.04*cloud+.032*fine-.18*creases-.23*pits
        tint=np.stack([1+.017*cloud,1+.038*cloud,1+.098*cloud],-1)
        height=.45*hammer+.12*noise(305,298)-.32*creases-.53*scratches+.042*fine
        rough=.72+.18*cloud+.08*hammer+.1*fine+.34*scratches+.24*creases
        metal=.993-.28*pits-.19*creases
        cavities=.32*creases+.42*pits
    elif family=='Brushed':
        brush=noise(9,612)*.72+noise(34,322)*.28
        scratches=np.maximum(0,noise(14,797)-.57)
        color=.887+.108*brush+.033*cloud+.028*fine
        height=.22*brush+.048*fine-.42*scratches
        rough=.77+.18*brush+.08*fine+.16*cloud+.23*scratches
        metal=.972-.09*scratches
    elif family=='Hide':
        # Jittered Voronoi boundaries form the shallow furrows of pebbled leather.
        n=89
        pts=rng.uniform(.1,.9,(n,n,2)).astype('f')
        ix,iy=(x*n).astype('i'),(y*n).astype('i')
        nearest=np.full_like(x,10)
        second=nearest.copy()
        for dx in (-1,0,1):
            for dy in (-1,0,1):
                points=pts[(iy+dy)%n,(ix+dx)%n]
                r=(x*n-ix-dx-points[:,:,0])**2+(y*n-iy-dy-points[:,:,1])**2
                second=np.minimum(second,np.maximum(nearest,r))
                nearest=np.minimum(nearest,r)
        vein=np.exp(-11*(np.sqrt(second)-np.sqrt(nearest))).astype('f')
        height=.17*cloud-.49*vein+.042*fine
        color=.91-.19*vein+.048*fine+.045*cloud
        rough=.79+.19*vein+.12*cloud+.061*fine
        cavities=.32*vein
    else:
        velvet=family=='Velour'
        freq=231 if velvet else 123
        warp=np.sin(tau*(x*freq+.11*cloud))
        weft=np.sin(tau*(y*freq+.15*cloud))
        weave=warp*weft+.25*(warp+weft)
        pile=noise(196,287)*.61+.39*fine
        height=(.081 if velvet else .22)*weave+.082*pile
        color=.84+.075*cloud+.092*pile+(.055 if velvet else .16)*weave
        rough=.894+.088*pile+.053*cloud+.05*weave
        cavities=.19*np.maximum(0,-weave)
    # Tiling central differences build tangent-space +Y (OpenGL) normals.
    dx,dy=[(np.roll(height,1,k)-np.roll(height,-1,k))*.55 for k in (1,0)]
    normal=np.stack((dx,dy,np.ones_like(x)),-1)/np.sqrt(1+dx*dx+dy*dy)[:,:,None]
    # Multi-scale horizon approximation. Concavities occlude more than ridges.
    for d in (1,4,13):
        adjacent=sum(np.roll(height,s*d,k) for k in (0,1) for s in (-1,1))*.25
        cavities+=np.maximum(0,adjacent-height)*(.22/np.sqrt(d))
    blobs=[encode(family+'_base',color[:,:,None]*tint),
           encode(family+'_normal',normal*.5+.5),
           encode(family+'_orm',np.stack((1-cavities,rough,metal),-1))]
    print(f'PBR {family} {w}x{h} albedo + normal + ORM: {sum(map(len,blobs))} bytes')
    return blobs


def baked_contacts(doc,binary,append,asset):
    """Bake short-range visibility on the evaluated mesh after bevels.

    The texture AO accounts for pores. Vertex colour supplies the larger-scale
    shadow between adjacent pieces of trim and inside equipment recesses.
    Do not put movable props or replicated prototype coordinates in room BVHs.
    """
    radius={'golden_hall_v1':.34,'pro_studio_v1':.13,
            'concert_harp_v1':.055,'mic_xy_v1':.021, 'tubular_bells_v1':.059,
            'concert_cello_v1':.033, 'concert_flute_v1':.013,
            'gamelan_saron_v1':.034, 'bamboo_jegog_v1':.055,
            'taiko_drum_v1':.036, 'ceremonial_gong_v1':.062}[asset]
    def read(attr,count):
        a=doc['accessors'][attr]
        view=doc['bufferViews'][a['bufferView']]
        offset=view.get('byteOffset',0)+a.get('byteOffset',0)
        dtype=np.dtype({5126:'<f4',5125:'<u4',5123:'<u2',5121:'u1'}[a['componentType']])
        return np.ndarray((a['count'],count),dtype,buffer=binary,offset=offset,
                          strides=(view.get('byteStride',count*dtype.itemsize),dtype.itemsize)).copy()
    parts=[]
    points=[]
    faces=[]
    start=0
    for node in doc['nodes']:
        if 'mesh' not in node or 'EXT_mesh_gpu_instancing' in node.get('extensions',{}):
            continue
        for prim in doc['meshes'][node['mesh']]['primitives']:
            name=doc['materials'][prim['material']]['name']
            if name not in FAMILY and name!='Ebony':
                continue
            attrs=prim['attributes']
            pt=read(attrs['POSITION'],3)
            normals=read(attrs['NORMAL'],3)
            triangles=read(prim['indices'],1).astype('i').reshape(-1,3)+start
            points.append(pt)
            faces.append(triangles)
            parts.append((attrs,pt,normals))
            start+=len(pt)
    tree=BVHTree.FromPolygons(np.vstack(points).tolist(),np.vstack(faces).tolist(),all_triangles=True)
    # Opposite cosine-weighted pairs eliminate the first-order directional bias.
    angles=np.arange(8)*np.pi/4
    for attrs,pt,normal in parts:
        axes=np.zeros_like(normal)
        axes[:,0]=1.
        axes[np.abs(normal[:,0])>.9]=[0,1,0]
        u=np.cross(normal,axes)
        u/=np.maximum(1e-7,np.linalg.norm(u,axis=1,keepdims=True))
        v=np.cross(normal,u)
        origins=(pt+normal*radius*.0075).tolist()
        value=np.ones(len(pt),dtype='f')
        for k,a in enumerate(angles):
            cross=.88 if k%2 else .55
            rays=(normal*np.sqrt(1-cross**2)+cross*(u*np.cos(a)+v*np.sin(a))).tolist()
            depth=np.fromiter((tree.ray_cast(o,d,radius)[3] or radius
                               for o,d in zip(origins,rays)),dtype='f',count=len(pt))
            value-=.68/len(angles)*(1-depth/radius)**1.65
        rgba=np.full((len(pt),4),255,dtype='uint8')
        rgba[:,:3]=np.rint(value[:,None]*255)
        attrs['COLOR_0']=len(doc['accessors'])
        doc['accessors'].append({'bufferView':append(rgba.tobytes()),'componentType':5121,
                                 'normalized':True,'count':len(pt),'type':'VEC4'})
    print(f'PBR {asset} contact AO: {start} vertices, {start*len(angles)} rays')


def timeline():
    """Original 1024px emissive edit display with clip envelopes and peak meters."""
    a=np.full((548,1024,3),[18,23,29],dtype='f')
    rng=np.random.default_rng(81492)
    palette=np.array([[77,168,188],[77,168,188],[140,119,191],[142,109,182],
                      [70,151,143],[65,163,161],[192,139,86],[181,99,92],[89,134,182],[82,124,176]])
    a[:39]=[45,49,53]
    a[40:68]=[28,34,41]
    a[69:519,158:935]=[36,43,48]
    for j in range(89):
        x=159+j*9
        a[59 if j%4 else 49:519,x,:]+=9 if j%4 else 23
        if not j%4:
            a[45:49,x:x+4]=[156,166,168]
    for k in range(6):
        a[8:31,21+k*33:47+k*33]=[66,74,79]
        a[16:23,29+k*33:40+k*33]=[143,185,152] if k==2 else [166,178,188]
    a[5:32,401:630]=[14,21,24]
    # Seven-segment transport, in bars / beats / ticks.
    for i,digit in enumerate([0,0,3,0,2,0,4,8,0]):
        x=422+i*18+(i>=3)*12+(i>=5)*12
        for bit,(l,t,w,h) in enumerate([(0,0,10,2),(9,0,2,9),(9,9,2,9),
                                         (0,16,10,2),(0,9,2,9),(0,0,2,9),(0,8,10,2)]):
            if [63,6,91,79,102,109,125,7,127,111][digit] & (1<<bit):
                a[10+t:10+t+h,x+l:x+l+w]=[115,213,197]
    for i,color in enumerate(palette):
        top=70+45*i
        a[top:top+43,:152]=[47,52,58]
        a[top:top+43,0:6]=color
        a[top+6:top+11,15:38+rng.integers(21,59)]=[146,159,167]
        a[top+28:top+33,12:138]=[27,32,38]
        a[top+25:top+36,83+i%3*6:93+i%3*6]=[156,158,162]
        a[top+5:top+18,124:141]=color*.88
        a[top+43:top+45,157:936]=[15,19,24]
        for j in range(3):
            left=162+252*j+rng.integers(0,5)*9
            width=int(rng.integers(12,26)*9)
            if (j,i) in ((1,6),(0,3),(2,9)):
                continue
            a[top+1:top+42,left:left+width]=color*.61
            a[top+1:top+6,left:left+width]=color
            for x in range(width):
                height=int(1+13*np.exp(-.085*(x%(24+2*i)))*rng.uniform(.38,1.28))
                a[top+24-height:top+24+height,left+x]=color*1.43
    for i in range(8):
        x=947+i*9
        a[79:510,x:x+6]=[30,41,45]
        for k in range(int(rng.integers(31,62))):
            a[508-k*7:513-k*7,x:x+6]=[241,177,59] if k>51 else [88,182,137]
    a[45:520,543:546]=[250,236,209]
    a[526:539,159:613]=[77,87,96]
    return encode('Multitrack',a[::-1]/255)


def pack(path):
    """Attach explicitly packed ORM/AO maps without relying on exporter node heuristics."""
    data=path.read_bytes()
    end=20+struct.unpack_from('<I',data,12)[0]
    doc=json.loads(data[20:end])
    binary=bytearray(data[end+8:])
    maps={}
    def append(blob):
        i=len(doc['bufferViews'])
        doc['bufferViews'].append({'buffer':0,'byteOffset':len(binary),'byteLength':len(blob)})
        binary.extend(blob)
        binary.extend(b'\0'*(-len(binary)%4))
        return i
    def texture(label,blob):
        idx=len(doc.setdefault('images',[]))
        doc['images'].append({'name':label,'mimeType':'image/jpeg','bufferView':append(blob)})
        tex=len(doc.setdefault('textures',[]))
        doc['textures'].append({'source':idx,'name':label})
        return tex

    for mat in doc['materials']:
        name=mat['name']
        family=FAMILY.get(name)
        if name=='LCD':
            screen=texture('Multitrack',timeline())
            mat['pbrMetallicRoughness']['baseColorTexture']={'index':screen}
            mat['emissiveTexture']={'index':screen}
        if name=='Glass':
            mat['alphaMode']='BLEND'
            mat['pbrMetallicRoughness']['baseColorFactor'][3]=.15
        if family:
            if family not in maps:
                maps[family]=[texture(family+'_'+role,blob) for role,blob in zip(('base','normal','orm'),bake(family))]
            base,normal,orm=maps[family]
            p=mat['pbrMetallicRoughness']
            p['baseColorTexture']={'index':base}
            p['metallicRoughnessTexture']={'index':orm}
            mat['occlusionTexture']={'index':orm,'strength':.93}
            mat['normalTexture']={'index':normal,'scale':NORMAL[family]}
        if path.stem in ('taiko_drum_v1','ceremonial_gong_v1'):
            continue  # Dry oiled wood, no lacquer over the grain.
        if name in ('Oak','Rosewood','Walnut','Spruce','Teak','Glass'):
            coat=.82 if name=='Rosewood' else .28 if name=='Glass' else .32
            mat.setdefault('extensions',{})['KHR_materials_clearcoat']={
                'clearcoatFactor':coat,'clearcoatRoughnessFactor':.216 if name!='Glass' else .226}
            if family:
                mat['extensions']['KHR_materials_clearcoat']['clearcoatRoughnessTexture']={'index':orm}
            if 'KHR_materials_clearcoat' not in doc.setdefault('extensionsUsed',[]):
                doc['extensionsUsed'].append('KHR_materials_clearcoat')
        if name in ('Velvet','Silk'):
            mat.setdefault('extensions',{})['KHR_materials_sheen']={
                'sheenColorFactor':[.23,.054,.046], 'sheenRoughnessFactor':.79}
            if 'KHR_materials_sheen' not in doc.setdefault('extensionsUsed',[]):
                doc['extensionsUsed'].append('KHR_materials_sheen')
    for mesh in doc['meshes']:
        for primitive in mesh['primitives']:
            name=doc['materials'][primitive['material']]['name']
            if name in FAMILY and 'TEXCOORD_0' not in primitive['attributes']:
                raise ValueError(f'{mesh["name"]}: missing UV on {name}')
    baked_contacts(doc,binary,append,path.stem)
    doc['buffers'][0]['byteLength']=len(binary)
    header=json.dumps(doc,separators=(',',':')).encode()
    header+=b' '*(-len(header)%4)
    out=struct.pack('<4sIII4s',b'glTF',2,28+len(header)+len(binary),len(header),b'JSON')
    path.write_bytes(out+header+struct.pack('<I4s',len(binary),b'BIN\0')+binary)
    return doc
