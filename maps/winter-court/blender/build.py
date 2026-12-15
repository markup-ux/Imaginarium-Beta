"""Build the native Winter Court scene in a fresh Blender background session."""
import argparse
from pathlib import Path
import sys
import json
import math
import time

import bpy
from mathutils import Vector

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from geometry import make_object
from surfaces import material, node, rgb


def xyz(p):
    return Vector((p[0], -p[2], p[1]))


def area_name(key):
    return key.replace('_', ' ')


def collection(parent, name, tint):
    c = bpy.data.collections.new(name)
    c.color_tag = f'COLOR_{tint:02d}'
    parent.children.link(c)
    return c


def world(scene):
    sky = scene.world = bpy.data.worlds.new('Winter sky')
    sky.use_nodes = True
    tree = sky.node_tree
    bg = tree.nodes.get('Background')
    bg.location = (130, 100)
    tree.nodes.get('World Output').location = (395, 100)
    direction = node(tree, 'ShaderNodeTexCoord', -890, 100, 'Sky direction')
    split = node(tree, 'ShaderNodeSeparateXYZ', -655, 100, 'Elevation')
    height = node(tree, 'ShaderNodeMath', -438, 100, 'Horizon')
    height.operation = 'ABSOLUTE'
    ramp = node(tree, 'ShaderNodeValToRGB', -196, 100, 'Alpine light')
    stops = ramp.color_ramp.elements
    stops[0].color = (.92,.775,.64,1)
    stops.new(.12).color = (.33,.553,.83,1)
    stops.new(.43).color = (.105,.252,.551,1)
    stops[-1].color = (.03,.065,.21,1)
    tree.links.new(direction.outputs['Generated'], split.inputs[0])
    tree.links.new(split.outputs['Z'],height.inputs[0])
    tree.links.new(height.outputs[0],ramp.inputs['Fac'])
    tree.links.new(ramp.outputs[0],bg.inputs['Color'])
    return bg


def lamp(group, name, kind, pos, tone, watts, spread, target=None):
    d = bpy.data.lights.new(name,kind)
    d.energy = watts
    d.color = tone
    if kind=='AREA':
        d.shape = 'DISK'
        d.size = spread
    elif kind=='SUN':
        d.angle = spread
    else:
        d.shadow_soft_size = spread
    ob = bpy.data.objects.new(name,d)
    group.objects.link(ob)
    ob.location = xyz(pos)
    if target is not None:
        ob.rotation_euler = (xyz(target)-ob.location).to_track_quat('-Z','Y').to_euler()
    return ob


