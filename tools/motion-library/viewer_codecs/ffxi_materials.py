"""Build material-aware DD2 texture atlases in the original FFXI UV space."""

from functools import lru_cache
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy.ndimage import binary_closing, distance_transform_edt, gaussian_filter


DETAIL_SHEET = Path(__file__).with_name("ffxi-material-detail.png")
PATINA_SHEET = Path(__file__).with_name("ffxi-metal-patina.png")
LEATHER_SHEET = Path(__file__).with_name("ffxi-leather-grain.png")
BRUSHED_SHEET = Path(__file__).with_name("ffxi-brushed-steel-detail.png")
CHAINMAIL_SHEET = Path(__file__).with_name("ffxi-chainmail-detail.png")
MATERIALS = ("gold", "steel", "leather", "cloth", "colored metal", "chainmail")
GOLD, STEEL, LEATHER, CLOTH, COLORED_METAL, CHAINMAIL = range(len(MATERIALS))
METALLIC = np.array([0.99, 0.88, 0.0, 0.0, 0.88, 0.92])
# The blue plates have a satin finish. Keep more of the source color
# visible under bright environmental reflections in DD2.
ROUGHNESS = np.array([0.22, 0.34, 0.71, 0.88, 0.44, 0.36])
RELIEF_STRENGTH = (0.48, 0.85, 4.4, 2.0, 1.15, 4.2)
GRAIN_CONTRAST = (0.10, 0.25, 0.67, 0.32, 0.20, 0.56)
PATINA_ROUGHNESS = {GOLD: 36, STEEL: 32, COLORED_METAL: 24, CHAINMAIL: 22}

# The local Adaman Hauberk atlas has a mail panel behind the crossed straps
# and two sleeve strips. Coordinates are in its original 128 x 256 pixels.
ADAMAN_MAIL_PANELS = (
    ((44, 0), (91, 0), (96, 16), (44, 16)),
    ((40, 38), (54, 22), (78, 23), (98, 42), (66, 74), (40, 57)),
    ((93, 54), (109, 38), (107, 75), (83, 75)),
    ((0, 149), (29, 149), (29, 225), (0, 225)),
    ((52, 149), (76, 149), (79, 225), (52, 225)),
)
# Strap silhouettes on the original Adaman atlas, including the dark leather
# in the X on the back and the two horizontal bands below it.
ADAMAN_LEATHER_PANELS = (
    ((28, 43), (48, 23), (58, 17), (80, 17), (99, 30), (103, 38),
     (98, 42), (77, 23), (61, 23), (53, 27), (33, 48)),
    ((25, 46), (31, 43), (67, 71), (74, 75), (67, 81), (61, 80), (29, 55)),
    ((66, 73), (120, 25), (127, 23), (127, 32), (76, 79), (66, 83)),
    ((40, 78), (107, 78), (107, 85), (39, 86)),
    ((39, 90), (127, 90), (127, 96), (39, 98)),
)


# The original upper chest clasp and rivet island. Keep its painted linework
# legible while the underlying metalness still supplies moving highlights.
ADAMAN_CHEST_HARDWARE = ((0, 12), (29, 11), (38, 12), (37, 23), (44, 39), (33, 53), (0, 53))


def classify_atlas(image, profile=""):
    """Infer material masks from the source atlas at its original resolution."""
    pixels = np.asarray(image.convert("RGBA")).astype(np.int16)
    red, green, blue, alpha = pixels.transpose(2, 0, 1)
    visible = alpha >= 128
    blue_purple = (blue >= red + 4) & (blue >= green + 4)
    if profile == "adaman-hauberk":
        blue_purple |= binary_closing(blue_purple) & (blue >= red - 2) & (blue >= green - 2)
    warm = (red >= green + 3) & (green >= blue + 3)
    gold = (red >= 64) & (green >= red * .76) & (blue <= green * .86) & (green >= blue + 9)
    gold &= visible
    if gold.any():
        # Keep the darker texels next to a narrow gold edge on the same material.
        gold |= visible & warm & (green >= red * .77) & (distance_transform_edt(~gold) <= 1)
    labels = np.full(alpha.shape, STEEL, dtype=np.uint8)
    labels[blue_purple] = COLORED_METAL if profile == "adaman-hauberk" else CLOTH
    labels[warm & visible] = LEATHER
    labels[gold] = GOLD
    labels[~visible] = CLOTH
    if profile == "adaman-hauberk" and image.size == (128, 256):
        panels = Image.new("1", image.size)
        draw = ImageDraw.Draw(panels)
        for polygon in ADAMAN_MAIL_PANELS:
            draw.polygon(polygon, fill=1)
        # The polygons find the rings. The color masks retain the brown
        # straps and gold bands that cross the same UV islands.
        mail = np.asarray(panels) & visible & ~warm & ~gold & ~blue_purple
        labels[mail] = CHAINMAIL
        straps = Image.new("1", image.size)
        draw = ImageDraw.Draw(straps)
        for polygon in ADAMAN_LEATHER_PANELS:
            draw.polygon(polygon, fill=1)
        # Bright neutral studs and gold hardware keep their metal properties.
        hardware = (red >= 92) & ((red - blue < 22) | gold)
        labels[np.asarray(straps) & visible & ~blue_purple & ~hardware] = LEATHER
    return labels


