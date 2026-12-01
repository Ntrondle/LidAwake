#!/usr/bin/env python3
"""Capture assets/screenshot.png deterministically using LidAwake's built-in headless renderer.

Works identically on local macOS and headless/CI macOS runners (no Screen Recording permission
or AppleScript required). Renders both the idle and active menu-bar popovers side by side
under a crisp macOS menu bar strip with rounded corners, popover arrows, and soft drop shadows.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT_PATH = ROOT / "assets" / "screenshot.png"


def find_binary() -> Path:
    if env_bin := os.environ.get("LIDAWAKE_BIN"):
        return Path(env_bin)
    for rel in (
        ".build/release/LidAwake",
        ".build/arm64-apple-macosx/release/LidAwake",
        ".build/debug/LidAwake",
        "build/LidAwake.app/Contents/MacOS/LidAwake",
    ):
        p = ROOT / rel
        if p.exists():
            return p
    raise SystemExit("LidAwake binary not found; build with `swift build -c release` or set LIDAWAKE_BIN")


def load_font(size: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = [
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/HelveticaNeue.ttc",
        "/System/Library/Fonts/Helvetica.ttc",
    ]
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size, index=0)
            except Exception:
                pass
    return ImageFont.load_default()


def build_popover(inner: Image.Image, s: int = 2) -> Image.Image:
    """Wrap a rendered MenuBarView image in macOS popover chrome (arrow, rounded corners, border)."""
    inner = inner.convert("RGBA")
    iw, ih = inner.size
    arrow_h = 12 * s
    arrow_half_w = 13 * s
    radius = 12 * s
    bg_col = inner.getpixel((iw // 2, 2))

    total_w = iw
    total_h = ih + arrow_h

    # Rounded body mask + arrow polygon mask
    mask = Image.new("L", (total_w, total_h), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle([0, arrow_h, total_w - 1, total_h - 1], radius=radius, fill=255)
    cx = total_w // 2
    md.polygon(
        [(cx - arrow_half_w, arrow_h + 1), (cx, 0), (cx + arrow_half_w, arrow_h + 1)],
        fill=255,
    )

    body = Image.new("RGBA", (total_w, total_h), bg_col)
    body.paste(inner, (0, arrow_h))

    popover = Image.new("RGBA", (total_w, total_h), (0, 0, 0, 0))
    popover.paste(body, (0, 0), mask)

    # Subtle 1px outline around rounded box
    outline = Image.new("RGBA", (total_w, total_h), (0, 0, 0, 0))
    od = ImageDraw.Draw(outline)
    od.rounded_rectangle(
        [0, arrow_h, total_w - 1, total_h - 1],
        radius=radius,
        outline=(0, 0, 0, 34),
        width=max(1, s // 2),
    )
    od.line([(cx - arrow_half_w, arrow_h), (cx, 0), (cx + arrow_half_w, arrow_h)], fill=(0, 0, 0, 34), width=max(1, s // 2))
    # Clean seam where arrow meets top border
    od.line([(cx - arrow_half_w + s, arrow_h), (cx + arrow_half_w - s, arrow_h)], fill=bg_col, width=s)
    popover = Image.alpha_composite(popover, outline)
    return popover


def make_showcase(idle_img: Image.Image, active_img: Image.Image, sym_idle: Image.Image, sym_active: Image.Image) -> Image.Image:
    s = 2  # Retina 2x
    pop_left = build_popover(idle_img, s=s)
    pop_right = build_popover(active_img, s=s)

    menubar_h = 30 * s
    gap_x = 44 * s
    pad_x = 52 * s
    pad_bottom = 52 * s
    gap_below_bar = 6 * s

    max_pop_h = max(pop_left.height, pop_right.height)
    canvas_w = pad_x * 2 + pop_left.width + gap_x + pop_right.width
    canvas_h = menubar_h + gap_below_bar + max_pop_h + pad_bottom

    # Subtle twilight-slate macOS wallpaper gradient backdrop (matches icon palette, looks crisp on light & dark GitHub)
    top_col = (44, 56, 86)
    bot_col = (24, 32, 54)
    grad = Image.new("RGBA", (1, canvas_h))
    for y in range(canvas_h):
        t = y / max(1, canvas_h - 1)
        c = tuple(round(a + (b - a) * t) for a, b in zip(top_col, bot_col)) + (255,)
        grad.putpixel((0, y), c)
    bg = grad.resize((canvas_w, canvas_h))

    # Round outer showcase card corners
    card_radius = 16 * s
    card_mask = Image.new("L", (canvas_w, canvas_h), 0)
    ImageDraw.Draw(card_mask).rounded_rectangle([0, 0, canvas_w - 1, canvas_h - 1], radius=card_radius, fill=255)
    canvas = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    canvas.paste(bg, (0, 0), card_mask)

    # Translucent macOS light menu bar strip at top (clipped to rounded top corners)
    bar_layer = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    bd = ImageDraw.Draw(bar_layer)
    bd.rectangle([0, 0, canvas_w, menubar_h], fill=(242, 243, 246, 224))
    bd.line([(0, menubar_h - 1), (canvas_w, menubar_h - 1)], fill=(0, 0, 0, 32), width=max(1, s // 2))

    left_x = pad_x
    right_x = pad_x + pop_left.width + gap_x
    left_cx = left_x + pop_left.width // 2
    right_cx = right_x + pop_right.width // 2
    bar_cy = menubar_h // 2

    # Highlight pills in the menu bar directly above each popover arrow
    font = load_font(13 * s)

    # Left menu bar item: moon.zzz icon
    icon_sz = 19 * s
    moon = sym_idle.convert("RGBA").resize((icon_sz, icon_sz), Image.Resampling.LANCZOS)
    pill_l_w = 34 * s
    pill_h = 22 * s
    pill_fill = (206, 210, 218, 255)
    bd.rounded_rectangle(
        [left_cx - pill_l_w // 2, bar_cy - pill_h // 2, left_cx + pill_l_w // 2, bar_cy + pill_h // 2],
        radius=5 * s,
        fill=pill_fill,
    )
    bar_layer.alpha_composite(moon, (left_cx - icon_sz // 2, bar_cy - icon_sz // 2))

    # Right menu bar item: sun.max.fill + "01:15"
    sun = sym_active.convert("RGBA").resize((icon_sz, icon_sz), Image.Resampling.LANCZOS)
    label = "01:15"
    tb = bd.textbbox((0, 0), label, font=font)
    tw, th = tb[2] - tb[0], tb[3] - tb[1]
    spacing = 5 * s
    group_w = icon_sz + spacing + tw
    pill_r_w = group_w + 18 * s
    bd.rounded_rectangle(
        [right_cx - pill_r_w // 2, bar_cy - pill_h // 2, right_cx + pill_r_w // 2, bar_cy + pill_h // 2],
        radius=5 * s,
        fill=pill_fill,
    )
    gx = right_cx - group_w // 2
    bar_layer.alpha_composite(sun, (gx, bar_cy - icon_sz // 2))
    bd.text((gx + icon_sz + spacing, bar_cy - th // 2 - tb[1]), label, fill=(20, 20, 24, 245), font=font)

    # Clip menu bar strip to outer card rounded corners
    bar_clipped = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    bar_clipped.paste(bar_layer, (0, 0), card_mask)
    canvas = Image.alpha_composite(canvas, bar_clipped)

    # Composite both popovers with soft macOS drop shadows
    pop_y = menubar_h + gap_below_bar
    for px, pop in ((left_x, pop_left), (right_x, pop_right)):
        sh = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
        alpha = pop.getchannel("A").point(lambda v: int(v * 0.42))
        sh.paste((0, 0, 0, 255), (px, pop_y + 12 * s), alpha)
        sh = sh.filter(ImageFilter.GaussianBlur(radius=18 * s))
        canvas = Image.alpha_composite(canvas, sh)
        canvas.alpha_composite(pop, (px, pop_y))

    # Subtle outer frame border
    frame = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    ImageDraw.Draw(frame).rounded_rectangle(
        [0, 0, canvas_w - 1, canvas_h - 1],
        radius=card_radius,
        outline=(255, 255, 255, 36),
        width=max(1, s // 2),
    )
    canvas = Image.alpha_composite(canvas, frame)
    return canvas


def main() -> None:
    binary = find_binary()
    with tempfile.TemporaryDirectory(prefix="lidawake_shot_") as tmpdir:
        tmp = Path(tmpdir)
        env = os.environ.copy()
        env["LIDAWAKE_SCREENSHOT_DIR"] = str(tmp)
        subprocess.run([str(binary), "--screenshot", str(tmp)], env=env, check=True, timeout=30)

        idle_path = tmp / "idle.png"
        active_path = tmp / "active.png"
        sym_idle_path = tmp / "symbol_idle.png"
        sym_active_path = tmp / "symbol_active.png"
        for p in (idle_path, active_path, sym_idle_path, sym_active_path):
            if not p.exists():
                raise SystemExit(f"Expected rendered asset missing: {p}")

        showcase = make_showcase(
            Image.open(idle_path),
            Image.open(active_path),
            Image.open(sym_idle_path),
            Image.open(sym_active_path),
        )

        OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
        showcase.save(OUT_PATH, format="PNG", optimize=True)

        if shutil.which("pngquant"):
            subprocess.run(
                ["pngquant", "--force", "--quality=80-95", "--output", str(OUT_PATH), str(OUT_PATH)],
                check=False,
            )

        print(f"Saved {OUT_PATH} ({showcase.width}x{showcase.height}, {OUT_PATH.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
