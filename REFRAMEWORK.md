# REFramework guide and credits

Press **Insert** in DD2 to open REFramework. **Script Generated UI** is the home of Lua mod panels. **Reset Scripts** reloads scripts. Leave an imported zone via **Return to ground** before resetting. **ScriptRunner**, **Object Explorer**, and **Developers Tools** are debugging interfaces. UI names can vary between versions.

## Main gameplay panels

- **Skill Maker** loads spell presets, edits skill nodes, and sets hotkeys. See [Scholar](SCHOLAR.md). Credit [alphaZomega](https://www.nexusmods.com/dragonsdogma2/mods/691).
- **VocationAndSkillBuilder** manages custom vocation and skill packs. The included local packs are **Gravity Magic** and **Rimefist**. The bundled example in the upstream distribution is **Ember Swordsman (Default)**. Credit [Bloodragon](https://www.nexusmods.com/dragonsdogma2/mods/1917) for VSB and [_DragonCore](https://www.nexusmods.com/dragonsdogma2/mods/1916). Each test account generates its own VSB ranks and unlocks.
- **Skill Creator** is a separate framework for creating and equipping custom skills and vocations through DD2's vocation system. Credit [Nickesponja](https://www.nexusmods.com/dragonsdogma2/mods/1337). The same author provides [_NickCore](https://www.nexusmods.com/dragonsdogma2/mods/1311), the shared input, motion, and spawn library.
- **Nick's devtools** exposes position, time/weather, inventory, spawning, and animation tools. Use **Position tools** for coordinates and flight, **Time and weather tools** for visual comparisons, and the spawners in the test account. Credit [Nickesponja](https://www.nexusmods.com/dragonsdogma2/mods/1144).
- **Concept Zones** enters Main or **MyProject2 — Spaceship**, switches water styles on the next visit, and reports nearby meshes and material load status. Use **Return to ground** before closing the game.
- **Echo Anchors**, **Highwind Court**, **Ride Griffon Native Flight**, and **Magick Barrier Toggle** provide the corresponding travel, scene, flight, and barrier controls. Map, motion, and effect packs in the dependency inventory supply the associated resources.
- **DDON Reborn and CoH probes** expose experimental flight, ice control, bard, geomancer, shield, and Rex animation/effect tests. Open the panel that matches the effect you want to test. Some effects rely on external game assets described in the dependency list.
- **Twinned Keys** contains the manual key grant. It stays idle on startup and script reset.

## Appearance, difficulty, and libraries

- **Immersive Lanterns** controls lantern color, shadows, and flicker. Credit [cuteLittlegirl](https://www.nexusmods.com/dragonsdogma2/mods/1759).
- **Custom Difficulty Tweaks** controls combat, damage, economy, and enemy scaling through presets. Credit [talimity](https://www.nexusmods.com/dragonsdogma2/mods/195).
- **Transmogify** controls appearance and equipment visuals. Its native **YowaveUtils.dll** is installed through the upstream mod. Credit [yowave1](https://www.nexusmods.com/dragonsdogma2/mods/420). The bundled component notices credit praydog and the Lua authors.
- **Character Manager** works with character settings and uses **reframework-io-extend.dll** for file I/O. The local Manager identifies the original [yajin release](https://www.nexusmods.com/dragonsdogma2/mods/584). **Character Customizer** uses those exports for appearance changes. Credit [squirchupuff](https://www.nexusmods.com/dragonsdogma2/mods/1110). Use a fresh character in the test account.
- **DD2MethodLibrary.dll** supplies backend methods, including prefab path and rendering controls. Install [Method Library by Ridog8](https://www.nexusmods.com/dragonsdogma2/mods/1574) from the author. Libraries may have no stand-alone menu.
- **_ScriptCore**, including shared functions and Hotkeys, is by [alphaZomega and SilverEzredes](https://www.nexusmods.com/dragonsdogma2/mods/30). **REFramework** and its scripting and plugin interfaces are by [praydog and contributors](https://github.com/praydog/REFramework).
- **ReShade** is by [crosire and contributors](https://reshade.me/). The reference profile also has a local CoH effect bridge add-on. Its binary and the original effect resources are separate dependencies.

Asset references include Paragon by Epic Games, Dragon’s Dogma Online by Capcom, FINAL FANTASY XI by Square Enix, and City of Heroes resources from Homecoming. The source snapshot includes the integration scripts and refers to externally supplied assets. Respect the original distribution terms for each resource.

The [reference profile](reframework-profile.json) inventories every installed Lua file under REFramework's autorun tree, the three active native plugin DLLs, and the selected skill and effect pack files. A file under the autorun tree may be a helper rather than a separate menu. The index below lists the root scripts and their available menu labels. Project add-ons without a verified upstream page are identified by filename so attribution can be checked against their original download.

## Root script index

Menu labels below are taken from the installed Lua when declared literally. Helper scripts run without a separate panel.
- `_DragonCore.lua` — Shared library for VSB and DDON Reborn. UI labels include **_DragonCore v**.
- `_NicksDevtools.lua` — Position, weather, spawning, tracing, and item tools. UI labels include **Nick's devtools**.
- `aaaNickCore.lua` — Shared utilities, input, and spawn helpers.
- `aetherlink_icon.lua` — Aetherlink icon and overlay.
- `animal_npc_scanner.lua` — Animal and NPC discovery probe. UI labels include **Animal NPC Scanner**, **Summary##ANSum**, **Animals##ANList**.
- `CharacterCustomizer.lua` — Apply appearance changes using supported character exports. UI labels include **Customizer options for **, **Costume options for **, **Weapon options for **.
- `CharacterManager.lua` — Manage character exports and imports.
- `cliff_slide_unstuck.lua` — Cliff movement recovery. UI labels include **Cliff Slide Unstuck**.
- `coh_direct_fx.lua` — External effect renderer bridge.
- `coh_direct_ice_root.lua` — Ice control effect resource helper.
- `coh_direct_particles.lua` — External particle renderer helper.
- `coh_direct_resources.lua` — External effect resource resolver.
- `coh_ice_blast.lua` — Standalone ice blast probe.
- `coh_power_actions.lua` — Power action routing library.
- `CombatTraining.lua` — Configure and spawn training enemies. UI labels include **Combat Training Arena**.
- `concept_zones.lua` — Enter and leave Main or Spaceship and inspect map loading. UI labels include **Concept Zones**, **Nearest render items**, **Nearby water materials**.
- `cursor_live.lua` — Local developer bridge.
- `CustomDifficulty.lua` — Difficulty, encounter, and economy settings.
- `ddon_coh_direct_mesh_test.lua` — External effect mesh test. UI labels include **CoH Direct FX - reload status**.
- `ddon_reborn_coh_flight_probe.lua` — Flight and related motion tests.
- `ddon_reborn_coh_ice_control.lua` — Ice Control powers and visual tests. UI labels include **CoH Ice Control â€” Test Build**.
- `ddon_reborn_coh_power_catalog.lua` — Power catalog and test controls. UI labels include **CoH Power Catalog**.
- `ddon_reborn_ffxi_bard_probe.lua` — Bard spell and song tests.
- `ddon_reborn_fire_shield.lua` — Fire shield effects and appearance. UI labels include **DDON Reborn - Fire Shield###**.
- `ddon_reborn_fire_shield_orbit.lua` — Orbiting shield and projectile effect settings. UI labels include **Orbit colors**, **DDON Reborn - Fire Shield (Orbit)**, **Geomancer Boulder**.
- `ddon_reborn_geomancer_probe.lua` — Geomancer motions and casting tests. UI labels include **Casting FX settings**.
- `ddon_reborn_probe.lua` — DDON motion and action probe.
- `ddon_reborn_rex_probe.lua` — Rex element effects and animation.
- `echo_anchors.lua` — Place and use traversable anchors. UI labels include **Echo Anchors**.
- `expansion_warp.lua` — Expansion travel tool. UI labels include **Expansion Warp**, **Lost Rites**, **Saved spots**.
- `free_shop_items.lua` — Shop cost modification. UI labels include **Free Shop Items**.
- `full_vitals_on_respawn.lua` — Restore vitals following respawn. UI labels include **Full Vitals On Respawn**.
- `give_twinned_keys.lua` — Manual inventory grant. Idle on reload. UI labels include **Twinned Keys**.
- `griffin_mount_debug.lua` — Griffon mount diagnostics. UI labels include **Griffin Mount Debug**, **Components / probes**.
- `highwind_court.lua` — Highwind Court environment preview. UI labels include **Highwind Court**.
- `ImmersiveLanterns.lua` — Lantern settings and calibration.
- `infinite_lantern.lua` — Lantern fuel behavior.
- `lantern_in_rain.lua` — Rain and lantern behavior. UI labels include **Lantern In Rain**.
- `magick_barrier_toggle.lua` — Magick Barrier hotkey and settings. UI labels include **Magick Barrier Toggle**.
- `no_fall_damage.lua` — Fall damage modification. UI labels include **No Fall Damage**.
- `open_sealed.lua` — Sealed door interaction helper. UI labels include **Sealed Chest**.
- `plx_summon_decoy_jobspoof.lua` — Decoy summon and vocation compatibility helper.
- `rideable_griffon_controller.lua` — Mounted griffon flight and route controls. UI labels include **Ride Griffon Native Flight**.
- `rimefist_ice_sickle.lua` — Rimefist ice sickle effect helper.
- `SkillCreator.lua` — Vocation and skill creation framework. UI labels include **Skill Creator**, **Skills**.
- `SkillMaker.lua` — Spellbook, skill nodes, and binding controls. UI labels include **Skill Maker Message**, **dragger**, **Custom Function**.
- `teleportation.lua` — Teleport controls. UI labels include **Teleportation**, **Bonus Locations**, **Hotkey Window Settings**.
- `Transmogify.lua` — Equipment appearance controls. UI labels include **Glow**, **Quiver**.
- `UndeadCave.lua` — Undead cave encounter preview. UI labels include **Undead Cave Dungeon**.
- `unlock_doors.lua` — Door state modification. UI labels include **Unlock Doors**.
- `unlock_vocations_skills.lua` — Vocation and skill progression tool. UI labels include **Unlock Vocations & Skills**.
- `vernworth_undead_swap.lua` — Vernworth enemy substitution. UI labels include **Vernworth Undead Swap**.
- `violet_gate_recover.lua` — Violet Gate return and recovery tools.
- `violet_gate_travel.lua` — Violet Gate travel controller.
- `violet_gate_watch.lua` — Violet Gate event watcher. UI labels include **Violet Gate Watch**.
- `VSB.lua` — Vocation and Skill Builder runtime. UI labels include **VocationAndSkillBuilder (NOT LOADED)**.
- `zzz_gravity_magic_fx.lua` — Gravity Magic visual helpers.
- `zzz_gravity_magic_smoke.lua` — Gravity Magic smoke effect helper. UI labels include **Gravity Magic Smoke Test**.
