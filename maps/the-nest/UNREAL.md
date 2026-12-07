# The Nest in Unreal Engine

The Unreal project contains an editable version of the mountain, gardens, terraces, crystal passage and waterfalls. It uses the original layout and geometry with Unreal materials, custom foliage, lights, and camera placements. The DD2 edition uses game assets for its stock foliage and wildlife, so those assets and the DD2 animal behavior are available in the playable DD2 edition.

## Open and edit

1. Download `The-Nest-Unreal-UE5.8.zip` from [The Nest release](https://github.com/markup-ux/Imaginarium-Beta/releases/tag/the-nest-v1.0.0). Extract the project to a writable folder.
2. Open `TheNest.uproject` in Unreal Engine 5.8. The startup level is `/Game/TheNest/Maps/TheNest`.
3. Use the World Outliner to adjust the terrain and structures, foliage groups, lights, and cameras. Edit material instances in the Content Browser. Duplicate the level from the Content Browser to start a variant.

`Content/TheNest` contains the native Unreal assets. `SourceArt` includes the original geometry, collision inputs, the full-resolution glass source, and the scene data. `Scripts` includes the editor build tools for rebuilding the generated layout. Save changes in the editor for everyday customization.
