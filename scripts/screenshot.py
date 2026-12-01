#!/usr/bin/env python3
"""Capture assets/screenshot.png deterministically using LidAwake's built-in 3x HiDPI screenshot mode.

Works identically on local macOS and headless/CI macOS runners (no Screen Recording permission,
sudo, or AppleScript required). Renders both the Active timer popover and the Idle + Options
popover on a transparent canvas with floating macOS menu bars, pointer arrows, and soft shadows.
"""

from __future__ import annotations

import os
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT_PATH = ROOT / "assets" / "screenshot.png"
SCALE = 3  # 3x supersampled capture downsampled to crisp 2x Retina


def find_binary() -> Path:
    if env_bin := os.environ.get("LIDAWAKE_BIN"):
        return Path(env_bin)

    candidates = [
        ROOT / "build" / "LidAwake.app" / "Contents" / "MacOS" / "LidAwake",
        ROOT / ".build" / "release" / "LidAwake",
        ROOT / ".build" / "arm64-apple-macosx" / "release" / "LidAwake",
        ROOT / ".build" / "x86_64-apple-macosx" / "release" / "LidAwake",
        ROOT / ".build" / "debug" / "LidAwake",
    ]
    for path in candidates:
        if path.exists():
            return path
    raise SystemExit("LidAwake binary not found; build with `swift build -c release` or set LIDAWAKE_BIN")


def capture_state(
    binary: Path,
    state: str,
    show_options: bool,
    popover_out: Path,
    menubar_out: Path,
    appearance: str = "light",
) -> tuple[Image.Image, Image.Image]:
    env = os.environ.copy()
    env["LIDAWAKE_SCREENSHOT"] = str(popover_out)
    env["LIDAWAKE_SCREENSHOT_MENUBAR_OUT"] = str(menubar_out)
    env["LIDAWAKE_SCREENSHOT_STATE"] = state
    env["LIDAWAKE_SCREENSHOT_OPTIONS"] = "1" if show_options else "0"
    env["LIDAWAKE_SCREENSHOT_APPEARANCE"] = appearance
    env["LIDAWAKE_SCREENSHOT_SCALE"] = str(SCALE)

    subprocess.run([str(binary)], env=env, check=True, timeout=30)

    if not popover_out.exists() or not menubar_out.exists():
        raise SystemExit(f"Expected screenshot outputs were not written for state={state}")

    return Image.open(popover_out).convert("RGBA"), Image.open(menubar_out).convert("RGBA")


def find_menubar_highlight_center_x(menubar: Image.Image) -> int:
    """Locate the horizontal center of the highlighted LidAwake status item pill."""
    px = menubar.load()
    w, h = menubar.size
    y_probe = max(1, int(round(h * 0.20)))
    xs = [x for x in range(w) if px[x, y_probe][3] > 12]
    if xs:
        return (min(xs) + max(xs)) // 2
    return w // 2


