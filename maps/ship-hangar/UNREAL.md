# Ship Hangar in Unreal Engine

The Unreal project is an editable copy of the hangar. Every floor, wall, ceiling, and hull has its own texture. Replace that PNG to change the surface.

## Open and edit

1. Install Unreal Engine 5.8. Enable the Python Editor Script Plugin if the project does not enable it on open.
2. Run the exporter from the Imaginarium checkout. It fills the project with the current hangar meshes and textures.

   ```powershell
   python maps/ship-hangar/export_unreal.py
   ```

3. Open `maps/ship-hangar/unreal/ShipHangar/ShipHangar.uproject`. The first open imports the meshes, builds one material instance per surface, and saves the level.
4. Open **Content/ShipHangar/Maps/ShipHangar**.

To put your own art on a surface, replace the matching PNG in `Content/ShipHangar/Textures`, then right-click that texture in the Content Browser and choose **Reimport**. `hall_floor.png` is the atrium floor. `hull_white.png` is the white ships. `cap_hull.png` is the capital ship. The material instance is `MI_` plus that same name, and its **Albedo** parameter is the texture.

The hangar coordinates are metres. Unreal places the imported meshes at the origin, and the glTF importer turns metres into centimetres. Save the level after you move a mesh.

## Rebuild the DD2 map

The Unreal project does not write the DD2 pak. Texture changes made here stay in Unreal until you copy the PNG back into a hangar build. Close Dragon’s Dogma 2 and run `python build_yard.py` from `DD2SceneKit/concept/staging/ship-hangar` when you want a new game pak from the Python sources.
