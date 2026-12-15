"""Reopen the saved map in a separate UE process and compare it with the GLBs."""
import json
import math
from pathlib import Path
import struct
import unreal as u

PROJECT = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
SOURCE = PROJECT/'SourceArt'
BASE = '/Game/WinterCourt'
MAP = BASE+'/Maps/WinterCourt'


def bounds(file):
    with file.open('rb') as f:
        magic,version,_,length,chunk=struct.unpack('<4sIII4s',f.read(20))
        assert magic==b'glTF' and version==2 and chunk==b'JSON', file
        d=json.loads(f.read(length))
    shape=d['meshes'][0]['primitives'][0]
    attr=d['accessors'][shape['attributes']['POSITION']]
    def xyz(v):
        return (v[0]*100,v[2]*100,v[1]*100)
    return xyz(attr['min']),xyz(attr['max'])


def validate(scene):
    world=u.EditorLoadingAndSavingUtils.load_map(MAP)
    assert world and world.get_path_name().split('.')[0]==MAP
    actors=u.get_editor_subsystem(u.EditorActorSubsystem).get_all_level_actors()
    by_type=lambda t: [a for a in actors if isinstance(a,t)]
    meshes=by_type(u.StaticMeshActor)
    cameras=by_type(u.CameraActor)
    lights=by_type(u.PointLight)
    assert len(meshes)==len(scene['meshes']), len(meshes)
    assert len(cameras)==len(scene['cameras']), len(cameras)
    assert len(lights)==len(scene['lights']), len(lights)
    for cls in (u.DirectionalLight,u.SkyAtmosphere,u.SkyLight,u.ExponentialHeightFog,u.PlayerStart):
        assert len(by_type(cls))==1, cls
    specs={r['name']:r for r in scene['meshes']}
    editor=u.StaticMeshEditorSubsystem.get_default_object()
    total=0
    for actor in meshes:
        c=actor.static_mesh_component
        mesh=c.static_mesh
        key=mesh.get_name()
        spec=specs.pop(key)
        assert c.get_material(0).get_name()=='MI_'+spec['material'],key
        assert mesh.get_num_triangles(0)==spec['triangles'], key
        total+=spec['triangles']
        setting=editor.get_lod_build_settings(mesh,0)
        assert setting.use_full_precision_u_vs and setting.use_high_precision_tangent_basis, key
        assert mesh.get_editor_property('body_setup').get_editor_property('collision_trace_flag')==u.CollisionTraceFlag.CTF_USE_COMPLEX_AS_SIMPLE, key
        box=mesh.get_bounding_box()
        lo,hi=bounds(SOURCE/spec['file'])
        for actual,wanted in [(box.min.to_tuple(),lo),(box.max.to_tuple(),hi)]:
            assert max(abs(a-b) for a,b in zip(actual,wanted))<.03,(key,actual,wanted)
    assert not specs
    art={m['texture'] for m in scene['materials'].values() if m.get('texture')}
    for path in art:
        src=SOURCE/path
        with src.open('rb') as f:
            expected=struct.unpack('>II',f.read(24)[16:24])
        tex=u.load_asset(BASE+'/Artwork/'+src.stem)
        assert isinstance(tex,u.Texture2D),path
        assert (tex.blueprint_get_size_x(),tex.blueprint_get_size_y())==expected, path
        assert tex.get_editor_property('srgb') and tex.get_editor_property('max_texture_size')==0
        assert tex.get_editor_property('compression_settings')==u.TextureCompressionSettings.TC_EDITOR_ICON
        assert tex.get_editor_property('lossy_compression_amount')==u.TextureLossyCompressionAmount.TLCA_NONE
        assert not tex.get_editor_property('compression_no_alpha')
    print('WC: REOPEN VERIFIED',len(meshes),'meshes',total,'triangles',len(art),
          'original-size artworks',len(cameras),'cameras',len(lights),'point lights')


if __name__=='__main__':
    validate(json.loads((SOURCE/'scene.json').read_bytes()))
