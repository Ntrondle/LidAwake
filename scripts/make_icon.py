#!/usr/bin/env python3
"""Generate the LidAwake macOS app icon: assets/icon.png (512px) + assets/LidAwake.icns.

Follows the Apple macOS icon grid (824px squircle tile inside 1024px canvas, 100px margin,
0.225 corner radius) rendered at 4x supersampling. Needs Pillow; pngquant shrinks the icns ~3x.
"""

import math
import os
import shutil
import struct
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
SS = 4  # 4x supersampling
N = 1024 * SS
BODY0, BODY = 100 * SS, 824 * SS

TOP_COL = (34, 46, 80)
BOTTOM_COL = (15, 22, 42)
AMBER_LIGHT = (255, 190, 56)
AMBER_DEEP = (242, 118, 22)
WHITE = (255, 255, 255)


def u(v: float) -> float:
    return BODY0 + v * BODY


def box(x0: float, y0: float, x1: float, y1: float) -> list[float]:
    return [u(x0), u(y0), u(x1), u(y1)]


def lerp_color(c1, c2, t: float):
    t = min(max(t, 0.0), 1.0)
    return tuple(round(a + (b - a) * t) for a, b in zip(c1, c2))


def draw_thick_arc(
    layer: Image.Image,
    cx: float,
    cy: float,
    radius: float,
    thickness: float,
    start_deg: float,
    end_deg: float,
    col_start,
    col_end,
) -> None:
    """Draw a smooth anti-aliased gradient arc with circular endcaps."""
    d = ImageDraw.Draw(layer)
    half_w = thickness / 2.0
    steps = max(180, int(abs(end_deg - start_deg) * 3))
    for i in range(steps + 1):
        t = i / steps
        ang = math.radians(start_deg + (end_deg - start_deg) * t)
        x = cx + radius * math.cos(ang)
        y = cy + radius * math.sin(ang)
        col = lerp_color(col_start, col_end, t) + (255,)
        d.ellipse([x - half_w, y - half_w, x + half_w, y + half_w], fill=col)


