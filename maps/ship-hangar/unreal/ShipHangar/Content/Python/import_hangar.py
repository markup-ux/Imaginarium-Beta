"""Import Ship Hangar once, with one material instance per surface texture.

After the first open, replace a PNG under Content/ShipHangar/Textures and
right-click that texture in the Content Browser, then choose Reimport.
"""

import json
from pathlib import Path

import unreal


MARKER = "/Game/ShipHangar/Materials/M_HangarSurface"
LEVEL = "/Game/ShipHangar/Maps/ShipHangar"


def log(message):
    unreal.log(f"[Ship Hangar] {message}")


def project_file(*parts):
    return Path(unreal.Paths.project_dir()).joinpath(*parts)


def imported_assets(filename, destination):
    task = unreal.AssetImportTask()
    task.filename = str(filename)
    task.destination_path = destination
    task.automated = True
    task.save = True
    task.replace_existing = True
    unreal.AssetToolsHelpers.get_asset_tools().import_asset_tasks([task])
    assets = []
    for path in task.imported_object_paths:
        asset = unreal.EditorAssetLibrary.load_asset(path)
        if asset:
            assets.append(asset)
    if not assets:
        unreal.log_error(f"[Ship Hangar] Nothing imported from {filename}")
    return assets


def first_of(assets, kind):
    for asset in assets:
        if isinstance(asset, kind):
            return asset
    return None


def master_material():
    material = unreal.AssetToolsHelpers.get_asset_tools().create_asset(
        "M_HangarSurface", "/Game/ShipHangar/Materials", unreal.Material, unreal.MaterialFactoryNew()
    )
    sample = unreal.MaterialEditingLibrary.create_material_expression(
        material, unreal.MaterialExpressionTextureSampleParameter2D, -420, 0
    )
    sample.set_editor_property("parameter_name", "Albedo")
    unreal.MaterialEditingLibrary.connect_material_property(
        sample, "RGB", unreal.MaterialProperty.MP_BASE_COLOR
    )
    unreal.MaterialEditingLibrary.layout_material_expressions(material)
    unreal.MaterialEditingLibrary.recompile_material(material)
    unreal.EditorAssetLibrary.save_asset(material.get_path_name())
    return material


def material_instance(master, role, texture):
    factory = unreal.MaterialInstanceConstantFactoryNew()
    instance = unreal.AssetToolsHelpers.get_asset_tools().create_asset(
        f"MI_{role}", "/Game/ShipHangar/Materials", unreal.MaterialInstanceConstant, factory
    )
    unreal.MaterialEditingLibrary.set_material_instance_parent(instance, master)
    unreal.MaterialEditingLibrary.set_material_instance_texture_parameter_value(instance, "Albedo", texture)
    unreal.EditorAssetLibrary.save_asset(instance.get_path_name())
    return instance


def place(mesh):
    subsystem = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)
    return subsystem.spawn_actor_from_object(mesh, unreal.Vector(0.0, 0.0, 0.0))


def build():
    if unreal.EditorAssetLibrary.does_asset_exist(MARKER):
        log("Already imported. Replace a PNG in Content/ShipHangar/Textures and reimport it.")
        return
    roles = json.loads(project_file("Content", "ShipHangar", "roles.json").read_text(encoding="utf-8"))
    master = master_material()
    unreal.EditorLevelLibrary.new_level(LEVEL)
    placed = 0
    for record in roles:
        role = record["role"]
        texture = first_of(
            imported_assets(project_file("Content", "ShipHangar", "Textures", record["texture"]),
                            "/Game/ShipHangar/Textures"),
            unreal.Texture2D,
        )
        mesh = first_of(
            imported_assets(project_file("SourceArt", "Meshes", record["mesh"]), "/Game/ShipHangar/Meshes"),
            unreal.StaticMesh,
        )
        if texture is None or mesh is None:
            log(f"Skipped {role}")
            continue
        texture.set_editor_property("address_x", unreal.TextureAddress.TA_WRAP)
        texture.set_editor_property("address_y", unreal.TextureAddress.TA_WRAP)
        instance = material_instance(master, role, texture)
        mesh.set_material(0, instance)
        unreal.EditorAssetLibrary.save_loaded_asset(mesh)
        place(mesh)
        placed += 1
        log(role)
    unreal.EditorLevelLibrary.save_current_level()
    log(f"Ready. Open {LEVEL}. {placed} surfaces use their own Albedo texture.")


if __name__ == "__main__":
    build()