def build_floating_menubar(menubar: Image.Image, s: int) -> tuple[Image.Image, Image.Image]:
    """Wrap the captured SwiftUI menu bar strip in a crisp floating macOS menu bar pill."""
    mw, mh = menubar.size
    radius = 7 * s
    bar_bg = (239, 240, 243, 255)
    bar_border = (0, 0, 0, 38)

    mask = Image.new("L", (mw, mh), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, mw - 1, mh - 1], radius=radius, fill=255)

    surface = Image.new("RGBA", (mw, mh), bar_bg)
    surface.alpha_composite(menubar, (0, 0))

    bar = Image.new("RGBA", (mw, mh), (0, 0, 0, 0))
    bar.paste(surface, (0, 0), mask)

    outline = Image.new("RGBA", (mw, mh), (0, 0, 0, 0))
    ImageDraw.Draw(outline).rounded_rectangle(
        [0, 0, mw - 1, mh - 1],
        radius=radius,
        outline=bar_border,
        width=max(1, s // 2),
    )
    return Image.alpha_composite(bar, outline), mask


def build_floating_popover(popover: Image.Image, anchor_x: int, s: int) -> tuple[Image.Image, Image.Image]:
    """Wrap the captured MenuBarView in macOS popover chrome (arrow, rounded corners, border)."""
    pw, ph = popover.size
    pop_radius = 12 * s
    arrow_w = 22 * s
    arrow_h = 11 * s
    pop_bg = (246, 246, 248, 255)
    pop_border = (0, 0, 0, 38)
    pop_inner_hi = (255, 255, 255, 200)

    anchor_x = max(pop_radius + arrow_w // 2 + 4 * s, min(pw - pop_radius - arrow_w // 2 - 4 * s, anchor_x))
    total_h = arrow_h + ph

    pop_mask = Image.new("L", (pw, total_h), 0)
    md = ImageDraw.Draw(pop_mask)
    md.rounded_rectangle([0, arrow_h, pw - 1, total_h - 1], radius=pop_radius, fill=255)
    md.polygon(
        [(anchor_x, 0), (anchor_x + arrow_w // 2, arrow_h + 1), (anchor_x - arrow_w // 2, arrow_h + 1)],
        fill=255,
    )

    surface = Image.new("RGBA", (pw, total_h), pop_bg)
    surface.paste(popover, (0, arrow_h))

    pop = Image.new("RGBA", (pw, total_h), (0, 0, 0, 0))
    pop.paste(surface, (0, 0), pop_mask)

    border = Image.new("RGBA", (pw, total_h), (0, 0, 0, 0))
    bd = ImageDraw.Draw(border)
    bd.rounded_rectangle(
        [1, arrow_h + 1, pw - 2, total_h - 2],
        radius=max(1, pop_radius - 1),
        outline=pop_inner_hi,
        width=max(1, s // 2),
    )
    bd.rounded_rectangle(
        [0, arrow_h, pw - 1, total_h - 1],
        radius=pop_radius,
        outline=pop_border,
        width=max(1, s // 2),
    )
    bd.line(
        [(anchor_x - arrow_w // 2 + 1, arrow_h), (anchor_x + arrow_w // 2 - 1, arrow_h)],
        fill=pop_bg,
        width=max(3, s + 1),
    )
    bd.line([(anchor_x - arrow_w // 2, arrow_h), (anchor_x, 0)], fill=pop_border, width=max(1, s // 2))
    bd.line([(anchor_x, 0), (anchor_x + arrow_w // 2, arrow_h)], fill=pop_border, width=max(1, s // 2))

    return Image.alpha_composite(pop, border), pop_mask


def paste_with_macos_shadow(
    canvas: Image.Image,
    item: Image.Image,
    mask: Image.Image,
    pos: tuple[int, int],
    s: int,
    far_alpha: int = 58,
    far_blur: int = 18,
    far_dy: int = 11,
    near_alpha: int = 30,
    near_blur: int = 4,
    near_dy: int = 2,
) -> Image.Image:
    x, y = pos
    w, h = canvas.size

    sh_far = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    sm_far = Image.new("L", (w, h), 0)
    sm_far.paste(mask, (x, y + far_dy * s))
    sh_far.paste((0, 0, 0, far_alpha), (0, 0), sm_far)
    sh_far = sh_far.filter(ImageFilter.GaussianBlur(radius=far_blur * s))
    canvas = Image.alpha_composite(canvas, sh_far)

    sh_near = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    sm_near = Image.new("L", (w, h), 0)
    sm_near.paste(mask, (x, y + near_dy * s))
    sh_near.paste((0, 0, 0, near_alpha), (0, 0), sm_near)
    sh_near = sh_near.filter(ImageFilter.GaussianBlur(radius=near_blur * s))
    canvas = Image.alpha_composite(canvas, sh_near)

    canvas.alpha_composite(item, (x, y))
    return canvas


def main() -> None:
    binary = find_binary()

    with tempfile.TemporaryDirectory(prefix="lidawake_shot_") as tmpdir:
        tmp = Path(tmpdir)

        active_pop, active_bar = capture_state(
            binary,
            state="active",
            show_options=False,
            popover_out=tmp / "active.png",
            menubar_out=tmp / "active_bar.png",
        )
        idle_pop, idle_bar = capture_state(
            binary,
            state="idle",
            show_options=True,
            popover_out=tmp / "idle.png",
            menubar_out=tmp / "idle_bar.png",
        )

        s = SCALE
        active_anchor = find_menubar_highlight_center_x(active_bar)
        idle_anchor = find_menubar_highlight_center_x(idle_bar)

        bar_l, bar_l_mask = build_floating_menubar(active_bar, s)
        bar_r, bar_r_mask = build_floating_menubar(idle_bar, s)

        pop_l, pop_l_mask = build_floating_popover(active_pop, active_anchor, s)
        pop_r, pop_r_mask = build_floating_popover(idle_pop, idle_anchor, s)

        pad_x = 34 * s
        pad_top = 24 * s
        pad_bot = 42 * s
        col_gap = 46 * s
        bar_to_pop = 4 * s

        col_w = max(bar_l.width, pop_l.width, bar_r.width, pop_r.width)
        bar_h = max(bar_l.height, bar_r.height)
        max_pop_h = max(pop_l.height, pop_r.height)

        total_w = 2 * pad_x + 2 * col_w + col_gap
        total_h = pad_top + bar_h + bar_to_pop + max_pop_h + pad_bot

        # 100% transparent canvas — floating windows + soft drop shadows stand out cleanly on GitHub README
        canvas = Image.new("RGBA", (total_w, total_h), (0, 0, 0, 0))

        left_x = pad_x
        right_x = pad_x + col_w + col_gap
        pop_y = pad_top + bar_h + bar_to_pop

        # Floating menu bars
        canvas = paste_with_macos_shadow(
            canvas, bar_l, bar_l_mask, (left_x, pad_top), s,
            far_alpha=36, far_blur=10, far_dy=5, near_alpha=22, near_blur=3, near_dy=1,
        )
        canvas = paste_with_macos_shadow(
            canvas, bar_r, bar_r_mask, (right_x, pad_top), s,
            far_alpha=36, far_blur=10, far_dy=5, near_alpha=22, near_blur=3, near_dy=1,
        )

        # Floating popovers
        canvas = paste_with_macos_shadow(canvas, pop_l, pop_l_mask, (left_x, pop_y), s)
        canvas = paste_with_macos_shadow(canvas, pop_r, pop_r_mask, (right_x, pop_y), s)

        # Downsample cleanly from 3x supersampled render to crisp 2x Retina
        target_w = round(total_w * 2 / SCALE)
        target_h = round(total_h * 2 / SCALE)
        final = canvas.resize((target_w, target_h), Image.Resampling.LANCZOS)

        OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
        # Save lossless 32-bit RGBA PNG (no pngquant palette loss so text & shadows stay razor-sharp)
        final.save(OUT_PATH, format="PNG", optimize=True)
        print(f"Saved {OUT_PATH} ({final.width}x{final.height}, {OUT_PATH.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
