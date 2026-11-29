using System.Numerics;
using System.Text.Json;
using Assimp;
using Assimp.Configs;
using ContentEditor.App.FileLoaders;
using ReeLib;
using ReeLib.Bvh;
using ReeLib.Common;
using ReeLib.Mdf;
using SixLabors.ImageSharp;
using SixLabors.ImageSharp.PixelFormats;
using SixLabors.ImageSharp.Processing;

if ((args.Length is 4 or 5) && args[0] == "--foliage")
    return BuildFoliageLibrary(args[1], args[2], args[3], args.Length == 5 ? args[4] : "main");

if (args.Length == 5 && args[0] == "--bake-foliage")
{
    try { return BakeFoliage(args[1], args[2], args[3], args[4]); }
    catch (Exception error)
    {
        Console.Error.WriteLine($"Foliage conversion failed: {error}");
        return 1;
    }
}

if (args.Length == 4 && args[0] == "--update-albedos")
    return UpdateAlbedos(args[1], args[2], args[3]);

if (args.Length == 5 && args[0] == "--update-albedos")
    return UpdateAlbedos(args[1], args[2], args[3], args[4]);

if (args.Length == 4 && (args[0] == "--write-linear-texture" || args[0] == "--write-color-texture"))
{
    WriteAlbedoTexture(File.ReadAllBytes(args[1]), args[2], args[3], linear: args[0] == "--write-linear-texture");
    return 0;
}

if (args.Length == 3 && (args[0] == "--build-character" || args[0] == "--build-posed-character"))
{
    try
    {
        return BuildCharacter(args[1], args[2], args[0] == "--build-character");
    }
    catch (Exception error)
    {
        Console.Error.WriteLine($"Character conversion failed for {Path.GetFileName(args[1])}: {error.Message}");
        return 1;
    }
}

if (args.Length == 5 && args[0] == "--character-materials")
    return BuildCharacterMaterials(args[1], args[2], args[3], args[4]);

if (args.Length == 3 && args[0] == "--water-geometry")
    return BuildWaterGeometry(args[1], args[2]);

if (args.Length != 4)
{
    Console.Error.WriteLine("Usage: ConceptCompiler <scene.glb> <collision.glb> <template.mdf2.51> <output-folder>");
    return 2;
}

bool renderSupplement = args[0] == "--render-supplement";
string scenePath = renderSupplement ? args[1] : args[0];
string label = Path.GetFileNameWithoutExtension(scenePath).ToLowerInvariant();
string destination = Path.GetFullPath(args[3]);
Directory.CreateDirectory(destination);
using var importer = new AssimpContext();
const int maxChunkVertices = 60000;
const int maxChunkTriangles = 21840;
importer.SetConfig(new MeshVertexLimitConfig(maxChunkVertices));
importer.SetConfig(new MeshTriangleLimitConfig(maxChunkTriangles));
importer.SetConfig(new KeepSceneHierarchyConfig(true));
const PostProcessSteps common = PostProcessSteps.Triangulate | PostProcessSteps.PreTransformVertices;
var source = importer.ImportFile(scenePath, common | PostProcessSteps.GenerateNormals |
    PostProcessSteps.CalculateTangentSpace | PostProcessSteps.SplitLargeMeshes |
    PostProcessSteps.GenerateBoundingBoxes);
if (!source.HasMeshes)
    throw new InvalidDataException("The visual export has no meshes.");
var template = new MdfFile(new FileHandler(args[2]));
if (!template.Read() || template.Materials.Count == 0)
    throw new InvalidDataException("The reference material did not load.");

var diffuse = new Dictionary<int, string>();
string sourceManifest = Path.ChangeExtension(scenePath, ".albedos.json");
var cutouts = File.Exists(Path.ChangeExtension(scenePath, ".cutouts.json"))
    ? JsonSerializer.Deserialize<HashSet<string>>(File.ReadAllText(Path.ChangeExtension(scenePath, ".cutouts.json"))) ?? new()
    : new HashSet<string>();
var sourceAlbedos = File.Exists(sourceManifest)
    ? JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(sourceManifest)) ?? new()
    : new Dictionary<string, string>();
for (int i = 0; i < source.Materials.Count; i++)
{
    var material = source.Materials[i];
    byte[]? image = null;
    if (material.GetMaterialTexture(TextureType.BaseColor, 0, out var slot)
        || material.GetMaterialTexture(TextureType.Diffuse, 0, out slot))
    {
        if (source.GetEmbeddedTexture(slot.FilePath) is { HasCompressedData: true } embedded)
            image = embedded.CompressedData;
    }
    if (image == null && sourceAlbedos.TryGetValue(material.Name, out string? path))
        image = File.ReadAllBytes(path);
    if (image == null)
        continue;
    string name = $"{(renderSupplement ? "detail_albedo" : "albedo")}_{i:D4}";
    WriteAlbedoTexture(image, destination, name);
    if (cutouts.Contains(material.Name))
        WriteAlbedoTexture(image, destination, name + "_mask", mask: true);
    diffuse[i] = $"concept_zones/{label}/textures/{name}.tex";
}

