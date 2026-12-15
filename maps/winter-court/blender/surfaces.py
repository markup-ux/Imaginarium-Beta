"""Shared Principled materials with editable procedural finishes and packed originals."""
from hashlib import sha256
import struct
import bpy


def linear(channel):
    return channel/12.92 if channel <= .04045 else ((channel+.055)/1.055)**2.4


def rgb(color):
    return tuple(linear(c) for c in color[:3])


def node(tree, kind, x, y, label):
    n = tree.nodes.new(kind)
    n.location = x, y
    n.label = label
    n.name = label
    return n


def artwork(root, source, tree, shader, name):
    path = (root/source).resolve()
    if not path.is_relative_to(root):
        raise ValueError(f'Artwork is outside SourceArt: {source}')
    image = next((item for item in bpy.data.images if item.get('Source') == source), None)
    if image is None:
        # Start with a file slot so the saved project never records the
        # machine-specific source path in the packed image metadata.
        raw = path.read_bytes()
        if raw[:8] != b'\x89PNG\r\n\x1a\n':
            raise ValueError(f'Expected a PNG for {path.name}')
        width,height = struct.unpack('>II',raw[16:24])
        image = bpy.data.images.new(path.name, width=width, height=height, alpha=True)
        image.source = 'FILE'
        image.filepath_raw = '//SourceArt/'+source.replace('\\','/')
        # Pack the exact source bytes, without any image buffer conversion.
        image.pack(data=raw, data_len=len(raw))
        image['Source'] = source
        image['SHA256'] = sha256(raw).hexdigest()
    uv = node(tree, 'ShaderNodeUVMap', -790, 300, 'Original UVs')
    uv.uv_map = 'UVMap'
    tex = node(tree, 'ShaderNodeTexImage', -550, 300, 'Packed original')
    tex.image = image
    tex.extension = 'EXTEND'
    tree.links.new(uv.outputs[0], tex.inputs['Vector'])
    tree.links.new(tex.outputs['Color'], shader.inputs['Base Color'])
    if shader.inputs['Emission Strength'].default_value > 0:
        tree.links.new(tex.outputs['Color'], shader.inputs['Emission Color'])
    if name=='art_guest' or image.channels == 4:
        tree.links.new(tex.outputs['Alpha'], shader.inputs['Alpha'])


def variation(tree, shader, key, base):
    stone = key in {'floor_marble', 'pearl', 'onyx', 'marble', 'alabaster'}
    wood = key in {'oak', 'walnut', 'bark', 'wood'} or key.endswith('_oak')
    snow = key in {'snow', 'drift', 'powder', 'ridge'}
    cloth = key.startswith('rug_') or key in {'runner','linen','sage','wine','indigo','rose','felt'}
    if not (stone or wood or snow or cloth):
        return
    tex = node(tree,'ShaderNodeTexCoord',-1190,260,'Object coordinates')
    scale = node(tree,'ShaderNodeVectorMath',-950,260,'Grain direction')
    scale.operation = 'MULTIPLY'
    scale.inputs[1].default_value = ((.54,.14,.22) if stone else
                                    (2,15,.55) if wood else
                                    (1,1,1) if snow else (85,94,68))
    tree.links.new(tex.outputs['Object'],scale.inputs[0])
    noise = node(tree,'ShaderNodeTexNoise',-700,260,'Natural variation')
    noise.inputs['Scale'].default_value = .49 if stone else .8
    noise.inputs['Detail'].default_value = 6 if stone else 3
    noise.inputs['Roughness'].default_value = .58
    noise.inputs['Distortion'].default_value = .25 if wood else .42
    tree.links.new(scale.outputs[0],noise.inputs['Vector'])
    tones = node(tree,'ShaderNodeValToRGB',-410,260,'Veins' if stone else 'Surface tones')
    ramp = tones.color_ramp
    ramp.interpolation = 'EASE'
    stops = ([(.25,.96),(.46,1.0),(.487,.84),(.494,.68),(.505,.97),(.69,1.02)]
             if stone else [(.31,.56),(.45,.79),(.58,1.09),(.82,.83)]
             if wood else [(.1,.91),(.85,1.03)] if snow else [(.12,.79),(.85,1.12)])
    ramp.elements.remove(ramp.elements[1])
    for i,(position, factor) in enumerate(stops):
        stop = ramp.elements.new(position) if i else ramp.elements[0]
        stop.position = position
        stop.color = (*(channel*factor for channel in base), 1.0)
    tree.links.new(noise.outputs['Fac'],tones.inputs['Fac'])
    tree.links.new(tones.outputs['Color'],shader.inputs['Base Color'])
    if stone:
        # Veining is visible under an uninterrupted polished face.
        shader.inputs['Coat Weight'].default_value = .32
        shader.inputs['Coat Roughness'].default_value = .145
    if cloth:
        shader.inputs['Sheen Weight'].default_value = .19


def material(key, desc, root):
    mat = bpy.data.materials.new(key)
    mat['Surface'] = key
    mat.use_nodes = True
    tree = mat.node_tree
    shader = tree.nodes.get('Principled BSDF')
    shader.location = (0,260)
    shader.label = key.replace('_',' ').title()
    out = tree.nodes.get('Material Output')
    out.location = (365,260)
    base = rgb(desc['color'])
    alpha = desc['color'][3] if len(desc['color'])>3 else 1.
    mat.diffuse_color = (*base,alpha)
    mat.metallic = float(desc.get('metallic',0.))
    mat.roughness = float(desc.get('roughness',.42))
    shader.inputs['Base Color'].default_value = mat.diffuse_color
    shader.inputs['Roughness'].default_value = mat.roughness
    shader.inputs['Metallic'].default_value = mat.metallic
    shader.inputs['Alpha'].default_value = alpha
    shader.inputs['Emission Color'].default_value = (*base,1.)
    shader.inputs['Emission Strength'].default_value = float(desc.get('emission',0.))

    if desc.get('texture'):
        artwork(root,desc['texture'],tree,shader,key)
    elif key in {'window', 'frostglass', 'annex_frostglass', 'lamp_cloche'} or key.endswith('_pane'):
        clear = node(tree,'ShaderNodeBsdfTransparent',0,610,'Through the glass')
        clear.inputs[0].default_value = (.95,.98,1,1)
        shader.inputs['Alpha'].default_value = 1.
        shader.inputs['Roughness'].default_value = .105
        shader.inputs['Metallic'].default_value = .83
        mix = node(tree,'ShaderNodeMixShader',360,480,'Glazing')
        out.location = (620,480)
        if key.endswith('_pane'):
            # The polished privacy film faces the street. Interior rays pass
            # through the opposite side without camera or distance scripting.
            geo = node(tree,'ShaderNodeNewGeometry',0,1030,'Face direction')
            tree.links.new(geo.outputs['Backfacing'],mix.inputs[0])
            tree.links.new(shader.outputs[0],mix.inputs[1])
            tree.links.new(clear.outputs[0],mix.inputs[2])
        else:
            fresnel = node(tree,'ShaderNodeFresnel',0,890,'Edge reflections')
            fresnel.inputs['IOR'].default_value = 1.46
            tree.links.new(fresnel.outputs[0],mix.inputs[0])
            tree.links.new(clear.outputs[0],mix.inputs[1])
            tree.links.new(shader.outputs[0],mix.inputs[2])
        tree.links.new(mix.outputs[0],out.inputs['Surface'])
    else:
        family = key.removeprefix('home_').removeprefix('annex_')
        variation(tree,shader,family,base)
    return mat