def lighting(scene, source):
    root = collection(scene.collection,'Lighting',3)
    rig = collection(root,'Sky and reflections',4)
    fixture_groups = {}
    for i,row in enumerate(source['lights'],1):
        g = row['group']
        if g not in fixture_groups:
            fixture_groups[g] = collection(root,'Lights  |  '+area_name(g),3)
        radius = row['radius']
        ob = lamp(fixture_groups[g], f'{i:03}  {row["name"]}', 'POINT',
                  row['position'], rgb(row['color']), row['energy'], max(.065,min(.64,radius*.054)))
        ob['Source light'] = i
        ob['Range in metres'] = radius
        if radius > 0:
            ob.data.use_custom_distance = True
            ob.data.cutoff_distance = radius
    bg = world(scene)
    sun = lamp(rig,'Winter sun','SUN',(-135,106,55),(1,.823,.615),3.75,.095,(0,0,0))
    moon = lamp(rig,'Silver rim','SUN',(55,110,-55),(.37,.615,1),.45,.20,(0,0,0))
    # Stepped lighting states for the daylight and blue-hour camera markers.
    night = next((n for n,cam in enumerate(source['cameras'],1)
                  if 'night' in cam['name'].lower()),None)
    for f,brightness,key,rim in ((1,.64,3.75,.45),(night,.076,.02,.72)):
        if not f:
            continue
        bg.inputs['Strength'].default_value = brightness
        sun.data.energy = key
        moon.data.energy = rim
        if night:
            for prop,path in ((bg.inputs['Strength'],'default_value'),(sun.data,'energy'),
                              (moon.data,'energy')):
                prop.keyframe_insert(data_path=path,frame=f)
                if f==1:
                    prop.keyframe_insert(data_path=path,frame=night-1)
    for x in (-85.8,85.8):
        owner = 'Library' if x<0 else 'Hall'
        tint = (.68,.823,1.) if x<0 else (1,.774,.568)
        lamp(rig,owner+' oculus','AREA',(x,24.83,-1),tint,2200,8,(x,10,0))
        for sign in (-1,1):
            lamp(rig,owner+' lancet','AREA',(x+14.97*sign,18.64,0),tint,860,6,(x,11,0))
        for xroom in (x-16,x,x+16):
            lamp(rig,owner+' terrace window','AREA',(xroom,18.6,-60.6),(.62,.816,1.),
                 840,5.8,(xroom,15.8,-54))
            for z in (-55,-45):
                lamp(rig,owner+' vault','AREA',(xroom,20.68,z),tint,550,6,(xroom,15.5,z))
    for sign in (-1,1):
        lamp(rig,'Canopy','AREA',(37*sign,25,-55),(.76,.87,1.),2960,12,(37*sign,15,-55))


def cameras(scene, source):
    group = collection(scene.collection,'Camera tour',6)
    scene.frame_start = 1
    scene.frame_end = len(source['cameras'])
    for frame,row in enumerate(source['cameras'],1):
        name = f'{frame:02}  {row["name"]}'
        lens = bpy.data.cameras.new(name)
        lens.sensor_fit = 'VERTICAL'
        lens.sensor_height = 24
        lens.lens = 12/math.tan(math.radians(row.get('fov',45))*.5)
        lens.clip_start, lens.clip_end = .035, 3000
        lens.passepartout_alpha = .94
        ob = bpy.data.objects.new(name,lens)
        group.objects.link(ob)
        ob.location = xyz(row['eye'])
        ray = xyz(row['target'])-ob.location
        ob.rotation_euler = ray.to_track_quat('-Z','Y').to_euler()
        lens.dof.focus_distance = ray.length
        scene.timeline_markers.new(row['name'],frame=frame).camera = ob
        if frame==1:
            scene.camera = ob
    scene.frame_set(1)


def studio(scene):
    scene.name = 'Winter Court'
    scene.unit_settings.system = 'METRIC'
    scene.unit_settings.length_unit = 'METERS'
    scene.render.engine = 'CYCLES'
    scene.cycles.samples = 48
    scene.cycles.max_bounces = 6
    scene.cycles.diffuse_bounces = 3
    scene.cycles.glossy_bounces = 3
    scene.cycles.transparent_max_bounces = 16
    scene.cycles.sample_clamp_indirect = 8
    scene.cycles.adaptive_threshold = .04
    scene.cycles.use_denoising = True
    scene.render.resolution_x = 2580
    scene.render.resolution_y = 1080
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = 'PNG'
    scene.render.image_settings.color_depth = '16'
    scene.render.image_settings.color_mode = 'RGB'
    scene.render.filepath = '//Renders/Winter Court '
    scene.view_settings.view_transform = 'AgX'
    scene.view_settings.look = 'AgX - Medium High Contrast'
    scene.view_settings.exposure = -.33
    fx = bpy.data.node_groups.new('Crystal lights','CompositorNodeTree')
    scene.compositing_node_group = fx
    fx.interface.new_socket(name='Image',in_out='OUTPUT',socket_type='NodeSocketColor')
    layers = node(fx,'CompositorNodeRLayers',-300,0,'Winter Court')
    glow = node(fx,'CompositorNodeGlare',30,0,'Lantern glow')
    glow.inputs['Type'].default_value = 'Fog Glow'
    glow.inputs['Threshold'].default_value = 1.75
    glow.inputs['Strength'].default_value = .26
    glow.inputs['Size'].default_value = .36
    out = node(fx,'NodeGroupOutput',360,0,'Final image')
    fx.links.new(layers.outputs['Image'],glow.inputs['Image'])
    fx.links.new(glow.outputs['Image'],out.inputs['Image'])
    for screen in bpy.data.screens:
        for area in screen.areas:
            for space in area.spaces:
                if space.type=='FILE_BROWSER' and space.params:
                    space.params.directory = b'/' * max(2,len(space.params.directory))
                    space.params.directory = b'//'
            if area.type=='VIEW_3D':
                view = area.spaces.active
                view.region_3d.view_perspective = 'CAMERA'
                view.overlay.show_overlays = False
                view.shading.type = 'SOLID'
                view.shading.color_type = 'TEXTURE'
                view.shading.show_cavity = True
                view.clip_start, view.clip_end = .04,3000
                view.region_3d.view_camera_zoom = 14


