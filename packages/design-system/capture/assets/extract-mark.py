"""Cut the EgvoX mark out of the owner's icon master, keeping its pixels: only the white tile becomes transparent.

Run once when the master changes: python3 packages/design-system/capture/assets/extract-mark.py (needs Pillow)
"""
from pathlib import Path

from PIL import Image

SOURCE = Path(__file__).parent / "source"
INSIDE_TILE = (150, 200, 1104, 1046)  # the mark with a margin, clear of the tile's edge and shadow
WHITE, SOLID = 250, 200  # darkest channel: tile grain stays above WHITE, artwork stays below SOLID

image = Image.open(SOURCE / "egvox-icon-master.webp").convert("RGB").crop(INSIDE_TILE)
pixels = []
for color in image.getdata():
    alpha = min(1.0, max(0.0, (WHITE - min(color)) / (WHITE - SOLID)))
    # Remove the white that anti-aliasing mixed into the edge.
    solid = color if alpha in (0.0, 1.0) else tuple(max(0, round(255 - (255 - c) / alpha)) for c in color)
    pixels.append((*solid, round(alpha * 255)) if alpha else (255, 255, 255, 0))
mark = Image.new("RGBA", image.size)
mark.putdata(pixels)
mark = mark.crop(mark.getchannel("A").getbbox())
mark.save(SOURCE / "egvox-mark.png", optimize=True)
print(mark.size)
