"""Editable parent graphs, material instances and original-resolution sRGB artwork."""
import struct
import unreal as u

LIB = u.MaterialEditingLibrary
TOOLS = u.AssetToolsHelpers.get_asset_tools()
ASSETS = u.get_editor_subsystem(u.EditorAssetSubsystem)
BASE = '/Game/WinterCourt'


def linear(rgb):
    return u.LinearColor(*[(c / 12.92 if c <= 0.04045 else ((c+.055)/1.055)**2.4)
                          for c in rgb[:3]], 1.0)


def asset(folder, name, cls, factory):
    path = folder+'/'+name
    if ASSETS.does_asset_exist(path):
        obj = ASSETS.load_asset(path)
    else:
        obj = TOOLS.create_asset(name, folder, cls, factory())
    assert isinstance(obj,cls), path
    return obj


def image(file):
    with file.open('rb') as f:
        width,height,depth,channels = struct.unpack('>IIBB',f.read(26)[16:26])
    assert depth==8 and channels in (2,6), 'Check source format before importing '+str(file)
    folder = BASE+'/Artwork'
    path = folder+'/'+file.stem
    if ASSETS.does_asset_exist(path):
        obj = ASSETS.load_asset(path)
    else:
        task = u.AssetImportTask()
        # Keep reimport references relative. Interchange's PNG factory also
        # stores an absolute source ID, so use the native TextureFactory here.
        task.set_editor_properties(dict(filename=str(file),destination_path=folder,factory=u.TextureFactory(),
                                        automated=True,save=False,replace_existing=False))
        TOOLS.import_asset_tasks([task])
        obj, = [a for a in task.get_objects() if isinstance(a,u.Texture2D)]
    assert obj.get_path_name().split('.')[0] == path, obj
    obj.set_editor_properties(dict(
        compression_settings=u.TextureCompressionSettings.TC_EDITOR_ICON,
        compression_no_alpha=False, srgb=True, never_stream=True,
        max_texture_size=0, lod_bias=0, mip_gen_settings=u.TextureMipGenSettings.TMGS_NO_MIPMAPS,
        lossy_compression_amount=u.TextureLossyCompressionAmount.TLCA_NONE))
    assert ASSETS.save_loaded_asset(obj,False), path
    assert (obj.blueprint_get_size_x(),obj.blueprint_get_size_y()) == (width,height), path
    return obj


def master(kind):
    m = asset(BASE+'/Materials/Masters','M_'+kind, u.Material,u.MaterialFactoryNew)
    LIB.delete_all_material_expressions(m)
    m.set_editor_property('two_sided',True)
    if kind=='Glass':
        m.set_editor_property('blend_mode',u.BlendMode.BLEND_TRANSLUCENT)
        m.set_editor_property('translucency_lighting_mode',u.TranslucencyLightingMode.TLM_SURFACE_PER_PIXEL_LIGHTING)
    if kind=='Cutout':
        m.set_editor_property('blend_mode',u.BlendMode.BLEND_MASKED)
    def node(cls,x,y,**fields):
        n=LIB.create_material_expression(m,cls,x,y)
        if fields:
            n.set_editor_properties(fields)
        return n
    def factor(name,value,x,y):
        return node(u.MaterialExpressionScalarParameter,x,y,parameter_name=name,default_value=value)
    def pin(n,prop,output=''):
        assert LIB.connect_material_property(n,output,getattr(u.MaterialProperty,'MP_'+prop)),prop
    def product(a,b,x,y):
        n=node(u.MaterialExpressionMultiply,x,y)
        assert LIB.connect_material_expressions(a,'',n,'A')
        assert LIB.connect_material_expressions(b,'',n,'B')
        return n
    color=node(u.MaterialExpressionVectorParameter,-940,-440,parameter_name='Tint',default_value=u.LinearColor(1,1,1,1))
    if kind in ('Art','Cutout'):
        t=node(u.MaterialExpressionTextureSampleParameter2D,-950,-200,parameter_name='Artwork',
               texture=u.load_asset('/Engine/EngineResources/WhiteSquareTexture'))
        color=product(color,t,-635,-400)
        if kind=='Cutout':
            pin(t,'OPACITY_MASK','A')
    pin(color,'BASE_COLOR')
    pin(factor('Metallic',0.0,-315,-160),'METALLIC')
    pin(factor('Roughness',.45,-315,-20),'ROUGHNESS')
    if kind=='Glass':
        pin(factor('Opacity',.18,-315,345),'OPACITY')
    pin(product(color,factor('Glow',0.,-630,165),-315,150),'EMISSIVE_COLOR')
    LIB.recompile_material(m)
    assert ASSETS.save_loaded_asset(m,False)
    return m


def build(source, definitions):
    masters={k:master(k) for k in ('Surface','Glass','Art','Cutout')}
    textures,materials={},{}
    for key,s in definitions.items():
        file=s.get('texture')
        rgba=s['color']
        if file:
            if file not in textures:
                textures[file]=image(source/file)
            kind='Cutout' if key=='art_guest' else 'Art'
        else:
            kind='Glass' if rgba[3]<.999 else 'Surface'
        mat=asset(BASE+'/Materials/'+kind,'MI_'+key,u.MaterialInstanceConstant,u.MaterialInstanceConstantFactoryNew)
        LIB.set_material_instance_parent(mat,masters[kind])
        LIB.set_material_instance_vector_parameter_value(mat,'Tint',linear(rgba))
        for param,k in [('Metallic','metallic'),('Roughness','roughness'),('Glow','emission')]:
            LIB.set_material_instance_scalar_parameter_value(mat,param,float(s[k]))
        if file:
            LIB.set_material_instance_texture_parameter_value(mat,'Artwork',textures[file])
        if kind=='Glass':
            LIB.set_material_instance_scalar_parameter_value(mat,'Opacity',float(rgba[3]))
        LIB.update_material_instance(mat)
        assert ASSETS.save_loaded_asset(mat,False),key
        materials[key]=mat
    print('WC: Created',len(materials),'instances and',len(textures),'art textures.')
    return materials
