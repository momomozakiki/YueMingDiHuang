#!/usr/bin/env python3
"""Makes the studio's Windows icon from the logo SVGs in docs/brand.

    python3 -m pip install cairosvg pillow
    python3 tool/make_icon.py

Sizes up to 32 px use logo-small.svg, which is drawn bolder so it stays
clear in the taskbar; 40 px and up use logo.svg. The result replaces
apps/dihuang_studio/windows/runner/resources/app_icon.ico, which the app's
window, its .exe and the installer all use.
"""

import io
import pathlib

import cairosvg
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parent.parent
BRAND = ROOT / "docs" / "brand"
OUT = ROOT / "apps/dihuang_studio/windows/runner/resources/app_icon.ico"
SIZES = [16, 20, 24, 32, 40, 48, 64, 128, 256]


def render(svg: pathlib.Path, size: int) -> Image.Image:
    png = cairosvg.svg2png(url=str(svg), output_width=size, output_height=size)
    return Image.open(io.BytesIO(png)).convert("RGBA")


def main() -> None:
    images = [
        render(BRAND / ("logo-small.svg" if s <= 32 else "logo.svg"), s)
        for s in SIZES
    ]
    largest = images[-1]
    largest.save(
        OUT,
        format="ICO",
        sizes=[(s, s) for s in SIZES],
        append_images=images[:-1],
    )
    largest.save(BRAND / "logo-256.png")
    print(f"Wrote {OUT.relative_to(ROOT)} with sizes {SIZES}")


if __name__ == "__main__":
    main()
