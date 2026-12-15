"""Assemble the editable level from the native Winter Court assets."""
import json
import math
import sys
from pathlib import Path
import unreal as u

PROJECT = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
SOURCE = PROJECT/'SourceArt'
sys.path.insert(0, str(PROJECT/'Scripts'))
import surfaces

BASE = '/Game/WinterCourt'
MAP = BASE+'/Maps/WinterCourt'
ACTORS = u.get_editor_subsystem(u.EditorActorSubsystem)
ASSETS = u.get_editor_subsystem(u.EditorAssetSubsystem)
EDITOR = u.EditorLoadingAndSavingUtils


def vector(point):
    # UE glTF Interchange converts metres to cm and exchanges the Y and Z axes.
    x, y, z = point
    return u.Vector(100*x, 100*z, 100*y)


def rotation(eye, target):
    return u.MathLibrary.find_look_at_rotation(vector(eye),vector(target))


def place(cls, title, folder, point=(0,0,0), rot=None):
    obj = ACTORS.spawn_actor_from_class(cls,vector(point),rot or u.Rotator())
    assert obj, title
    obj.set_actor_label(title,True)
    obj.set_folder_path(folder)
    return obj


def set_sky():
    folder = 'Lighting/Sky'
    sun=place(u.DirectionalLight,'Low winter sun',folder,(-24,100,0),u.Rotator(pitch=-31,yaw=132,roll=0))
    source=sun.get_component_by_class(u.DirectionalLightComponent)
    source.set_mobility(u.ComponentMobility.MOVABLE)
    source.set_atmosphere_sun_light(True)
    source.set_light_color(u.LinearColor(1,.88,.74,1))
    source.set_intensity(10.0)
    source.set_light_source_angle(1.4)
    place(u.SkyAtmosphere,'Alpine air',folder)
    fill=place(u.SkyLight,'Skylight',folder,(0,83,0)).get_component_by_class(u.SkyLightComponent)
    fill.set_mobility(u.ComponentMobility.MOVABLE)
    fill.set_real_time_capture(True)
    fill.set_intensity(1.35)
    fog=place(u.ExponentialHeightFog,'Valley mist',folder,(0,-16,0))
    fc=fog.get_component_by_class(u.ExponentialHeightFogComponent)
    fc.set_editor_properties(dict(fog_density=.006, fog_height_falloff=.14,start_distance=3800.))


def lamps(lights):
    for n,s in enumerate(lights,1):
        lamp=place(u.PointLight,'%03d  %s'%(n,s['name']),'Lighting/'+s['group'],s['position'])
        comp=lamp.get_component_by_class(u.PointLightComponent)
        comp.set_mobility(u.ComponentMobility.MOVABLE)
        # Short-range fill at the authored emitters. The sun supplies shadows.
        comp.set_cast_shadows(False)
        comp.set_light_color(surfaces.linear(s['color']))
        comp.set_editor_property('intensity_units',u.LightUnits.LUMENS)
        comp.set_intensity(float(s['energy'])*9.0)
        comp.set_attenuation_radius(s['radius']*100.)
        comp.set_source_radius(min(19.0, s['radius']*2.25))
        comp.set_editor_property('max_draw_distance',max(4000.,s['radius']*550.))
        comp.set_editor_property('max_distance_fade_range',900.)


def viewpoints(shots):
    for n,s in enumerate(shots,1):
        cam=place(u.CameraActor,'%02d  %s'%(n,s['name']),'Cameras',s['eye'],
                  rotation(s['eye'],s['target']))
        lens=cam.get_component_by_class(u.CameraComponent)
        aspect=3440/1440
        lens.set_aspect_ratio(aspect)
        lens.set_field_of_view(math.degrees(2*math.atan(aspect*math.tan(math.radians(s['fov'])*.5))))
    place(u.PlayerStart,'Promenade start','Arrival',(0,1.3,93.6),u.Rotator(pitch=0,yaw=-90,roll=0))


def buildings(meshes, materials):
    total=0
    for index,s in enumerate(meshes,1):
        key=s['name']
        path=BASE+'/Meshes/'+s['group']+'/'+key
        mesh=ASSETS.load_asset(path)
        assert isinstance(mesh,u.StaticMesh), path
        count=mesh.get_num_triangles(0)
        assert count>0, key
        total+=count
        actor=place(u.StaticMeshActor,key.replace('__',' · ').replace('_',' '),'Architecture/'+s['group'])
        c=actor.static_mesh_component
        c.set_static_mesh(mesh)
        c.set_material(0,materials[s['material']])
        assert c.get_material(0)==materials[s['material']], key
        if (s['group']=='Snowfall' or s['material'].startswith('holiday_') or
                s['material'].startswith('flurry')):
            c.set_collision_enabled(u.CollisionEnabled.NO_COLLISION)
            c.set_cast_shadow(False)
        if index%100==0:
            print('WC: Placed',index,'/',len(meshes))
    return total


def assemble(scene):
    mats=surfaces.build(SOURCE,scene['materials'])
    w=EDITOR.new_blank_map(False)
    set_sky()
    viewpoints(scene['cameras'])
    lamps(scene['lights'])
    total=buildings(scene['meshes'],mats)
    ACTORS.clear_actor_selection_set()
    ok=EDITOR.save_map(w,MAP)
    assert ok,'Could not save '+MAP
    print('WC: Saved',MAP,len(scene['meshes']),'meshes',total,'triangles',
          len(scene['lights']),'lights',len(scene['cameras']),'cameras')


if __name__=='__main__':
    assemble(json.loads((SOURCE/'scene.json').read_bytes()))