def make_icon() -> Image.Image:
    img = Image.new("RGBA", (N, N), (0, 0, 0, 0))

    # Soft macOS drop shadow under the tile
    sh = Image.new("L", (N, N), 0)
    ImageDraw.Draw(sh).rounded_rectangle(box(0, 0.02, 1, 1.02), radius=0.225 * BODY, fill=120)
    sh = sh.filter(ImageFilter.GaussianBlur(14 * SS))
    img.paste((0, 0, 0, 255), (0, 0), sh)

    # Squircle tile mask
    mask = Image.new("L", (N, N), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box(0, 0, 1, 1), radius=0.225 * BODY, fill=255)

    # Deep twilight vertical gradient
    grad = Image.new("RGBA", (1, N))
    for y in range(N):
        t = min(max((y - BODY0) / BODY, 0.0), 1.0)
        grad.putpixel((0, y), lerp_color(TOP_COL, BOTTOM_COL, t) + (255,))
    grad = grad.resize((N, N))
    img.paste(grad, (0, 0), mask)

    # Subtle warm ambient glow in the center (clipped to tile)
    glow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse(box(0.18, 0.16, 0.82, 0.80), fill=(255, 152, 32, 58))
    glow = glow.filter(ImageFilter.GaussianBlur(70 * SS))
    glow_clip = Image.new("L", (N, N), 0)
    glow_clip.paste(glow.getchannel("A"), (0, 0), mask)
    glow.putalpha(glow_clip)
    img.alpha_composite(glow)

    # Subtle top rim highlight inside squircle
    rim = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ImageDraw.Draw(rim).rounded_rectangle(
        box(0.004, 0.004, 0.996, 0.996),
        radius=0.222 * BODY,
        outline=(255, 255, 255, 34),
        width=int(3 * SS),
    )
    img.alpha_composite(rim)

    # Timer ring (subtle track + bright amber countdown arc)
    cx, cy = u(0.50), u(0.50)
    ring_r = 0.378 * BODY
    ring_t = 0.046 * BODY

    track = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    td = ImageDraw.Draw(track)
    td.ellipse(
        [cx - ring_r - ring_t / 2, cy - ring_r - ring_t / 2, cx + ring_r + ring_t / 2, cy + ring_r + ring_t / 2],
        outline=(255, 255, 255, 36),
        width=int(round(ring_t)),
    )
    img.alpha_composite(track)

    # Soft glow under amber arc
    arc_layer = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    # 12 o'clock (-90 deg) sweeping clockwise ~260 deg to ~8:30 position
    draw_thick_arc(arc_layer, cx, cy, ring_r, ring_t, -90.0, 175.0, AMBER_LIGHT, AMBER_DEEP)

    arc_glow = arc_layer.filter(ImageFilter.GaussianBlur(14 * SS))
    # Reduce glow alpha slightly
    ga = arc_glow.getchannel("A").point(lambda v: int(v * 0.45))
    arc_glow.putalpha(ga)
    img.alpha_composite(arc_glow)
    img.alpha_composite(arc_layer)

    # Minimalist crisp laptop silhouette in center
    laptop = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ld = ImageDraw.Draw(laptop)

    # Screen bezel (rounded rectangle)
    scr_x0, scr_y0, scr_x1, scr_y1 = 0.295, 0.345, 0.705, 0.615
    ld.rounded_rectangle(
        box(scr_x0, scr_y0, scr_x1, scr_y1),
        radius=0.040 * BODY,
        fill=WHITE + (255,),
    )
    # Inner dark screen cutout
    pad = 0.034
    ld.rounded_rectangle(
        box(scr_x0 + pad, scr_y0 + pad, scr_x1 - pad, scr_y1 - pad),
        radius=0.018 * BODY,
        fill=(22, 31, 56, 255),
    )

    # Sleek laptop base bar
    base_y0, base_y1 = 0.632, 0.678
    ld.rounded_rectangle(
        box(0.240, base_y0, 0.760, base_y1),
        radius=0.023 * BODY,
        fill=WHITE + (255,),
    )
    # Subtle center thumb notch on the base
    ld.rounded_rectangle(
        box(0.448, base_y0, 0.552, base_y0 + 0.017),
        radius=0.008 * BODY,
        fill=(185, 198, 222, 255),
    )

    # Drop shadow behind laptop
    lap_sh = laptop.getchannel("A").filter(ImageFilter.GaussianBlur(10 * SS))
    lap_sh = lap_sh.point(lambda v: int(v * 0.45))
    img.paste((0, 0, 0, 255), (0, int(6 * SS)), lap_sh)
    img.alpha_composite(laptop)

    # Glowing amber sun emblem centered inside the laptop screen
    sun = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sun)
    scx = u(0.50)
    scy = u((scr_y0 + scr_y1) / 2.0)
    sun_r = 0.044 * BODY
    sd.ellipse([scx - sun_r, scy - sun_r, scx + sun_r, scy + sun_r], fill=AMBER_LIGHT + (255,))

    ray_inner = 0.064 * BODY
    ray_outer = 0.088 * BODY
    ray_w = 0.015 * BODY
    for k in range(8):
        ang = math.radians(k * 45.0)
        x0 = scx + ray_inner * math.cos(ang)
        y0 = scy + ray_inner * math.sin(ang)
        x1 = scx + ray_outer * math.cos(ang)
        y1 = scy + ray_outer * math.sin(ang)
        sd.line([(x0, y0), (x1, y1)], fill=AMBER_LIGHT + (255,), width=int(round(ray_w)))
        r_cap = ray_w / 2.0
        sd.ellipse([x0 - r_cap, y0 - r_cap, x0 + r_cap, y0 + r_cap], fill=AMBER_LIGHT + (255,))
        sd.ellipse([x1 - r_cap, y1 - r_cap, x1 + r_cap, y1 + r_cap], fill=AMBER_LIGHT + (255,))

    sun_glow = sun.filter(ImageFilter.GaussianBlur(10 * SS))
    img.alpha_composite(sun_glow)
    img.alpha_composite(sun)

    return img.resize((1024, 1024), Image.Resampling.LANCZOS)


def write_icon_set(icon: Image.Image) -> None:
    assets_dir = os.path.join(ROOT, "assets")
    os.makedirs(assets_dir, exist_ok=True)

    png_path = os.path.join(assets_dir, "icon.png")
    icon.resize((512, 512), Image.Resampling.LANCZOS).save(png_path, optimize=True)
    if shutil.which("pngquant"):
        subprocess.run(
            ["pngquant", "--quality=80-100", "--speed=1", "--strip", "--force", "--ext", ".png", png_path],
            check=True,
        )

    # Direct .icns writer so embedded PNGs keep pngquant compression
    types = [
        ("icp4", 16), ("icp5", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512),
        ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512), ("ic10", 1024),
    ]
    entries = []
    with tempfile.TemporaryDirectory() as tmp:
        for code, px in types:
            f = os.path.join(tmp, f"{code}.png")
            icon.resize((px, px), Image.Resampling.LANCZOS).save(f)
            if shutil.which("pngquant"):
                subprocess.run(
                    ["pngquant", "--quality=80-100", "--speed=1", "--strip", "--force", "--ext", ".png", f],
                    check=True,
                )
            with open(f, "rb") as fh:
                data = fh.read()
            entries.append(code.encode() + struct.pack(">I", 8 + len(data)) + data)

    body = b"".join(entries)
    icns_path = os.path.join(assets_dir, "LidAwake.icns")
    with open(icns_path, "wb") as out:
        out.write(b"icns" + struct.pack(">I", 8 + len(body)) + body)

    print(f"wrote {png_path} ({os.path.getsize(png_path)} bytes) and {icns_path} ({os.path.getsize(icns_path)} bytes)")


def main() -> None:
    icon = make_icon()
    write_icon_set(icon)


if __name__ == "__main__":
    main()
