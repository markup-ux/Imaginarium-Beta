using System.Collections;
using System.Numerics;
using System.Text;
using ReeLib;
using ReeLib.Bvh;
using ReeLib.Coco;
using ReeLib.Pfb;

string zone = args[0];
string folder = Path.GetFullPath(args[1]);
string schema = args[2];
string label = zone.ToLowerInvariant();
string meshPath = Path.Combine(folder, $"{label}.mcol.29030");
string terrainPath = Path.Combine(folder, $"{label}-floor-terrain.mcol.29030");
string cocoPath = Path.Combine(folder, $"{label}-floor.coco.11");
string prefabPath = Path.Combine(folder, $"{label}-floor.pfb.18");
string nativePath = $"concept_zones/{label}/{label}-floor-terrain.mcol";

Vector3 min, max;
using (var reader = new BinaryReader(File.OpenRead(meshPath)))
{
    if (reader.ReadUInt32() != 0x4c4f434d) throw new InvalidDataException(meshPath);
    reader.BaseStream.Position = 80;
    long treeOffset = reader.ReadInt64();
    reader.BaseStream.Position = 48 + treeOffset;
    min = new Vector3(reader.ReadSingle(), reader.ReadSingle(), reader.ReadSingle());
    reader.ReadInt32();
    max = new Vector3(reader.ReadSingle(), reader.ReadSingle(), reader.ReadSingle());
    if (min.X >= max.X || min.Z >= max.Z || min.Y > max.Y)
        throw new InvalidDataException($"Invalid collision bounds {min} {max}");
}

File.Copy(meshPath, terrainPath, true);
using (var stream = File.Open(terrainPath, FileMode.Open, FileAccess.ReadWrite))
using (var reader = new BinaryReader(stream, Encoding.Unicode, true))
using (var output = new BinaryWriter(stream, Encoding.Unicode, true))
{
    if (reader.ReadUInt32() != 0x4c4f434d) throw new InvalidDataException(terrainPath);
    stream.Position = 8;
    if (reader.ReadUInt32() != 1) throw new InvalidDataException("profile count");
    stream.Position = 16;
    long outerTable = reader.ReadInt64();
    stream.Position = 48;
    if (reader.ReadUInt32() != 1) throw new InvalidDataException("bvh profile");
    stream.Position = 112;
    long innerTable = 32 + reader.ReadInt64();
    byte[] oldName = Encoding.Unicode.GetBytes("TerrainDefault\0");
    byte[] name = new byte[oldName.Length];
    Encoding.Unicode.GetBytes("cpt_Default\0").CopyTo(name, 0);
    foreach (var table in new[] { (Start: innerTable, Base: 32L), (Start: outerTable, Base: 0L) })
    {
        stream.Position = table.Start;
        long relativeName = reader.ReadInt64();
        if (reader.ReadInt64() != 0) throw new InvalidDataException("secondary profile");
        long target = table.Base + relativeName;
        stream.Position = target;
        byte[] found = reader.ReadBytes(oldName.Length);
        if (!found.AsSpan().SequenceEqual(oldName))
            throw new InvalidDataException("Unexpected collision profile name");
        stream.Position = table.Start + 8;
        output.Write(relativeName);
        stream.Position = target;
        output.Write(name);
    }
}

var coco = new CocoFile(new FileHandler(new MemoryStream(), cocoPath));
coco.CollisionMeshPaths.Add(nativePath);
var tree = new CocoTree { ukn = 1 };
var node = new McolCompositeCollider
{
    nodeType = 6,
    treeIndex = 0,
    mcolFile = nativePath,
    matrix = ReeLib.via.mat4.Identity,
};
tree.Nodes.Add(node);
var entry = new Entry { boundMin = min, boundMax = max };
entry.SetLeafIndex(0);
tree.Tree.entries.Add(entry);
coco.Trees.Add(tree);
if (!coco.WriteTo(cocoPath)) throw new IOException(cocoPath);

var options = new RszFileOption(GameName.dd2, new RszParser(schema));
var prefab = new PfbFile(options, new FileHandler(new MemoryStream(), prefabPath));
var gameObject = new PfbGameObject
{
    Instance = prefab.RSZ.CreateInstance("via.GameObject"),
};
gameObject.Instance.SetFieldValue(0, $"ConceptZonesFloor_{label}");
gameObject.Instance.SetFieldValue(2, true);
gameObject.Instance.SetFieldValue(3, false);
gameObject.Instance.SetFieldValue(4, 1f);
var transform = prefab.RSZ.CreateInstance("via.Transform");
transform.SetFieldValue(1, Quaternion.Identity);
transform.SetFieldValue(2, Vector3.One);
gameObject.Components.Add(transform);
var collider = prefab.RSZ.CreateInstance("via.physics.CompositeColliderSet");
collider.SetFieldValue(0, true);
((IList)collider.Values[4]).Add($"concept_zones/{label}/{label}-floor.coco");
gameObject.Components.Add(collider);
prefab.AddGameObject(gameObject, null, -1);
if (!prefab.WriteTo(prefabPath)) throw new IOException(prefabPath);

var check = new CocoFile(new FileHandler(cocoPath));
if (!check.Read() || check.Trees.Count != 1 || ((McolCompositeCollider)check.Trees[0].Nodes[0]).mcolFile != nativePath)
    throw new InvalidDataException("Collision tree read-back failed");
var checkPrefab = new PfbFile(options, new FileHandler(prefabPath));
if (!checkPrefab.Read()) throw new InvalidDataException(prefabPath);
checkPrefab.SetupGameObjects();
if (checkPrefab.Root.Components.Count != 2 ||
    (string)((IList)checkPrefab.Root.Components[1].Values[4])[0] != $"concept_zones/{label}/{label}-floor.coco")
    throw new InvalidDataException("Native prefab read-back failed");
Console.WriteLine($"{label} floor prefab verified, bounds {min} .. {max}");