using var workspace = new Workspace(new GameConfig(new GameIdentifier("dd2")));
int part = 0;
var layout = new List<object>();
foreach (var batch in DivideRenderMeshes(source.Meshes))
{
    var scene = new Scene { RootNode = new Node("Concept") };
    var materials = new Dictionary<int, int>();
    foreach (var mesh in batch)
    {
        int material = mesh.MaterialIndex;
        if (!materials.TryGetValue(material, out int id))
        {
            id = scene.Materials.Count;
            materials.Add(material, id);
            scene.Materials.Add(new Material { Name = $"Concept_{material:D4}" });
        }
        mesh.MaterialIndex = id;
        mesh.Name = $"LOD0_G0_Sub{scene.Meshes.Count:D2}";
        var child = new Node(mesh.Name, scene.RootNode);
        child.MeshIndices.Add(scene.Meshes.Count);
        scene.RootNode.Children.Add(child);
        scene.Meshes.Add(mesh);
    }

    string basename = $"{label}_{(renderSupplement ? "detail" : "surface")}_{part++:D3}";
    var resource = new CommonMeshResource(basename, workspace) { Scene = scene, GameVersion = GameName.dd2 };
    // A loose zone mesh has one embedded buffer and no streaming buffers.
    // This writer emits zero for DD2's buffer count if StreamingBuffers is null.
    resource.NativeMesh.StreamingBuffers ??= new();
    string meshPath = Path.Combine(destination, $"{basename}.mesh.260421070");
    resource.WriteTo(meshPath);
    string materialPath = Path.Combine(destination, $"{basename}.mdf2.51");
    var mdf = new MdfFile(new FileHandler(new MemoryStream(), materialPath));
    foreach (var (sourceMaterial, localMaterial) in materials.OrderBy(item => item.Value))
    {
        var data = template.Materials[0].Clone();
        data.Name = scene.Materials[localMaterial].Name;
        data.Header.matNameHash = MurMur3HashUtils.GetHash(data.Name);
        bool hasAlbedo = diffuse.TryGetValue(sourceMaterial, out var path);
        var albedoSlot = data.Textures.Single(slot => slot.texType == "BaseDielectricMap1");
        albedoSlot.texPath = hasAlbedo ? path! : "systems/rendering/NullWhite.tex";
        var normalSlot = data.Textures.Single(slot => slot.texType == "NormalRoughnessMap1");
        normalSlot.texPath = "systems/rendering/NullNormal.tex";
        foreach (var parameter in data.Parameters)
        {
            switch (parameter.paramName)
            {
                case "Use_Map2":
                case "BlendRate_Maps":
                    parameter.parameter = Vector4.Zero;
                    break;
                case "HighColor_BaseMap1":
                    parameter.parameter = hasAlbedo ? Vector4.One : new Vector4(0.48f, 0.48f, 0.48f, 1);
                    break;
            }
        }
        if (hasAlbedo && cutouts.Contains(source.Materials[sourceMaterial].Name))
            ApplyCutout(data, path!);
        mdf.Materials.Add(data);
    }
    if (!mdf.WriteTo(materialPath))
        throw new IOException($"Cannot write {materialPath}");
    var check = new MeshFile(new FileHandler(meshPath));
    if (!check.Read() || check.TotalTriangleCount <= 0 || check.MeshData is not { } meshData
        || meshData.boundingBox.Size.LengthSquared() <= 0
        || check.Header.BufferCount != 1)
        throw new InvalidDataException($"Cannot read back {meshPath}");
    var bounds = meshData.boundingBox;
    layout.Add(new {name = basename, min_x = bounds.minpos.X, min_z = bounds.minpos.Z,
        max_x = bounds.maxpos.X, max_z = bounds.maxpos.Z});
}
File.WriteAllText(Path.Combine(destination, "parts.json"), JsonSerializer.Serialize(layout));
if (renderSupplement)
{
    Console.WriteLine($"{label}: {part} additional render parts, {diffuse.Count} source albedos.");
    return 0;
}

var collision = importer.ImportFile(args[1], common);
string collisionPath = Path.Combine(destination, $"{label}.mcol.29030");
using var collisionBuffer = new MemoryStream();
var collider = new McolFile(new FileHandler(collisionBuffer, collisionPath));
var bvh = collider.bvh = new BvhData(collider.FileHandler) { Embedded = true };
bvh.stringTable.Add(("TerrainDefault", null));
foreach (var mesh in collision.Meshes)
{
    int start = bvh.vertices.Count;
    bvh.vertices.AddRange(mesh.Vertices);
    foreach (var face in mesh.Faces)
    {
        if (face.IndexCount != 3)
            continue;
        int a = start + face.Indices[0], b = start + face.Indices[1], c = start + face.Indices[2];
        var cross = Vector3.Cross(bvh.vertices[b] - bvh.vertices[a], bvh.vertices[c] - bvh.vertices[a]);
        if (cross.LengthSquared() <= 1e-12f)
            continue;
        var triangle = new BvhTriangle {
            posIndex1 = a, posIndex2 = b, posIndex3 = c,
            edgeIndex1 = -1, edgeIndex2 = -1, edgeIndex3 = -1,
        };
        triangle.info.mask = uint.MaxValue;
        bvh.AddTriangle(triangle);
    }
}
if (bvh.triangles.Count == 0)
    throw new InvalidDataException("No usable collision triangles were written.");
bvh.BuildTree();
if (bvh.tree?.entries.Count != 2 * bvh.triangles.Count - 1 || !collider.Write())
    throw new InvalidDataException("The collision hierarchy could not be written.");
using (var output = File.Create(collisionPath, 1024 * 1024))
    collisionBuffer.WriteTo(output);
