#!/usr/bin/env python3
"""Capture assets/screenshot.png deterministically using LidAwake's built-in @2x Retina screenshot mode.

Works identically on local macOS and headless/CI macOS runners (no Screen Recording permission,
sudo, or AppleScript required). Renders both the Active timer popover and the Idle + Options
popover side-by-side on a transparent canvas beneath crisp macOS menu bar strips with pointer
arrows, rounded popover chrome, and soft drop shadows.
"""

from __future__ import annotations

import os
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT_PATH = ROOT / "assets" / "screenshot.png"
SCALE = 2  # Native macOS @2x Retina capture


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
    """Locate the horizontal center of the highlighted LidAwake menu bar pill."""
    px = menubar.load()
    w, h = menubar.size
    bg_r, bg_g, bg_b, _ = px[4, h // 2]
    y_probe = max(1, int(round(h * 0.20)))
    xs = []
    for x in range(w):
        r, g, b, _ = px[x, y_probe]
        if abs(r - bg_r) + abs(g - bg_g) + abs(b - bg_b) > 14:
            xs.append(x)
    if xs:
        return (min(xs) + max(xs)) // 2
    return w // 2


def compose_popover_card(
    popover: Image.Image,
    menubar: Image.Image,
    is_dark: bool = False,
) -> Image.Image:
    """Wrap a captured menu bar strip + popover on a transparent canvas with macOS chrome and shadow."""
    pw, ph = popover.size
    mw, mh = menubar.size
    s = SCALE

    radius = 12 * s
    arrow_w = 22 * s
    arrow_h = 11 * s
    bar_radius = 8 * s
    gap_bar_to_arrow = 3 * s

    pad_x = 38 * s
    pad_top = 24 * s
    pad_bot = 50 * s

    popover_bg = (40, 40, 42, 255) if is_dark else (246, 246, 248, 255)
    border_col = (255, 255, 255, 36) if is_dark else (0, 0, 0, 34)
    inner_hi = (255, 255, 255, 20) if is_dark else (255, 255, 255, 180)
    bar_border_col = (255, 255, 255, 30) if is_dark else (0, 0, 0, 28)

    card_w = pw
    pop_y0 = pad_top + mh + gap_bar_to_arrow
    body_y0 = pop_y0 + arrow_h

    total_w = card_w + 2 * pad_x
    total_h = body_y0 + ph + pad_bot
    canvas = Image.new("RGBA", (total_w, total_h), (0, 0, 0, 0))

    # 1. Rounded menu bar strip at top with subtle shadow
    bar_mask = Image.new("L", (mw, mh), 0)
    ImageDraw.Draw(bar_mask).rounded_rectangle([0, 0, mw - 1, mh - 1], radius=bar_radius, fill=255)
    bar_rounded = Image.new("RGBA", (mw, mh), (0, 0, 0, 0))
    bar_rounded.paste(menubar, (0, 0), bar_mask)
    bar_outline = Image.new("RGBA", (mw, mh), (0, 0, 0, 0))
    ImageDraw.Draw(bar_outline).rounded_rectangle(
        [0, 0, mw - 1, mh - 1], radius=bar_radius, outline=bar_border_col, width=1
    )
    bar_rounded = Image.alpha_composite(bar_rounded, bar_outline)

    bar_shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(bar_shadow).rounded_rectangle(
        [pad_x, pad_top + 4 * s, pad_x + mw - 1, pad_top + 4 * s + mh - 1],
        radius=bar_radius,
        fill=(0, 0, 0, 42),
    )
    bar_shadow = bar_shadow.filter(ImageFilter.GaussianBlur(radius=8 * s))
    canvas = Image.alpha_composite(canvas, bar_shadow)
    canvas.alpha_composite(bar_rounded, (pad_x, pad_top))

    # 2. Popover mask (rounded rect + upward pointer arrow aligned to the highlighted status item)
    anchor_x = find_menubar_highlight_center_x(menubar)
    anchor_x = max(radius + arrow_w // 2 + 4 * s, min(card_w - radius - arrow_w // 2 - 4 * s, anchor_x))

    pop_h_with_arrow = arrow_h + ph
    pop_mask = Image.new("L", (card_w, pop_h_with_arrow), 0)
    md = ImageDraw.Draw(pop_mask)
    md.rounded_rectangle([0, arrow_h, card_w - 1, pop_h_with_arrow - 1], radius=radius, fill=255)
    md.polygon(
        [(anchor_x, 0), (anchor_x + arrow_w // 2, arrow_h + 1), (anchor_x - arrow_w // 2, arrow_h + 1)],
        fill=255,
    )

    pop_surface = Image.new("RGBA", (card_w, pop_h_with_arrow), popover_bg)
    pop_surface.paste(popover, (0, arrow_h))

    pop_clipped = Image.new("RGBA", (card_w, pop_h_with_arrow), (0, 0, 0, 0))
    pop_clipped.paste(pop_surface, (0, 0), pop_mask)

    # Crisp 1px inner highlight + outer border across body and pointer arrow
    outline = Image.new("RGBA", (card_w, pop_h_with_arrow), (0, 0, 0, 0))
    od = ImageDraw.Draw(outline)
    od.rounded_rectangle(
        [1, arrow_h + 1, card_w - 2, pop_h_with_arrow - 2],
        radius=max(1, radius - 1),
        outline=inner_hi,
        width=1,
    )
    od.rounded_rectangle(
        [0, arrow_h, card_w - 1, pop_h_with_arrow - 1],
        radius=radius,
        outline=border_col,
        width=1,
    )
    od.line(
        [(anchor_x - arrow_w // 2 + 1, arrow_h), (anchor_x + arrow_w // 2 - 1, arrow_h)],
        fill=popover_bg,
        width=max(3, s + 1),
    )
    od.line([(anchor_x - arrow_w // 2, arrow_h), (anchor_x, 0)], fill=border_col, width=1)
    od.line([(anchor_x, 0), (anchor_x + arrow_w // 2, arrow_h)], fill=border_col, width=1)
    pop_clipped = Image.alpha_composite(pop_clipped, outline)

    # 3. Soft two-layer macOS popover drop shadow on transparent canvas
    shadow_far = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    sm_far = Image.new("L", canvas.size, 0)
    sm_far.paste(pop_mask, (pad_x, pop_y0 + 14 * s))
    shadow_far.paste((0, 0, 0, 68), (0, 0), sm_far)
    shadow_far = shadow_far.filter(ImageFilter.GaussianBlur(radius=20 * s))
    canvas = Image.alpha_composite(canvas, shadow_far)

    shadow_near = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    sm_near = Image.new("L", canvas.size, 0)
    sm_near.paste(pop_mask, (pad_x, pop_y0 + 3 * s))
    shadow_near.paste((0, 0, 0, 32), (0, 0), sm_near)
    shadow_near = shadow_near.filter(ImageFilter.GaussianBlur(radius=5 * s))
    canvas = Image.alpha_composite(canvas, shadow_near)

    canvas.alpha_composite(pop_clipped, (pad_x, pop_y0))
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

        left_card = compose_popover_card(active_pop, active_bar)
        right_card = compose_popover_card(idle_pop, idle_bar)

        overlap = 32 * SCALE
        out_w = left_card.width + right_card.width - overlap
        out_h = max(left_card.height, right_card.height)
        composite = Image.new("RGBA", (out_w, out_h), (0, 0, 0, 0))
        composite.alpha_composite(left_card, (0, 0))
        composite.alpha_composite(right_card, (left_card.width - overlap, 0))

        OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
        composite.save(OUT_PATH, format="PNG", optimize=True)
        print(f"Saved {OUT_PATH} ({composite.width}x{composite.height}, {OUT_PATH.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
