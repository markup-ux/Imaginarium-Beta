"""Inventory and export scenes from a local Unreal Editor project."""

import json
import os
from pathlib import Path

import unreal


LEVELS = [name.strip() for name in os.environ["DD2_CONCEPT_LEVELS"].split(",")]
if not LEVELS or any(not name.startswith("/Game/") or name.endswith("/") for name in LEVELS):
    raise ValueError("Set DD2_CONCEPT_LEVELS to the level's /Game/... package path.")
if len({name.rsplit("/", 1)[-1].casefold() for name in LEVELS}) != len(LEVELS):
    raise ValueError("Export levels with duplicate package names into separate directories.")
OUTPUT = Path(os.environ["DD2_CONCEPT_EXPORT_DIR"])
OUTPUT.mkdir(parents=True, exist_ok=True)
EXPORT_GEOMETRY = os.environ.get("DD2_CONCEPT_EXPORT_GEOMETRY") == "1"
BAKE_MATERIALS = os.environ.get("DD2_CONCEPT_BAKE_MATERIALS") == "1"


def vector(value):
    return [value.x, value.y, value.z]


def component_row(component):
    mesh = component.get_editor_property("static_mesh")
    if not mesh:
        return None
    return {
        "component": component.get_name(),
        "mesh": mesh.get_path_name(),
        "collision": str(component.get_collision_enabled()),
        "instances": component.get_instance_count()
        if isinstance(component, unreal.InstancedStaticMeshComponent) else 1,
    }


def export_level(path, world, selected):
    if not selected:
        raise RuntimeError(f"No visible environment geometry found in {path}")
    destination = OUTPUT / (path.rsplit("/", 1)[-1] + ".glb")
    options = unreal.GLTFExportOptions()
    options.set_editor_property("bake_material_inputs", unreal.GLTFMaterialBakeMode.SIMPLE
                                if BAKE_MATERIALS else unreal.GLTFMaterialBakeMode.DISABLED)
    unreal.GLTFExporter.export_to_gltf(world, str(destination), options, set(selected))
    if not destination.is_file() or destination.stat().st_size < 20:
        raise RuntimeError(f"Unreal did not produce {destination.name}")
    return destination.name


def stage_dynamic_actor(actor, index, actor_subsystem):
    source = actor.get_dynamic_mesh_component()
    options = unreal.GeometryScriptCreateNewStaticMeshAssetOptions()
    mesh, outcome = unreal.GeometryScript_NewAssetUtils.create_new_static_mesh_asset_from_mesh(
        source.get_dynamic_mesh(), f"/Game/DD2ConceptExportStage/Part_{index:04d}", options
    )
    if not mesh or outcome != unreal.GeometryScriptOutcomePins.SUCCESS:
        raise RuntimeError(f"Could not convert dynamic actor {actor.get_actor_label()}")
    # The glTF exporter excludes transient actors even when explicitly selected.
    # These actors live in the copied staging level for the duration of the commandlet.
    temporary = actor_subsystem.spawn_actor_from_class(
        unreal.StaticMeshActor, actor.get_actor_location(), actor.get_actor_rotation(), False
    )
    temporary.set_actor_scale3d(actor.get_actor_scale3d())
    temporary.set_actor_label(actor.get_actor_label())
    component = temporary.get_editor_property("static_mesh_component")
    component.set_static_mesh(mesh)
    for i in range(source.get_num_materials()):
        material = source.get_material(i)
        if material:
            component.set_material(i, material)
    return temporary, {
        "component": component.get_name(), "mesh": mesh.get_path_name(),
        "collision": str(source.get_collision_enabled()), "instances": 1,
    }


levels = unreal.get_editor_subsystem(unreal.LevelEditorSubsystem)
actors = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)
report = {}
for path in LEVELS:
    try:
        if not levels.load_level(path):
            raise RuntimeError(f"Could not load {path}")
        rows = []
        selected = []
        failures = []
        for actor in actors.get_all_level_actors():
            components = []
            for component in actor.get_components_by_class(unreal.StaticMeshComponent):
                row = component_row(component)
                if row:
                    components.append(row)
            actor_class = actor.get_class().get_path_name()
            is_landscape = actor_class.startswith("/Script/Landscape.Landscape")
            if components or is_landscape:
                selected.append(actor)
            elif EXPORT_GEOMETRY and isinstance(actor, unreal.DynamicMeshActor):
                try:
                    temporary, row = stage_dynamic_actor(actor, len(rows), actors)
                    selected.append(temporary)
                    components.append(row)
                except Exception as exc:
                    failures.append({"actor": actor.get_actor_label(), "reason": str(exc)})
            rows.append({
                "name": actor.get_actor_label(),
                "class": actor_class,
                "position_cm": vector(actor.get_actor_location()),
                "static_meshes": components,
            })
        report[path] = {"actors": rows, "dynamic_export_failures": failures}
        unreal.log(f"[DD2 Concept] {path}: {len(rows)} actors")
        if EXPORT_GEOMETRY:
            editor = unreal.get_editor_subsystem(unreal.UnrealEditorSubsystem)
            report[path]["geometry"] = export_level(path, editor.get_editor_world(), selected)
    except Exception as exc:
        report[path] = {"error": str(exc)}
        unreal.log_error(str(exc))
    (OUTPUT / "inventory.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