collisionBuffer.Position = 0;
var readback = new McolFile(new FileHandler(collisionBuffer, collisionPath));
if (!readback.Read() || readback.bvh?.triangles.Count != bvh.triangles.Count)
    throw new InvalidDataException("Collision round-trip validation failed.");
readback.bvh.ReadTree();
if (readback.bvh.tree?.entries.Count != bvh.tree.entries.Count)
    throw new InvalidDataException("The collision hierarchy did not survive the round trip.");
Console.WriteLine($"{label}: {part} DD2 mesh parts, {diffuse.Count} albedos, {bvh.triangles.Count:N0} collision triangles");
return 0;

static int UpdateAlbedos(string scenePath, string baseDirectory, string outputDirectory, string? profilePath = null)
{
    string label = Path.GetFileNameWithoutExtension(scenePath).ToLowerInvariant();
    string manifestPath = Path.ChangeExtension(scenePath, ".albedos.json");
    var images = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(manifestPath))
        ?? throw new InvalidDataException("The source albedo assignments are empty.");
    using var importer = new AssimpContext();
    var scene = importer.ImportFile(scenePath, PostProcessSteps.None);
    var profile = profilePath == null ? new AppearanceProfile(new(), new()) :
        JsonSerializer.Deserialize<AppearanceProfile>(File.ReadAllText(profilePath))
        ?? throw new InvalidDataException("Cannot read the appearance profile.");
    var aliases = scene.Materials.Select((material, index) => (material.Name, Alias: $"Concept_{index:D4}"))
        .ToDictionary(material => material.Name, material => material.Alias);
    var water = new Dictionary<string, MaterialData>();
    foreach (var (name, path) in profile.WaterTemplates)
    {
        var prototype = new MdfFile(new FileHandler(path));
        if (!prototype.Read() || prototype.Materials.Count != 1)
            throw new InvalidDataException($"Cannot read the water material {path}");
        water.Add(aliases[name], prototype.Materials[0]);
    }
    var albedos = new Dictionary<string, string>();
    var normals = new Dictionary<string, string>();
    var cutouts = new HashSet<string>();
    for (int index = 0; index < scene.Materials.Count; index++)
    {
        string sourceName = scene.Materials[index].Name;
        string alias = $"Concept_{index:D4}";
        if (profile.NormalMaps?.TryGetValue(sourceName, out string? normalSource) == true)
        {
            string normal = $"pool_normal_{index:D4}";
            WriteAlbedoTexture(File.ReadAllBytes(normalSource), outputDirectory, normal, linear: true, maxEdge: 2048);
            normals.Add(alias, $"concept_zones/{label}/textures/{normal}.tex");
        }
        if (!images.TryGetValue(sourceName, out string? path))
            continue;
        bool highResolution = profile.HighResolution?.Contains(sourceName) == true;
        string name = $"{(highResolution ? "pool" : "assigned")}_albedo_{index:D4}";
        byte[] image = File.ReadAllBytes(path);
        WriteAlbedoTexture(image, outputDirectory, name, maxEdge: highResolution ? 2048 : 1024);
        if (profile.Cutouts.Contains(sourceName))
        {
            WriteAlbedoTexture(image, outputDirectory, name + "_mask", mask: true);
            cutouts.Add(alias);
        }
        albedos.Add(alias, $"concept_zones/{label}/textures/{name}.tex");
    }
    var updated = new Dictionary<string, string>();
    foreach (string path in Directory.EnumerateFiles(baseDirectory, "*.mdf2.51"))
    {
        string part = Path.GetFileName(path)[..^".mdf2.51".Length];
        if (!File.Exists(Path.Combine(baseDirectory, part + ".mesh.260421070")))
            continue;
        var source = new MdfFile(new FileHandler(path));
        if (!source.Read())
            throw new InvalidDataException($"Cannot open {path}");
        bool changed = false;
        bool hasWater = false;
        for (int index = 0; index < source.Materials.Count; index++)
        {
            var mat = source.Materials[index];
            if (water.TryGetValue(mat.Name, out var prototype))
            {
                var replacement = prototype.Clone();
                replacement.Name = mat.Name;
                source.Materials[index] = replacement;
                changed = true;
                hasWater = true;
                continue;
            }
            if (normals.TryGetValue(mat.Name, out string? normalTexture))
            {
                mat.Textures.Single(slot => slot.texType == "NormalRoughnessMap1").texPath = normalTexture;
                changed = true;
            }
            if (!albedos.TryGetValue(mat.Name, out string? texture))
                continue;
            mat.Textures.Single(slot => slot.texType == "BaseDielectricMap1").texPath = texture;
            mat.Parameters.Single(parameter => parameter.paramName == "HighColor_BaseMap1").parameter = Vector4.One;
            if (cutouts.Contains(mat.Name))
                ApplyCutout(mat, texture);
            changed = true;
        }
        if (!changed || (profile.WaterOnly && !hasWater))
            continue;
        string name = part + (profilePath == null ? "_assigned" : "_detailed");
        string destination = Path.Combine(outputDirectory, name + ".mdf2.51");
        if (!source.WriteTo(destination))
            throw new IOException($"Cannot write {destination}");
        updated.Add(part, name);
    }
    File.WriteAllText(Path.Combine(outputDirectory, "materials.json"), JsonSerializer.Serialize(updated));
    if (profilePath != null)
        File.WriteAllText(Path.Combine(outputDirectory, "aliases.json"), JsonSerializer.Serialize(aliases));
    Console.WriteLine($"{label}: {albedos.Count} source albedos across {updated.Count} material files.");
    return 0;
}

