"""Build native static meshes from Winter Court GLBs using UE 5.8 Interchange."""
import json
import os
from pathlib import Path
import unreal as u

PROJECT = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
SOURCE = PROJECT/'SourceArt'
ASSETS = u.get_editor_subsystem(u.EditorAssetSubsystem)
LIBRARY = u.StaticMeshEditorSubsystem.get_default_object()


def make_pipeline():
    p = u.InterchangeGenericAssetsPipeline()
    p.asset_type_sub_folders = False
    p.scene_name_sub_folder = False
    p.use_source_name_for_asset = True
    p.material_pipeline.import_materials = False
    p.mesh_pipeline.generate_lightmap_u_vs = False
    p.mesh_pipeline.build_nanite = False
    p.mesh_pipeline.collision = False
    p.mesh_pipeline.build_reversed_index_buffer = False
    props = p.common_meshes_properties
    props.recompute_normals = False
    props.recompute_tangents = True
    props.remove_degenerates = False
    props.use_full_precision_u_vs = True
    props.use_high_precision_tangent_basis = True
    return p


def import_all():
    scene = json.loads((SOURCE/'scene.json').read_bytes())
    manager = u.InterchangeManager.get_interchange_manager_scripted()
    pipeline = make_pipeline()
    args = u.ImportAssetParameters()
    args.is_automated = True
    args.override_pipelines = [u.SoftObjectPath(pipeline.get_path_name())]
    items = scene['meshes']
    limit = int(os.getenv('WC_LIMIT', '0'))
    if limit:
        items = items[:limit]
    built = []
    for index, s in enumerate(items, 1):
        key = s['name']
        folder = '/Game/WinterCourt/Meshes/' + s['group']
        path = folder+'/'+key
        loaded = ASSETS.does_asset_exist(path)
        if loaded:
            obj = ASSETS.load_asset(path)
        else:
            src = manager.create_source_data(str(SOURCE/s['file']))
            result = manager.import_asset(folder, src, args)
            assert result and len(result)==1 and isinstance(result[0],u.StaticMesh), (key,result)
            obj = result[0]
        assert obj.get_path_name().split('.')[0] == path, (path, obj.get_path_name())
        settings = LIBRARY.get_lod_build_settings(obj,0)
        assert settings.use_full_precision_u_vs and settings.use_high_precision_tangent_basis, (path,settings)
        count = obj.get_num_triangles(0)
        if count != s['triangles']:
            print('WC: TRIANGLE CHECK', key, count, s['triangles'])
        assert count > 0, key
        if not loaded:
            body = obj.get_editor_property('body_setup')
            body.set_editor_property('collision_trace_flag', u.CollisionTraceFlag.CTF_USE_COMPLEX_AS_SIMPLE)
            assert ASSETS.save_loaded_asset(obj, False), path
        bounds = obj.get_bounding_box()
        built.append(dict(name=key,path=path,triangles=count,
                          bounds=[list(bounds.min.to_tuple()),list(bounds.max.to_tuple())]))
        if index < 3 or index%20==0:
            print('WC: Mesh',index,'of',len(items),path,count)
    (PROJECT/'Saved'/'Meshes.json').write_text(json.dumps(built,indent=1))
    print('WC: Meshes built',len(built),sum(m['triangles'] for m in built))


if __name__ == '__main__':
    import_all()
