# Dependencies

Use the Steam edition of Dragon’s Dogma 2 and a compatible REFramework build. `runtime-assets.json` records the file layout and byte sizes observed in the reference installation. Its entries include both Main water options and their fallback materials, painted foliage, character previews, and the local gameplay resource packs.

- **Main map.** The map runtime expects loose resources under `natives/stm/concept_zones/main/`, plus `ConceptZones_MainFloor.pak` and `ConceptZones_PaintedFoliage_main.pak` under `pak_mods/`. The Main floor archive contains the Main terrain collider, composite collider, and floor prefab. A local build of that archive is stored under the ignored `.local/pak_mods/` directory when prepared from the reference installation.
- **Gameplay libraries.** Flight and several animation probes use NickCore’s motion helper. Concept Zones uses SharedCore functions. The ice, fire, and related gameplay probes use DragonCore. Install the libraries from their original distributions and use the versioned native assets that match the scripts.
- **Optional gameplay resources.** The CoH experiments use the corresponding effect data and add-on. Bard, geomancer, flight, and orbital effects use their dedicated motion or effect packs. The inventory identifies the installed pack filenames so they can be matched to the original distribution or an authorized build.

The source snapshot contains the Lua and JSON payload. Game files and binary asset packs are separate dependencies. Review the provenance of any binary before adding it to a public release. The verification command checks availability and sizes. A clean-room play test is still needed to confirm that the complete set works together.