static int BuildCharacter(string scenePath, string outputDirectory, bool skinned)
{
    const int motionListVersion = 1057;
    string cache = Path.GetFullPath(Path.Combine(outputDirectory, ".conversion-cache"));
    Directory.CreateDirectory(cache);
    string formats = Path.Combine(cache, "file_extensions.json");
    File.WriteAllText(formats, JsonSerializer.Serialize(new
    {
        Versions = new Dictionary<string, int> { ["motlist"] = motionListVersion },
    }));
    var game = new GameIdentifier("dd2");
    ResourceRepository.LocalResourceRepositoryFolder = cache;
    ResourceRepository.DisableOnlineUpdater = true;
    var resources = new LocalResources { Game = game, ResourceTypePath = formats };
    using var workspace = new Workspace(new GameConfig(game, resources));
    string name = Path.GetFileNameWithoutExtension(scenePath);
    var character = new CommonMeshResource(name, workspace) { GameVersion = GameName.dd2 };
    using var stream = File.OpenRead(scenePath);
    CommonMeshResource.ImportMeshFromGltf(character, stream,
        MeshFile.GetGameVersionConfigs(GameName.dd2)[0], workspace, scenePath, out var warnings);
    if ((skinned && character.BoneCount <= 0) || character.PolyCount <= 0)
        throw new InvalidDataException($"{name} has no usable geometry.");
    if (warnings.HasFlag(CommonMeshResource.MeshImportWarnings.TooManyDeformBones))
        throw new InvalidDataException($"{name} exceeds the native deform-bone limit.");
    Directory.CreateDirectory(outputDirectory);
    string meshPath = Path.Combine(outputDirectory, name + ".mesh.260421070");
    character.NativeMesh.StreamingBuffers ??= new();
    character.WriteTo(meshPath);
    using var meshRead = new FileHandler(meshPath);
    var mesh = new MeshFile(meshRead);
    if (!mesh.Read() || (skinned && mesh.BoneData?.Bones.Count != character.BoneCount))
        throw new InvalidDataException($"{name} did not preserve its skeleton during native read-back.");

    int clips = 0;
    if (character.HasAnimations)
    {
        var bank = character.Motlist;
        clips = bank.MotFiles.Count;
        if (clips > 0)
        {
            string bankPath = Path.Combine(outputDirectory, $"{name}.motlist.{motionListVersion}");
            if (!bank.WriteTo(bankPath))
                throw new IOException($"Could not write {bankPath}.");
            using var bankRead = new FileHandler(bankPath);
            var checkedBank = new MotlistFile(bankRead);
            if (!checkedBank.Read() || checkedBank.MotFiles.Count != clips)
                throw new InvalidDataException($"{name} did not preserve its clips during native read-back.");
        }
    }
    Console.WriteLine($"{name}: {character.BoneCount} bones, {character.PolyCount} triangles, {clips} clips ({warnings}).");
    return 0;
}

static int BuildCharacterMaterials(string meshPath, string templatePath, string albedoPath, string outputDirectory)
{
    Directory.CreateDirectory(outputDirectory);
    string name = Path.GetFileName(meshPath).Split('.')[0].ToLowerInvariant();
    var assignments = File.Exists(albedoPath)
        ? JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(albedoPath)) ?? new()
        : new Dictionary<string, string>();
    using var input = new FileHandler(meshPath);
    var mesh = new MeshFile(input);
    using var templateInput = new FileHandler(templatePath);
    var template = new MdfFile(templateInput);
    if (!mesh.Read() || !template.Read() || template.Materials.Count == 0)
        throw new InvalidDataException($"Could not read character mesh or material template for {name}.");
    string destination = Path.Combine(outputDirectory, name + ".mdf2.51");
    var result = new MdfFile(new FileHandler(new MemoryStream(), destination));
    foreach (string alias in mesh.MaterialNames)
    {
        var material = template.Materials[0].Clone();
        material.Name = alias;
        var baseMap = material.Textures.Single(slot => slot.texType == "BaseDielectricMap1");
        var tint = material.Parameters.Single(parameter => parameter.paramName == "HighColor_BaseMap1");
        baseMap.texPath = "systems/rendering/NullWhite.tex";
        tint.parameter = new Vector4(0.48f, 0.48f, 0.48f, 1);
        if (assignments.TryGetValue(alias, out string? path))
        {
            string texture = Path.GetFileNameWithoutExtension(path).ToLowerInvariant();
            WriteAlbedoTexture(File.ReadAllBytes(path), outputDirectory, texture);
            baseMap.texPath = $"concept_zones/main/characters/textures/{texture}.tex";
            tint.parameter = Vector4.One;
        }
        result.Materials.Add(material);
    }
    if (!result.WriteTo(destination))
        throw new IOException($"Could not write {destination}.");
    using var readback = new FileHandler(destination);
    var verified = new MdfFile(readback);
    if (!verified.Read() || !verified.Materials.Select(material => material.Name).SequenceEqual(mesh.MaterialNames))
        throw new InvalidDataException($"The material names did not survive read-back for {name}.");
    Console.WriteLine($"{name}: {verified.Materials.Count} materials, "
        + $"{verified.Materials.Count(material => material.Textures.Any(slot => slot.texPath.StartsWith("concept_zones/")))} source textures.");
    return 0;
}

