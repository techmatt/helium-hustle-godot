"""Generate 16x16 solid-color PNG resource icons for Helium Hustle."""
import struct
import zlib
import os

OUT_DIR = "C:/Code/helium-hustle-godot/godot/assets/icons/resources"

# resource_id -> (R, G, B) as 0-255 integers, matching left_sidebar.gd colors
RESOURCES = {
    "boredom": (0.55, 0.55, 0.55),
    "eng":     (1.00, 0.85, 0.00),
    "proc":    (0.80, 0.20, 0.80),
    "land":    (0.40, 0.70, 0.30),
    "cred":    (0.20, 0.85, 0.20),
    "reg":     (0.60, 0.42, 0.22),
    "ice":     (0.70, 0.92, 1.00),
    "he3":     (0.50, 0.50, 1.00),
    "ti":      (0.80, 0.80, 0.80),
    "cir":     (0.30, 0.80, 0.70),
    "prop":    (0.40, 0.70, 0.95),
    "sci":     (0.70, 0.50, 0.90),
}

SIZE = 16


def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    length = struct.pack(">I", len(data))
    body = chunk_type + data
    crc = struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)
    return length + body + crc


def make_solid_png(r: float, g: float, b: float, size: int = 16) -> bytes:
    ri, gi, bi = int(r * 255 + 0.5), int(g * 255 + 0.5), int(b * 255 + 0.5)
    # PNG signature
    sig = b"\x89PNG\r\n\x1a\n"
    # IHDR: width, height, bit_depth=8, color_type=2 (RGB), compress=0, filter=0, interlace=0
    ihdr_data = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    ihdr = _png_chunk(b"IHDR", ihdr_data)
    # IDAT: raw scanlines with filter byte 0 per row
    row = bytes([0]) + bytes([ri, gi, bi] * size)
    raw = row * size
    compressed = zlib.compress(raw, 9)
    idat = _png_chunk(b"IDAT", compressed)
    # IEND
    iend = _png_chunk(b"IEND", b"")
    return sig + ihdr + idat + iend


os.makedirs(OUT_DIR, exist_ok=True)
for res_id, (r, g, b) in RESOURCES.items():
    path = os.path.join(OUT_DIR, f"{res_id}.png")
    data = make_solid_png(r, g, b, SIZE)
    with open(path, "wb") as f:
        f.write(data)
    print(f"  {res_id}.png  rgb({int(r*255)}, {int(g*255)}, {int(b*255)})")

print(f"\nGenerated {len(RESOURCES)} icons in {OUT_DIR}")
