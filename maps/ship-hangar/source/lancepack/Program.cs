using System.Numerics;
using ReeLib;
using SixLabors.ImageSharp;
using SixLabors.ImageSharp.PixelFormats;
using SixLabors.ImageSharp.Processing;

if (args.Length < 2 || args.Length % 2 != 0)
{
    Console.Error.WriteLine("Usage: LancePack <albedo.png> <out.tex.251211553> [more pairs...]");
    return 1;
}

for (int i = 0; i < args.Length; i += 2)
    Encode(args[i], args[i + 1]);
return 0;

static void Encode(string sourcePath, string destinationPath)
{
string source = Path.GetFullPath(sourcePath);
string destination = Path.GetFullPath(destinationPath);
using var image = Image.Load<Rgba32>(source);
if (image.Width != image.Height || image.Width < 64)
    throw new InvalidDataException($"Albedo must be a square image, got {image.Width}x{image.Height}.");

int mipCount = 1 + BitOperations.Log2((uint)image.Width);
var stream = new MemoryStream();
using (var writer = new BinaryWriter(stream, System.Text.Encoding.ASCII, true))
{
    writer.Write(0x20534444u);
    writer.Write(124);
    writer.Write(0x0002100f);
    writer.Write(image.Height);
    writer.Write(image.Width);
    writer.Write(image.Width * 4);
    writer.Write(0);
    writer.Write(mipCount);
    writer.Write(new byte[44]);
    writer.Write(32);
    writer.Write(4);
    writer.Write(0x30315844u);
    writer.Write(new byte[20]);
    writer.Write(0x00401008);
    writer.Write(new byte[16]);
    writer.Write(29); // R8G8B8A8_UNORM_SRGB. Mip 0 is the source, uncompressed.
    writer.Write(3);
    writer.Write(0);
    writer.Write(1);
    writer.Write(1);
    for (int mip = 0; mip < mipCount; mip++)
    {
        int width = Math.Max(1, image.Width >> mip);
        int height = Math.Max(1, image.Height >> mip);
        using Image<Rgba32> level = mip == 0
            ? image.Clone()
            : image.Clone(ctx => ctx.Resize(width, height));
        var bytes = new byte[level.Width * level.Height * 4];
        level.CopyPixelDataTo(bytes);
        writer.Write(bytes);
    }
}

stream.Position = 0;
var dds = new DDSFile(new FileHandler(stream));
if (!dds.Read())
    throw new InvalidDataException("Failed to read the encoded DDS albedo.");
Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
using var native = new TexFile(new FileHandler());
native.ChangeVersion("DD2");
native.LoadDataFromDDS(dds);
using var output = File.Create(destination);
native.WriteTo(new FileHandler(output, destination));
Console.WriteLine($"Albedo {Path.GetFileName(destination)} {image.Width}x{image.Height}, {mipCount} mips, {new FileInfo(destination).Length} bytes.");
}