static int BuildWaterGeometry(string sourcePath, string outputPath)
{
    using var input = new FileHandler(sourcePath);
    var mesh = new MeshFile(input);
    if (!mesh.Read() || mesh.MeshBuffer is not { } vertices)
        throw new InvalidDataException($"Could not read {sourcePath}.");
    int count = vertices.Positions.Length;
    int triangles = mesh.TotalTriangleCount;
    string[] materials = mesh.MaterialNames.ToArray();
    if (vertices.Colors.Length == 0)
    {
        vertices.Colors = new ReeLib.via.Color[count];
        Array.Fill(vertices.Colors, new ReeLib.via.Color(uint.MaxValue));
        mesh.Header.flags |= ReeLib.Mesh.ContentFlags.HasVertexColor;
    }
    if (vertices.UV1.Length == 0)
        vertices.UV1 = vertices.UV0.ToArray();
    mesh.StreamingBuffers ??= new();
    mesh.WriteTo(outputPath);
    using var output = new FileHandler(outputPath);
    var verified = new MeshFile(output);
    if (!verified.Read() || verified.MeshBuffer?.Colors.Length != count ||
        verified.MeshBuffer.UV1.Length != count || verified.TotalTriangleCount != triangles ||
        verified.Header.BufferCount != 1 || !verified.MaterialNames.SequenceEqual(materials))
        throw new InvalidDataException($"Water geometry read-back failed for {outputPath}.");
    return 0;
}

static int BuildFoliageLibrary(string sourceDirectory, string templatePath, string output, string map)
{
    if (map is not ("main" or "gbmap"))
        throw new ArgumentException($"Unknown foliage map {map}.");
    string resourceRoot = $"concept_zones/{map}/foliage/";
    var groups = JsonSerializer.Deserialize<FoliageSource[]>(File.ReadAllText(
        Path.Combine(sourceDirectory, "placements.json"))) ?? throw new InvalidDataException("No foliage placements.");
    var template = new MdfFile(new FileHandler(templatePath));
    if (!template.Read() || template.Materials.Count == 0)
        throw new InvalidDataException("Could not read the foliage material template.");
    Directory.CreateDirectory(output);
    using var importer = new AssimpContext();
    importer.SetConfig(new MeshVertexLimitConfig(60000));
    importer.SetConfig(new MeshTriangleLimitConfig(21840));
    using var workspace = new Workspace(new GameConfig(new GameIdentifier("dd2")));
    string foliagePath = Path.Combine(output, $"{map}-painted.fol.250707001");
    using var foliage = new FolFile(new FileHandler(new MemoryStream(), foliagePath))
    {
        version = 250707001,
        aabb = ReeLib.via.AABB.MaxMin,
    };
    foreach (var group in groups)
    {
        var input = importer.ImportFile(Path.Combine(sourceDirectory, group.name + ".glb"),
            PostProcessSteps.Triangulate | PostProcessSteps.GenerateNormals
            | PostProcessSteps.CalculateTangentSpace | PostProcessSteps.SplitLargeMeshes);
        var scene = new Scene { RootNode = new Node("Foliage") };
        foreach (string alias in group.materials)
            scene.Materials.Add(new Material { Name = alias });
        foreach (var mesh in input.Meshes)
        {
            mesh.MaterialIndex = Array.IndexOf(group.materials, input.Materials[mesh.MaterialIndex].Name);
            if (mesh.MaterialIndex < 0)
                throw new InvalidDataException($"Unmatched source material on {group.name}.");
            mesh.Name = $"LOD0_G0_Sub{scene.Meshes.Count:D2}";
            var child = new Node(mesh.Name, scene.RootNode);
            child.MeshIndices.Add(scene.Meshes.Count);
            scene.RootNode.Children.Add(child);
            scene.Meshes.Add(mesh);
        }
        var resource = new CommonMeshResource(group.name, workspace) { Scene = scene, GameVersion = GameName.dd2 };
        resource.NativeMesh.StreamingBuffers ??= new();
        string meshPath = Path.Combine(output, group.name + ".mesh.260421070");
        resource.WriteTo(meshPath);
        using var check = new MeshFile(new FileHandler(meshPath));
        if (!check.Read() || check.MeshData is not { } data || check.TotalTriangleCount != input.Meshes.Sum(m => m.FaceCount)
            || check.Header.BufferCount != 1 || !check.MaterialNames.ToHashSet().SetEquals(group.materials))
            throw new InvalidDataException($"Native geometry read-back failed for {group.name}.");

        string materialPath = Path.Combine(output, group.name + ".mdf2.51");
        using var mdf = new MdfFile(new FileHandler(new MemoryStream(), materialPath));
        foreach (string alias in check.MaterialNames)
        {
            var material = template.Materials[0].Clone();
            material.Name = alias;
            material.Header.matNameHash = MurMur3HashUtils.GetHash(alias);
            string albedo = resourceRoot + "textures/" + alias + ".tex";
            material.Textures.Single(slot => slot.texType == "BaseDielectricMap1").texPath = albedo;
            material.Textures.Single(slot => slot.texType == "NormalRoughnessMap1").texPath =
                resourceRoot + "textures/" + alias + "_normal.tex";
            foreach (var parameter in material.Parameters)
            {
                if (parameter.paramName is "Use_Map2" or "BlendRate_Maps")
                    parameter.parameter = Vector4.Zero;
                if (parameter.paramName == "HighColor_BaseMap1")
                    parameter.parameter = Vector4.One;
            }
            ApplyCutout(material, albedo);
            mdf.Materials.Add(material);
        }
        if (!mdf.WriteTo(materialPath))
            throw new IOException($"Could not write {materialPath}");
        using var materialCheck = new MdfFile(new FileHandler(materialPath));
        if (!materialCheck.Read() || !materialCheck.Materials.Select(mat => mat.Name).SequenceEqual(check.MaterialNames))
            throw new InvalidDataException($"Native material read-back failed for {group.name}.");

        var instances = new FolFile.FoliageInstanceGroup {
            ukn = 18447, // Shipped DD2 foliage group using .mesh and .mdf2 resources.
            meshPath = resourceRoot + group.name + ".mesh",
            materialPath = resourceRoot + group.name + ".mdf2",
            aabb = ReeLib.via.AABB.MaxMin,
            transforms = new ReeLib.via.Transform[group.transforms.Length],
        };
        for (int index = 0; index < group.transforms.Length; ++index)
        {
            float[] v = group.transforms[index];
            var position = new Vector3(v[0], v[1], v[2]);
            var rotation = Quaternion.Normalize(new Quaternion(v[3], v[4], v[5], v[6]));
            var scale = new Vector3(v[7], v[8], v[9]);
            instances.transforms[index] = new ReeLib.via.Transform(position, rotation, scale);
            var bounds = data.boundingBox;
            for (int corner = 0; corner < 8; ++corner)
            {
                var vertex = new Vector3((corner & 1) == 0 ? bounds.minpos.X : bounds.maxpos.X,
                    (corner & 2) == 0 ? bounds.minpos.Y : bounds.maxpos.Y,
                    (corner & 4) == 0 ? bounds.minpos.Z : bounds.maxpos.Z);
                vertex = Vector3.Transform(vertex * scale, rotation) + position;
                instances.aabb = new ReeLib.via.AABB(Vector3.Min(instances.aabb.minpos, vertex),
                    Vector3.Max(instances.aabb.maxpos, vertex));
            }
        }
        foliage.aabb = new ReeLib.via.AABB(Vector3.Min(foliage.aabb.minpos, instances.aabb.minpos),
            Vector3.Max(foliage.aabb.maxpos, instances.aabb.maxpos));
        foliage.InstanceGroups.Add(instances);
    }
    if (!foliage.WriteTo(foliagePath))
        throw new IOException($"Could not write {foliagePath}");
    using var verified = new FolFile(new FileHandler(foliagePath));
    if (!verified.Read() || verified.version != foliage.version || verified.aabb != foliage.aabb ||
        verified.InstanceGroups.Count != groups.Length)
        throw new InvalidDataException("Foliage resource read-back failed.");
    for (int index = 0; index < groups.Length; ++index)
    {
        var actual = verified.InstanceGroups[index];
        var expected = foliage.InstanceGroups[index];
        if (actual.meshPath != expected.meshPath || actual.materialPath != expected.materialPath ||
            !actual.transforms!.SequenceEqual(expected.transforms!))
            throw new InvalidDataException($"Foliage placement read-back failed for {groups[index].name}.");
    }
    Console.WriteLine($"Verified {groups.Length} reusable meshes and {groups.Sum(group => group.transforms.Length)} native placements.");
    return 0;
}

