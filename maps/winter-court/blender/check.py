"""Reopen a saved scene in Blender, then check geometry, materials and cameras."""
import argparse
import hashlib
import json
import struct
from pathlib import Path
import sys
import bpy

sys.dont_write_bytecode = True
sys.path.insert(0,str(Path(__file__).resolve().parent))
from geometry import verify_object
from build import xyz, area_name


def check(root):
    data = json.loads((root/'scene.json').read_text(encoding='utf-8-sig'))
    scene = bpy.context.scene
    assert bpy.data.filepath and not bpy.data.libraries
    assert not any(bpy.utils.blend_paths(absolute=True, packed=False)), 'External file dependency'
    parts = {o.name:o for o in scene.objects if o.type=='MESH'}
    assert len(parts)==len(data['meshes'])
    assert {m.name for m in bpy.data.materials if m.users} == set(data['materials'])
    assert scene.unit_settings.scale_length==1 and scene.unit_settings.system=='METRIC'
    total = 0
    for src in data['meshes']:
        ob = parts[src['name']]
        key = src['material']
        assert ob.active_material == bpy.data.materials[key], ob.name
        assert ob.users_collection[0].name == area_name(src['group']), ob.name
        assert ob['Source'] == src['file'] and ob['Surface'] == key, ob.name
        assert not ob.modifiers and not ob.parent and not ob.hide_render, ob.name
        assert tuple(ob.rotation_euler) == (0,0,0) and tuple(ob.scale)==(1,1,1)
        n = verify_object(root/src['file'], ob)
        assert n == src['triangles'], ob.name
        total += n
    expected = {v['texture'] for v in data['materials'].values() if v.get('texture')}
    packed = {im['Source']: im for im in bpy.data.images if im.packed_file}
    assert set(packed) == expected
    for name,im in packed.items():
        content = im.packed_file.data
        for path in (im.filepath_raw,im.packed_files[0].filepath):
            assert path.replace('\\','/') == '//SourceArt/'+name, name
        assert tuple(im.size)==struct.unpack('>II',content[16:24]), name
        assert content == (root/name).read_bytes(), name
        assert hashlib.sha256(content).hexdigest()==im['SHA256'], name
        assert im.colorspace_settings.name=='sRGB', name
    for name,desc in data['materials'].items():
        mat = bpy.data.materials[name]
        if desc.get('texture'):
            nodes = mat.node_tree.nodes
            assert nodes['Packed original'].image==packed[desc['texture']], name
            assert nodes['Principled BSDF'].inputs['Base Color'].is_linked, name
        if name=='art_guest':
            assert mat.node_tree.nodes['Principled BSDF'].inputs['Alpha'].is_linked
    points = [ob for ob in scene.objects if 'Source light' in ob]
    assert len(points)==len(data['lights'])
    for ob in points:
        row = data['lights'][ob['Source light']-1]
        assert (ob.location-xyz(row['position'])).length < 1e-5
        assert abs(ob.data.energy-row['energy']) < 1e-3
    marks = {m.frame:m.camera for m in scene.timeline_markers}
    assert len(marks)==len(data['cameras'])==scene.frame_end
    for frame,row in enumerate(data['cameras'],1):
        cam = marks[frame]
        assert cam.type=='CAMERA' and cam.name.endswith(row['name'])
        assert (cam.location-xyz(row['eye'])).length<1e-5
        target = (xyz(row['target'])-cam.location).normalized()
        forward = cam.rotation_euler.to_matrix() @ xyz((0,-1,0))
        assert target.dot(forward)>.99999, cam.name
    assert scene.camera==marks[1]
    for item in data.get('rugs',[]):
        obj = parts[f'Rugs__rug_{item["id"]:02}']
        assert obj['Rug place']==item['place'] and obj['Rug ratio']==item['ratio']
    print('Verified',len(parts),'editable meshes,',f'{total:,}','triangles,',
          len(data['materials']),'materials,',len(packed),'original PNGs,',
          len(points),'source lights and',len(marks),'cameras.', flush=True)


if __name__=='__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--source',type=Path,default=Path('SourceArt'))
    args = cli.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
    check(args.source.resolve())