def high_pass(image, size, blur):
    tile = image.convert("L").resize((size, size), Image.Resampling.LANCZOS)
    detail = np.asarray(tile, dtype=np.float32) - np.asarray(
        tile.filter(ImageFilter.GaussianBlur(blur)), dtype=np.float32
    )
    return np.clip(detail / max(detail.std() * 2.4, 1), -1, 1)


@lru_cache(maxsize=1)
def detail_tiles():
    """High-pass the generated swatches so they contribute texture, not lighting."""
    with Image.open(DETAIL_SHEET) as source:
        width, height = source.size
        tiles = []
        for i in range(4):
            x, y = i % 2 * (width // 2), i // 2 * (height // 2)
            tile = source.crop((x + 10, y + 10, x + width // 2 - 10, y + height // 2 - 10))
            tiles.append(high_pass(tile, 192, 5))
    return tuple(tiles)


@lru_cache(maxsize=3)
def surface_tile(material):
    if material == LEATHER:
        with Image.open(LEATHER_SHEET) as source:
            width, height = source.size
            tile = source.crop((width // 3, height // 3, width * 2 // 3, height * 2 // 3))
            return high_pass(tile, 384, 28)
    if material == COLORED_METAL:
        with Image.open(BRUSHED_SHEET) as source:
            return high_pass(source, 384, 7)
    with Image.open(CHAINMAIL_SHEET) as source:
        width, height = source.size
        tile = source.crop((width * 3 // 8, height * 3 // 8, width * 5 // 8, height * 5 // 8))
        return high_pass(tile, 384, 24)


@lru_cache(maxsize=2)
def patina_tile(gold):
    """Sample broad areas of burnishing and tarnish for metal roughness."""
    with Image.open(PATINA_SHEET) as source:
        width, height = source.size
        left = 0 if gold else width // 2
        margin = width // 24
        swatch = source.crop((left + margin, margin, left + width // 2 - margin, height - margin))
        tile = swatch.convert("L").resize((256, 256), Image.Resampling.LANCZOS)
        tone = np.asarray(tile.filter(ImageFilter.GaussianBlur(3)), dtype=np.float32)
    return np.clip((tone - tone.mean()) / max(tone.std() * 2, 1), -1, 1)


def byte_image(array):
    return Image.fromarray(np.clip(np.rint(array), 0, 255).astype(np.uint8))


def tile_indices(length, size):
    # Mirror alternate tiles to match the samples across tile boundaries.
    indices = np.arange(length) % (2 * size)
    return np.minimum(indices, 2 * size - 1 - indices)


def material_tone(rgb, mask):
    """Read broad source colors without carrying the old painted grain forward."""
    weight = mask.astype(np.float32)
    coverage = gaussian_filter(weight, 2.0)
    summed = gaussian_filter(rgb * weight[:, :, None], (2.0, 2.0, 0))
    return np.divide(summed, coverage[:, :, None], out=rgb.copy(), where=coverage[:, :, None] > .001)


def enhanced_atlas(image, longest_side, profile=""):
    """Return base color/inverse metalness, tangent normal/roughness and ATOC."""
    image = image.convert("RGBA")
    ratio = longest_side / max(image.size)
    size = tuple(max(4, round(length * ratio)) for length in image.size)
    original_labels = classify_atlas(image, profile)
    original_rgb = np.asarray(image.convert("RGB"), dtype=np.float32)
    color = image.convert("RGB").resize(size, Image.Resampling.LANCZOS)
    source_rgb = np.asarray(color)
    base = source_rgb.astype(np.float32)
    width, height = size
    relief = np.zeros((height, width), dtype=np.float32)
    roughness_detail = np.zeros_like(relief)
    cavity = np.full((height, width), 255, dtype=np.uint8)
    tiles = detail_tiles()
    for i in np.unique(original_labels):
        member = original_labels == i
        mask = Image.fromarray(member.astype(np.uint8) * 255)
        # Feather the assignment at source scale to preserve strap edges.
        strength = np.asarray(mask.filter(ImageFilter.GaussianBlur(.48)).resize(size, Image.Resampling.BILINEAR))
        y, x = np.nonzero(strength > 3)
        weight = strength[y, x].astype(np.float32) / 255
        tile = surface_tile(i) if i in (COLORED_METAL, CHAINMAIL, LEATHER) else tiles[i]
        repeat = 448 if i == CHAINMAIL else 256 if i == LEATHER else 384 if i == COLORED_METAL else 192
        tile_size = max(32, round(repeat * longest_side / 4096))
        local = np.asarray(Image.fromarray(tile).resize((tile_size, tile_size), Image.Resampling.BILINEAR))
        sample = (tile_indices(height, tile_size)[y], tile_indices(width, tile_size)[x])
        noise = local[sample]
        original = source_rgb[y, x].astype(np.float32)
        if i == GOLD:
            # Keep the original narrow painted trim intact.
            toned = original
        else:
            coarse = byte_image(material_tone(original_rgb, member)).resize(size, Image.Resampling.BILINEAR)
            toned = np.asarray(coarse)[y, x].astype(np.float32)
        gain = np.minimum(1 + noise * GRAIN_CONTRAST[i], 255 / np.maximum(toned.max(axis=1), 1))
        base[y, x] += weight[:, None] * (toned * gain[:, None] - original)
        relief[y, x] += weight * noise * RELIEF_STRENGTH[i]
        if i == LEATHER:
            roughness_detail[y, x] -= weight * noise * 30
        if i in PATINA_ROUGHNESS:
            patina_size = max(32, round(960 * longest_side / 4096))
            patina = Image.fromarray(patina_tile(i == GOLD)).resize(
                (patina_size, patina_size), Image.Resampling.BILINEAR
            )
            worn = np.asarray(patina)[tile_indices(height, patina_size)[y], tile_indices(width, patina_size)[x]]
            roughness_detail[y, x] -= weight * (worn * PATINA_ROUGHNESS[i] + noise * 9)
        if i == CHAINMAIL:
            cavity[y, x] = (255 - weight * np.clip(33 - noise * 41, 0, 74)).astype(np.uint8)
    if profile == "adaman-hauberk" and image.size == (128, 256):
        hardware = Image.new("L", image.size)
        draw = ImageDraw.Draw(hardware)
        draw.polygon(ADAMAN_CHEST_HARDWARE, fill=255)
        draw.rectangle((0, 53, 9, 145), fill=255)  # Front lacing and eyelets
        rgb_max = original_rgb.max(axis=2)
        rgb_min = original_rgb.min(axis=2)
        neutral_studs = (rgb_max >= 92) & (rgb_max - rgb_min < 22) & (original_labels == STEEL)
        hardware = Image.fromarray(np.maximum(np.asarray(hardware), neutral_studs.astype(np.uint8) * 255))
        coverage = np.asarray(hardware.filter(ImageFilter.GaussianBlur(.55)).resize(size, Image.Resampling.BILINEAR))
        weight = coverage.astype(np.float32) / 255
        base += (.86 * weight[:, :, None]) * (source_rgb - base)
        relief *= 1 - .62 * weight
    color = byte_image(base).convert("RGBA")
    metal = byte_image(255 * (1 - METALLIC[original_labels])).resize(size, Image.Resampling.BILINEAR)
    color.putalpha(metal)

    dy, dx = np.gradient(relief)
    strength = 0.38 * longest_side / 4096
    nx, ny = -dx * strength, -dy * strength
    scale = 1 / np.sqrt(nx * nx + ny * ny + 1)
    roughness = byte_image(255 * ROUGHNESS[original_labels]).resize(size, Image.Resampling.BILINEAR)
    roughness = byte_image(np.asarray(roughness, dtype=np.float32) + roughness_detail)
    normal = Image.merge("RGBA", (byte_image(127.5 * (1 + nx * scale)), byte_image(127.5 * (1 + ny * scale)),
                                  byte_image(127.5 * (1 + scale)), roughness))
    opacity = image.getchannel("A").resize(size, Image.Resampling.NEAREST)
    white = Image.new("L", size, 255)
    atoc = Image.merge("RGBA", (opacity, Image.new("L", size), Image.fromarray(cavity), white))
    return color, normal, atoc