static int BakeFoliage(string sourceDirectory, string nativeLibrary, string output, string map)
{
    if (map is not ("main" or "gbmap"))
        throw new ArgumentException($"Unknown foliage map {map}.");
    const int tileSize = 16;
    const int vertexLimit = 60000;
    const int triangleLimit = 21840;
    var groups = JsonSerializer.Deserialize<FoliageSource[]>(File.ReadAllText(
        Path.Combine(sourceDirectory, "placements.json"))) ?? throw new InvalidDataException("No foliage placements.");
    var cells = groups.SelectMany(group => group.transforms.Select(value =>
        (Group: group, Transform: value, X: (int)MathF.Floor(value[0] / tileSize), Z: (int)MathF.Floor(value[2] / tileSize))))
        .GroupBy(placement => (placement.X, placement.Z)).OrderBy(cell => cell.Key.X).ThenBy(cell => cell.Key.Z);
    Directory.CreateDirectory(output);
    using var importer = new AssimpContext();
    importer.SetConfig(new MeshVertexLimitConfig(vertexLimit));
    importer.SetConfig(new MeshTriangleLimitConfig(triangleLimit));
    using var workspace = new Workspace(new GameConfig(new GameIdentifier("dd2")));
    var sources = new Dictionary<string, Scene>();
    var materialFiles = new HashSet<string>();
    var layout = new List<object>();
    int part = 0;
    int hiddenPlacements = 0;
    long expectedTriangles = 0, writtenTriangles = 0;
    foreach (var cell in cells)
    {
        var chunks = new List<object>();
        var batches = new Dictionary<string, Mesh>();
        int count = 0;
        foreach (var placement in cell)
        {
            count++;
            if (!sources.TryGetValue(placement.Group.name, out Scene? input))
            {
                input = importer.ImportFile(Path.Combine(sourceDirectory, placement.Group.name + ".glb"),
                    PostProcessSteps.Triangulate | PostProcessSteps.GenerateNormals
                    | PostProcessSteps.CalculateTangentSpace | PostProcessSteps.SplitLargeMeshes);
                sources.Add(placement.Group.name, input);
            }
            float[] value = placement.Transform;
            var position = new Vector3(value[0], value[1], value[2]);
            var rotation = Quaternion.Normalize(new Quaternion(value[3], value[4], value[5], value[6]));
            var scale = new Vector3(value[7], value[8], value[9]);
            if (scale == Vector3.Zero)
            {
                hiddenPlacements++;
                continue;
            }
            var normalScale = new Vector3(scale.X == 0 ? 1e-7f : scale.X, scale.Y == 0 ? 1e-7f : scale.Y,
                scale.Z == 0 ? 1e-7f : scale.Z);
            bool mirrored = normalScale.X * normalScale.Y * normalScale.Z < 0;
            foreach (Mesh source in input.Meshes)
            {
                string alias = input.Materials[source.MaterialIndex].Name;
                if (materialFiles.Add(alias))
                {
                    string prototype = Path.Combine(nativeLibrary, placement.Group.name + ".mdf2.51");
                    using var mdf = new MdfFile(new FileHandler(prototype));
                    if (!mdf.Read()) throw new IOException($"Cannot open {prototype}.");
                    var material = mdf.Materials.Single(mat => mat.Name == alias).Clone();
                    string target = Path.Combine(output, alias + ".mdf2.51");
                    using var materialFile = new MdfFile(new FileHandler(new MemoryStream(), target));
                    materialFile.Materials.Add(material);
                    if (!materialFile.WriteTo(target)) throw new IOException($"Cannot write {target}.");
                }
                if (!batches.TryGetValue(alias, out Mesh? batch) ||
                    batch.VertexCount + source.VertexCount > vertexLimit || batch.FaceCount + source.FaceCount > triangleLimit)
                {
                    if (batch != null) WriteChunk(alias, batch, chunks);
                    batch = new Mesh("LOD0_G0_Sub00", PrimitiveType.Triangle) { MaterialIndex = 0 };
                    batch.UVComponentCount[0] = 2;
                    batches[alias] = batch;
                }
                int start = batch.VertexCount;
                for (int index = 0; index < source.VertexCount; index++)
                {
                    batch.Vertices.Add(Vector3.Transform(source.Vertices[index] * scale, rotation) + position);
                    batch.Normals.Add(Vector3.Normalize(Vector3.Transform(source.Normals[index] / normalScale, rotation)));
                    batch.TextureCoordinateChannels[0].Add(source.TextureCoordinateChannels[0][index]);
                    if (source.HasTangentBasis)
                    {
                        batch.Tangents.Add(Vector3.Normalize(Vector3.Transform(source.Tangents[index] * normalScale, rotation)));
                        batch.BiTangents.Add(Vector3.Normalize(Vector3.Transform(source.BiTangents[index] * normalScale, rotation)));
                    }
                }
                foreach (var face in source.Faces)
                    batch.Faces.Add(new Face(new[] { start + face.Indices[0],
                        start + face.Indices[mirrored ? 2 : 1], start + face.Indices[mirrored ? 1 : 2] }));
                expectedTriangles += source.FaceCount;
            }
        }
        foreach (var (alias, batch) in batches) WriteChunk(alias, batch, chunks);
        layout.Add(new { x = cell.Key.X, z = cell.Key.Z, placements = count, parts = chunks });
    }
    if (writtenTriangles != expectedTriangles)
        throw new InvalidDataException($"Baked {writtenTriangles} of {expectedTriangles} foliage triangles.");
    File.WriteAllText(Path.Combine(output, "cells.json"),
        JsonSerializer.Serialize(new { tile_size = tileSize, placements = groups.Sum(group => group.transforms.Length),
            zero_scale = hiddenPlacements, triangles = writtenTriangles, cells = layout }));
    Console.WriteLine($"Verified {part} foliage render chunks, {writtenTriangles:N0} triangles, and {hiddenPlacements} invisible zero-scale placements.");
    return 0;

    void WriteChunk(string alias, Mesh mesh, List<object> chunks)
    {
        string name = $"painted_{part++:D4}";
        var scene = new Scene { RootNode = new Node("PaintedFoliage") };
        scene.Materials.Add(new Material { Name = alias });
        scene.Meshes.Add(mesh);
        var node = new Node(mesh.Name, scene.RootNode);
        node.MeshIndices.Add(0);
        scene.RootNode.Children.Add(node);
        var resource = new CommonMeshResource(name, workspace) { Scene = scene, GameVersion = GameName.dd2 };
        resource.NativeMesh.StreamingBuffers ??= new();
        string path = Path.Combine(output, name + ".mesh.260421070");
        resource.WriteTo(path);
        using var check = new MeshFile(new FileHandler(path));
        if (!check.Read() || check.TotalTriangleCount != mesh.FaceCount || check.Header.BufferCount != 1 ||
            check.MeshData is not { } data || !check.MaterialNames.SequenceEqual(new[] { alias }))
            throw new InvalidDataException($"Read-back failed for {name}.");
        var box = data.boundingBox;
        chunks.Add(new {
            path = $"concept_zones/{map}/foliage/{name}", material_path = $"concept_zones/{map}/foliage/{alias}.mdf2",
            min_x = box.minpos.X, min_z = box.minpos.Z, max_x = box.maxpos.X, max_z = box.maxpos.Z,
        });
        writtenTriangles += mesh.FaceCount;
    }
}

