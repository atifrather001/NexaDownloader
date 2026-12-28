#!/usr/bin/env python3
"""Generate NexaDownloader icon assets from the master 3D app icon.

Usage (from the repo root):
    python3 scripts/generate_icons.py path/to/NexaDownloader-icon.png

Requires Pillow (`pip install pillow`). Produces:
    Resources/AppIcon.png                         master logo (kept for README)
    Resources/AppIcon.icns                        macOS app icon
    Sources/NexaDownloaderApp/Resources/AboutLogo.png   About-screen logo
    extension/icons/icon16.png                    browser extension icons
    extension/icons/icon48.png
    extension/icons/icon128.png
"""
import struct
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent

# ICNS chunk type -> pixel size. These are the 10 standard iconset entries.
ICNS_ENTRIES = [
    (b"icp4", 16),
    (b"ic11", 32),
    (b"icp5", 32),
    (b"ic12", 64),
    (b"ic07", 128),
    (b"ic13", 256),
    (b"ic08", 256),
    (b"ic14", 512),
    (b"ic09", 512),
    (b"ic10", 1024),
]


def png_bytes(image: Image.Image) -> bytes:
    from io import BytesIO

    buf = BytesIO()
    image.save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def build_icns(source: Image.Image) -> bytes:
    chunks = []
    for chunk_type, size in ICNS_ENTRIES:
        resized = source.resize((size, size), Image.LANCZOS)
        data = png_bytes(resized)
        chunks.append(chunk_type + struct.pack(">I", len(data) + 8) + data)
    body = b"".join(chunks)
    return b"icns" + struct.pack(">I", len(body) + 8) + body


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: generate_icons.py <master-icon.png>", file=sys.stderr)
        return 2

    src = Image.open(sys.argv[1]).convert("RGBA")
    if src.width != src.height:
        side = min(src.width, src.height)
        left = (src.width - side) // 2
        top = (src.height - side) // 2
        src = src.crop((left, top, left + side, top + side))

    # Master logo for README / repo docs.
    (ROOT / "Resources").mkdir(parents=True, exist_ok=True)
    src.save(ROOT / "Resources" / "AppIcon.png", format="PNG", optimize=True)

    # macOS .icns
    (ROOT / "Resources" / "AppIcon.icns").write_bytes(build_icns(src))

    # About-screen logo bundled with the app target.
    about_dir = ROOT / "Sources" / "NexaDownloaderApp" / "Resources"
    about_dir.mkdir(parents=True, exist_ok=True)
    src.resize((512, 512), Image.LANCZOS).save(
        about_dir / "AboutLogo.png", format="PNG", optimize=True
    )

    # Browser extension icons.
    ext_dir = ROOT / "extension" / "icons"
    ext_dir.mkdir(parents=True, exist_ok=True)
    for size in (16, 48, 128):
        src.resize((size, size), Image.LANCZOS).save(
            ext_dir / f"icon{size}.png", format="PNG", optimize=True
        )

    print("Generated icon assets:")
    print("  Resources/AppIcon.png")
    print("  Resources/AppIcon.icns")
    print("  Sources/NexaDownloaderApp/Resources/AboutLogo.png")
    print("  extension/icons/icon16.png, icon48.png, icon128.png")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
