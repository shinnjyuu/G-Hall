"""Non-overlapping lightmap UVs for the evaluated glTF triangle soup.

Bevels, disjoint planks and thin reliefs have intentional breaks in UV0. Pair
two triangles on their longest common edge into a quad; give every other
triangle its own half-quad. Pack in whole pixels, reserving a dilation gutter.
A family of MultiMesh prototypes uses the same chart layout in distinct tiles.
"""
import math

import numpy as np


def islands(part):
    faces = part.faces
    corners = part.attr['POSITION'][faces]
    lengths = np.linalg.norm(np.roll(corners,-1,axis=1)-corners,axis=2)
    edge = lengths.argmax(axis=1)
    order = (edge[:,None]+np.arange(3))%3
    ids = np.take_along_axis(faces,order,axis=1).astype('int64')
    lengths = np.take_along_axis(lengths,order,axis=1)[:,1:]
    key = (np.minimum(ids[:,0],ids[:,1]) << 32) | np.maximum(ids[:,0],ids[:,1])
    idx = key.argsort()
    a,b = idx[:-1],idx[1:]
    matched = (key[a]==key[b]) & (ids[a,0]==ids[b,1])
    # Ignore non-manifold edges, including any repeated index degeneracies.
    matched &= np.r_[True,key[a[1:]] != key[a[:-1]]] & np.r_[key[b[1:]] != key[b[:-1]], True]
    a,b = a[matched],b[matched]
    parent = np.arange(len(faces))
    parent[b] = a
    owners,part.island = np.unique(parent,return_inverse=True)
    lengths[a] = np.maximum(lengths[a],lengths[b])
    shape = lengths[owners]
    part.corners = np.empty((len(faces),3,2),'f')
    part.corners[np.arange(len(faces))[:,None],order] = [[0,0],[1,1],[0,1]]
    part.corners[b] = 1-part.corners[b]
    turn = shape[:,1]>shape[:,0]
    shape[turn] = shape[turn,::-1]
    part.corners[turn[part.island]] = part.corners[turn[part.island],:,::-1]
    part.shape = shape


def shelves(sizes, width):
    # Each rectangle begins after its predecessor or below the tallest
    # rectangle in that shelf. No two charts can occupy the same texel.
    order = np.lexsort((-sizes[:,0],-sizes[:,1]))
    x = y = row = 0
    points = []
    for w,h in sizes[order].tolist():
        if w>width:
            return None, 10**9
        if x+w>width:
            x,y,row = 0,y+row,0
        row = max(row,h)
        points.append((x,y))
        x += w
    coords = np.empty_like(sizes)
    coords[order] = points
    return coords,y+row


def pack(parts, resolution, density, apply=False):
    groups = {}
    for p in parts:
        groups.setdefault(p.family,[]).append(p)
        # Spend density on visible stage planks, diffusers and console.
        factor = 1.35 if p.name.startswith(('Floor_Oak','Floor_Teak','Console_')) else 1
        # Avoid wasting the atlas on the outer walls and buried foundation.
        p.rects = np.clip(np.ceil(p.shape*density*factor),2,resolution//5).astype('i')+2
    fixed = groups.pop('')
    tiles = [p.rects for p in fixed]
    local = {}
    for family, prototypes in groups.items():
        sizes = np.concatenate([p.rects for p in prototypes])
        area = np.prod(sizes,axis=1).sum()
        side = max(int(sizes[:,0].max()),math.ceil(math.sqrt(area)))
        loc,h = shelves(sizes,side)
        local[family] = loc
        tiles.append(np.tile(np.array([side,h],'i'),(prototypes[0].count,1)))
    rects = np.concatenate(tiles)
    coords,height = shelves(rects,resolution)
    if not apply or height>resolution:
        return height
    cursor = 0

    def assign(p, offsets):
        # Avoid half-texel ties on the outer edge. Leave a full pixel of
        # extension, sampled bilinearly without mip bleeding.
        px = offsets[p.island,None,:] + 1.08 + p.corners*(p.rects[p.island,None,:]-2.16)
        p.uv2 = np.ascontiguousarray(px/resolution,dtype='f')
        assert (p.uv2>0).all() and (p.uv2<1).all()

    for p in fixed:
        assign(p,coords[cursor:cursor+len(p.rects)])
        cursor += len(p.rects)
    for family, prototypes in groups.items():
        offsets = coords[cursor:cursor+prototypes[0].count]
        cursor += len(offsets)
        i = 0
        for p in prototypes:
            assign(p,local[family][i:i+len(p.rects)])
            i += len(p.rects)
            p.offsets = np.ascontiguousarray(offsets/resolution,dtype='f')
            assert (p.uv2.max(axis=(0,1))+p.offsets.max(axis=0) < 1).all()
    assert cursor == len(rects)
    return height


def layout(parts,resolution):
    for p in parts:
        islands(p)
    lo,hi = 0.,240.
    for _ in range(10):
        trial = (lo+hi)/2
        if pack(parts,resolution,trial) <= resolution:
            lo = trial
        else:
            hi = trial
    if lo == 0:
        raise ValueError('Atlas too small')
    height = pack(parts,resolution,lo,True)
    assert height<=resolution
    print('GHALL UV2',sum(len(p.rects)*p.count for p in parts),'charts,',resolution,
          'width,',height,'rows,',round(lo,2),'texels/m', flush=True)