static void ApplyCutout(MaterialData material, string path)
{
    material.Header.Flags |= MaterialFlags.BaseTwoSideEnable | MaterialFlags.TwoSideEnable |
        MaterialFlags.BaseAlphaTestEnable | MaterialFlags.AlphaTestEnable;
    material.Textures.Single(slot => slot.texType == "AlphaMap").texPath = path[..^".tex".Length] + "_mask.tex";
    material.Parameters.Single(parameter => parameter.paramName == "Use_AlphaMap").parameter = new Vector4(1, 0, 0, 0);
}

static void WriteAlbedoTexture(byte[] image, string destination, string name, bool mask = false,
    bool linear = false, int maxEdge = 1024)
{
    using var dds = EncodeAlbedo(image, mask, linear, maxEdge);
    string textureDir = Path.Combine(destination, "textures");
    Directory.CreateDirectory(textureDir);
    string path = Path.Combine(textureDir, $"{name}.tex.251211553");
    using var native = new TexFile(new FileHandler());
    native.ChangeVersion("DD2");
    native.LoadDataFromDDS(dds);
    using var output = File.Create(path);
    native.WriteTo(new FileHandler(output, path));
}

static IEnumerable<List<Mesh>> DivideRenderMeshes(IEnumerable<Mesh> input)
{
    var groups = input.Where(mesh => mesh.VertexCount > 0 && mesh.FaceCount > 0)
        .GroupBy(mesh => {
            var center = (mesh.BoundingBox.Min + mesh.BoundingBox.Max) * 0.5f;
            return ((int)MathF.Floor(center.X / 128), (int)MathF.Floor(center.Z / 128));
        });
    foreach (var group in groups.OrderBy(group => group.Key))
    {
        var batch = new List<Mesh>();
        int vertices = 0;
        int triangles = 0;
        foreach (var mesh in group)
        {
            if (mesh.VertexCount > maxChunkVertices || mesh.FaceCount > maxChunkTriangles)
                throw new InvalidDataException($"Render chunk limits exceeded: {mesh.Name}");
            if (batch.Count > 0 && (batch.Count >= 24 || vertices + mesh.VertexCount > maxChunkVertices
                || triangles + mesh.FaceCount > maxChunkTriangles))
            {
                yield return batch;
                batch = new List<Mesh>();
                vertices = 0;
                triangles = 0;
            }
            batch.Add(mesh);
            vertices += mesh.VertexCount;
            triangles += mesh.FaceCount;
        }
        if (batch.Count > 0)
            yield return batch;
    }
}

