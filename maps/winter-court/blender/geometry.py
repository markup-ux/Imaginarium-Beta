"""Read the static Winter Court GLBs directly into editable Blender meshes.

The source contains one identity node per file. Keep per-corner normals and
UVs, and weld positions within each authored part. The two sides of a thin
surface get their own topology so Blender keeps both sets of triangles.
"""
import json
from pathlib import Path
import struct

import bpy
import numpy as np


def load_glb(path: Path):
    with path.open('rb') as stream:
        magic, version, size, n, code = struct.unpack('<4sIII4s', stream.read(20))
        if (magic, version, size, code) != (b'glTF', 2, path.stat().st_size, b'JSON'):
            raise ValueError(f'Invalid GLB header in {path}')
        doc = json.loads(stream.read(n))
        length, code = struct.unpack('<I4s', stream.read(8))
        blob = stream.read(length)
        if code != b'BIN\x00' or length != len(blob):
            raise ValueError(f'Invalid binary buffer in {path}')
    node, = doc['nodes']
    if any(k in node for k in ('matrix', 'rotation', 'translation', 'scale')):
        raise ValueError(f'Bake all GLB transforms before importing {path}')
    primitive, = doc['meshes'][node['mesh']]['primitives']
    if primitive.get('mode', 4) != 4:
        raise ValueError(f'Expected triangles in {path}')

    def data(index):
        accessor = doc['accessors'][index]
        view = doc['bufferViews'][accessor['bufferView']]
        offset = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
        dtype = np.dtype({5126: '<f4', 5125: '<u4', 5123: '<u2'}[accessor['componentType']])
        columns = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3}[accessor['type']]
        stride = view.get('byteStride', columns*dtype.itemsize)
        return np.ndarray((accessor['count'], columns), dtype, buffer=blob, offset=offset,
                          strides=(stride, dtype.itemsize))

    attrs = primitive['attributes']
    points, normals, uv = [data(attrs[k]) for k in ('POSITION', 'NORMAL', 'TEXCOORD_0')]
    idx = (data(primitive['indices']).ravel() if 'indices' in primitive
           else np.arange(len(points), dtype=np.uint32))
    if not len(idx) or len(idx)%3 or idx.max() >= len(points):
        raise ValueError(f'Invalid triangles in {path}')
    if len(normals) != len(points) or len(uv) != len(points):
        raise ValueError(f'Missing vertex attributes in {path}')
    if not all(np.isfinite(a).all() for a in (points, normals, uv)):
        raise ValueError(f'Non-finite values in {path}')
    return points, normals, uv, idx


def xyz(a):
    result = np.ascontiguousarray(a[:, [0, 2, 1]])
    result[:, 1] *= -1
    result[result == 0] = 0  # Canonicalize IEEE negative zero for exact welding.
    return result


def rows(a):
    return np.ascontiguousarray(a).view(np.dtype((np.void, a.dtype.itemsize*a.shape[1]))).ravel()


def topology(points, indices):
    # Welding is exact and local to one object, with no proximity threshold.
    _, unique, inverse = np.unique(rows(points), return_index=True, return_inverse=True)
    vertices = points[unique]
    faces = inverse[indices].astype(np.int32).reshape(-1, 3)
    ordered = np.sort(faces, axis=1)
    singular = ((ordered[:, 0] == ordered[:, 1]) | (ordered[:, 1] == ordered[:, 2]))
    _, keep = np.unique(rows(ordered), return_index=True)
    repeat = np.ones(len(faces), dtype=bool)
    repeat[keep] = False
    repeat &= ~singular
    # The usual duplicate is an explicitly authored reverse winding. Keep
    # those faces together as a second editable surface with its own normals.
    if repeat.any():
        shell, remap = np.unique(faces[repeat].ravel(), return_inverse=True)
        faces[repeat] = len(vertices)+remap.reshape(-1, 3)
        vertices = np.concatenate((vertices, vertices[shell]))
        again = np.flatnonzero(repeat)
        _, first = np.unique(rows(ordered[repeat]), return_index=True)
        repeat[again[first]] = False
    isolate = singular | repeat
    if isolate.any():
        extra = vertices[faces[isolate].ravel()]
        faces[isolate] = len(vertices)+np.arange(len(extra)).reshape(-1, 3)
        vertices = np.concatenate((vertices, extra))
    return vertices, faces


def make_object(path, name, mat, collection):
    points, normals, uv, idx = load_glb(path)
    vertices, faces = topology(xyz(points), idx)
    # Give pieces a useful local pivot. Leave axes that cross the origin
    # alone to avoid shifting fine geometry across large world coordinates.
    low, high = vertices.min(axis=0), vertices.max(axis=0)
    pivot = np.where(low*high > 0, np.round((low+high)*.5, 2), 0).astype('f')
    vertices -= pivot
    mesh = bpy.data.meshes.new(name)
    mesh.vertices.add(len(vertices))
    mesh.loops.add(len(idx))
    mesh.polygons.add(len(faces))
    mesh.vertices.foreach_set('co', vertices.ravel())
    mesh.loops.foreach_set('vertex_index', faces.ravel())
    mesh.polygons.foreach_set('loop_start', np.arange(0, len(idx), 3, dtype=np.int32))
    mesh.update(calc_edges=True)
    texcoords = uv[idx]
    texcoords[:, 1] = 1 - texcoords[:, 1]
    layer = mesh.uv_layers.new(name='UVMap', do_init=False)
    layer.uv.foreach_set('vector', texcoords.ravel())
    mesh.polygons.foreach_set('use_smooth', np.ones(len(faces), dtype=bool))
    mesh.normals_split_custom_set(xyz(normals)[idx])
    mesh.materials.append(mat)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    obj.location = pivot
    collection.objects.link(obj)
    return obj


def verify_object(path, obj):
    # Compare the complete corner stream after reopening the compressed
    # file. This catches winding, axis, texture orientation and pivot errors.
    points, _, uv, idx = load_glb(path)
    mesh = obj.data
    assert mesh.has_custom_normals and len(mesh.loops) == len(idx), obj.name
    assert len(mesh.polygons)*3 == len(idx), obj.name
    assert len(mesh.uv_layers) == 1 and mesh.uv_layers.active.name == 'UVMap', obj.name
    co = np.empty(len(mesh.vertices)*3, dtype='f')
    loops = np.empty(len(idx), dtype=np.int32)
    coords = np.empty(len(idx)*2, dtype='f')
    mesh.vertices.foreach_get('co', co)
    mesh.loops.foreach_get('vertex_index', loops)
    mesh.uv_layers.active.uv.foreach_get('vector', coords)
    world = co.reshape(-1, 3) + np.asarray(obj.location, dtype='f')
    assert np.allclose(world[loops], xyz(points)[idx], rtol=1e-6, atol=1e-5), obj.name
    source = uv[idx]
    source[:, 1] = 1 - source[:, 1]
    assert np.array_equal(coords.reshape(-1, 2), source), obj.name
    return len(idx)//3