def build(root, output):
    if not bpy.app.background:
        raise RuntimeError('Start a fresh background Blender process to build Winter Court.')
    if output.exists():
        raise FileExistsError(f'Choose a fresh --output path to keep your edits: {output}')
    source = json.loads((root/'scene.json').read_text(encoding='utf-8-sig'))
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    studio(scene)
    mats = {k:material(k,v,root) for k,v in source['materials'].items()}
    rugs = {f'rug_{r["id"]:02}':r for r in source.get('rugs',[])}
    areas = {}
    for g in sorted({m['group'] for m in source['meshes']}):
        color = 4 if g.startswith(('Star','West')) else 2 if g.startswith(('Hearth','East')) else 5
        areas[g] = collection(scene.collection,area_name(g),color)
    start = time.monotonic()
    total = 0
    for i,src in enumerate(source['meshes'],1):
        file = (root/src['file']).resolve()
        if not file.is_relative_to(root):
            raise ValueError(src['file'])
        key = src['material']
        ob = make_object(file,src['name'],mats[key],areas[src['group']])
        ob['Source'] = src['file']
        ob['Surface'] = key
        ob['Area'] = area_name(src['group'])
        if key in rugs:
            for field in ('id','plan','place','ratio','w','d'):
                ob['Rug '+field] = rugs[key][field]
        if key.startswith('flurry'):
            ob.visible_shadow = False
        n = len(ob.data.polygons)
        assert n==src['triangles'],src['name']
        total += n
        if i%50==0:
            print(f'{i} parts, {total:,} faces in {time.monotonic()-start:.1f}s',flush=True)
    lighting(scene,source)
    cameras(scene,source)
    text = bpy.data.texts.new('Start here')
    text.write('WINTER COURT\n\nUse the timeline frames to visit these views.\n'
               'Toggle overlays with Shift Alt Z. Render the current camera with F12.\n'
               'Use the Outliner collections to isolate an area.\n'
               'The numbered rugs have independent materials and placement notes.\n'
               'The Source property on each mesh identifies its GLB in SourceArt.\n\n')
    for i,row in enumerate(source['cameras'],1):
        text.write(f'{i:02}    {row["name"]}\n')
    bpy.context.preferences.filepaths.save_version = 0
    output.parent.mkdir(parents=True,exist_ok=True)
    result = bpy.ops.wm.save_as_mainfile(filepath=str(output),compress=True,relative_remap=False)
    if 'FINISHED' not in result:
        raise RuntimeError(result)
    print(f'Saved {total:,} triangles to {output}',flush=True)


if __name__=='__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--source',type=Path,default=Path('SourceArt'))
    cli.add_argument('--output',type=Path,default=Path('Winter Court.blend'))
    args = cli.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
    build(args.source.resolve(),args.output.resolve())