static DDSFile EncodeAlbedo(byte[] encodedImage, bool mask, bool linear, int maxEdge)
{
    using var image = Image.Load<Rgba32>(encodedImage);
    if (mask)
    {
        image.ProcessPixelRows(rows =>
        {
            for (int y = 0; y < rows.Height; y++)
            {
                foreach (ref Rgba32 pixel in rows.GetRowSpan(y))
                    pixel = new Rgba32(pixel.A, pixel.A, pixel.A, pixel.A);
            }
        });
    }
    if (Math.Max(image.Width, image.Height) > maxEdge)
    {
        var settings = new ResizeOptions { Mode = ResizeMode.Max, Size = new Size(maxEdge, maxEdge) };
        image.Mutate(ctx => ctx.Resize(settings));
    }
    int mipCount = 1 + BitOperations.Log2((uint)Math.Max(image.Width, image.Height));
    var stream = new MemoryStream();
    using (var writer = new BinaryWriter(stream, System.Text.Encoding.ASCII, true))
    {
        writer.Write(0x20534444u); // DDS
        writer.Write(124);
        writer.Write(0x0002100f);
        writer.Write(image.Height);
        writer.Write(image.Width);
        writer.Write(image.Width * 4);
        writer.Write(0);
        writer.Write(mipCount);
        writer.Write(new byte[44]);
        writer.Write(32);
        writer.Write(4); // DDPF_FOURCC
        writer.Write(0x30315844u); // DX10
        writer.Write(new byte[20]);
        writer.Write(0x00401008);
        writer.Write(new byte[16]);
        writer.Write(mask || linear ? 28 : 29); // Linear data or sRGB albedo
        writer.Write(3);  // D3D10_RESOURCE_DIMENSION_TEXTURE2D
        writer.Write(0);
        writer.Write(1);
        writer.Write(1);
        for (int mip = 0; mip < mipCount; mip++)
        {
            using var level = image.Clone(ctx => ctx.Resize(Math.Max(1, image.Width >> mip),
                Math.Max(1, image.Height >> mip)));
            var bytes = new byte[level.Width * level.Height * 4];
            level.CopyPixelDataTo(bytes);
            writer.Write(bytes);
        }
    }
    var dds = new DDSFile(new FileHandler(stream));
    if (!dds.Read())
    {
        dds.Dispose();
        throw new InvalidDataException("Failed to encode a DDS albedo.");
    }
    return dds;
}

sealed record AppearanceProfile(Dictionary<string, string> WaterTemplates, HashSet<string> Cutouts,
    bool WaterOnly = false, Dictionary<string, string>? NormalMaps = null, HashSet<string>? HighResolution = null);
record FoliageSource(string name, string[] materials, float[][] transforms);
