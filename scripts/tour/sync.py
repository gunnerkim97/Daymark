"""Illustrate one Mac task rename on two foreground simulator windows.

After scripts/mobile/check-peers.sh --screen passes its Vision checks, inspect
the four PNGs. Run this script with --captures DIR using the printed folder.
--check verifies the SVG from its embedded rows using Python alone. Adding
--captures DIR checks the original file hashes and every pixel in each crop.
Reading fresh captures requires ImageMagick 7 Q16 or higher on PATH.
"""
import argparse
import base64
from hashlib import sha256
from pathlib import Path
import re
import shutil
import struct
import subprocess
import xml.etree.ElementTree as ET

OUT = Path(__file__).resolve().parents[2] / "docs/images/sync-visible.svg"
SVG = "http://www.w3.org/2000/svg"
XLINK = "http://www.w3.org/1999/xlink"

# Native window pixels, display scale, and top left of each crop in points.
# Review the crops together whenever a simulator or Tasks layout changes.
DEVICES = {
    "phone": ("iPhone", 1206, 2622, 3, 10, 253),
    "pad": ("iPad", 1668, 2420, 2, 334, 223),
}
STEPS = {
    "before": ("Before the edit", "#244cc0", "#ecf1ff"),
    "after": ("After the edit", "#056968", "#e6f6f3"),
}
NAMES = [f"{device}-{step}" for device in DEVICES for step in STEPS]


def verify_png(data, width, height):
    if (not data.startswith(b"\x89PNG\r\n\x1a\n") or len(data) < 26 or
            struct.unpack(">IIBB", data[16:26]) != (width, height, 16, 6)):
        raise ValueError(f"Expected a {width} × {height} 16-bit RGBA preview")


def embedded():
    rows = {}
    for image in ET.parse(OUT).iter(f"{{{SVG}}}image"):
        name = image.attrib["id"]
        url = image.attrib[f"{{{XLINK}}}href"]
        prefix = "data:image/png;base64,"
        digest = image.attrib["data-source-sha256"]
        if (name not in NAMES or name in rows or not url.startswith(prefix)
                or not re.fullmatch("[0-9a-f]{64}", digest)):
            raise ValueError("Unexpected image in the sync illustration")
        rows[name] = digest, base64.b64decode("".join(url[len(prefix):].split()), validate=True)
    return rows


def captures(directory, check):
    rows = embedded() if check or not directory else {}
    if directory:
        if not shutil.which("magick"):
            raise SystemExit("Install ImageMagick 7 Q16 to read the original simulator captures.")
        for name in NAMES:
            path = directory / (name + ".png")
            if path.is_symlink() or not path.is_file():
                raise ValueError(f"Expected a regular trial capture for {name}")
            _, width, height, scale, left, top = DEVICES[name.split("-")[0]]
            source = path.read_bytes()
            verify_png(source, width, height)
            digest = sha256(source).hexdigest()
            area = f"{250 * scale}x{100 * scale}+{left * scale}+{top * scale}"
            if check:
                if rows[name][0] != digest:
                    raise ValueError(f"The original capture changed for {name}")
            else:
                # Retain the original bit depth and color profile. The SVG
                # controls display size, so PNG pixels never need resampling.
                crop = subprocess.run(["magick", "png:-", "-crop", area, "+repage",
                                       "-define", "png:exclude-chunk=date,time", "png:-"],
                                      input=source, capture_output=True, check=True)
                rows[name] = digest, crop.stdout
            # Compare the decoded pixels directly. PNG compression can vary
            # by ImageMagick version without changing the underlying image.
            test = subprocess.run(["magick", "compare", "-metric", "AE", "(", str(path.resolve()),
                                   "-crop", area, "+repage", ")", "png:-", "null:"],
                                  input=rows[name][1], capture_output=True)
            if test.returncode != 0:
                raise ValueError(f"The visible pixels differ from the trial capture for {name}")
    if set(rows) != set(NAMES) or len({data for _, data in rows.values()}) != 4:
        raise ValueError("Expected four distinct Tasks window captures")
    return rows


def window(name, row):
    digest, data = row
    scale = DEVICES[name.split("-")[0]][3]
    verify_png(data, 250 * scale, 100 * scale)
    encoded = base64.b64encode(data).decode("ascii")
    return [
        '<g clip-path="url(#row)">',
        f'<image id="{name}" data-source-sha256="{digest}" data-sha256="{sha256(data).hexdigest()}"',
        ' width="250" height="100"',
        ' xlink:href="data:image/png;base64,',
        *(encoded[i:i+108] for i in range(0, len(encoded), 108)),
        '"/></g>',
        '<rect width="250" height="100" rx="10" fill="none" stroke="#d3daea"/>',
    ]


def render(images):
    lines = [
        f'<svg xmlns="{SVG}" xmlns:xlink="{XLINK}" width="900" height="502" viewBox="0 0 900 502"',
        ' role="img" aria-labelledby="title description">',
        '<title id="title">One task renamed on Mac</title>',
        '<desc id="description">The iPhone and iPad simulator windows both show Order paper samples at 14:00. '
        'After the Mac peer renames that task, both lists show Book studio visit at the same time.</desc>',
        '<defs><clipPath id="row"><rect width="250" height="100" rx="10"/></clipPath></defs>',
        '<rect width="900" height="502" rx="22" fill="#fff"/>',
        '<g font-family="Arial,Helvetica,sans-serif" fill="#192342">',
        '<text x="24" y="46" font-weight="bold" font-size="30">One task renamed on Mac</text>',
        '<rect x="700" y="16" width="176" height="38" rx="12" fill="#f4edff"/>',
        '<text x="788" y="42" text-anchor="middle" font-size="20" font-weight="bold" fill="#743ca3">Simulator trial</text>',
    ]
    for i, (title, ink, tint) in enumerate(STEPS.values()):
        lines.extend([
            f'<g transform="translate({116 + i * 410} 73)">',
            f'<rect width="350" height="50" rx="14" fill="{tint}"/>',
            f'<circle cx="28" cy="25" r="17" fill="{ink}"/>',
            f'<text x="28" y="32" text-anchor="middle" fill="white" font-size="20" font-weight="bold">{i + 1}</text>',
            f'<text x="58" y="33" font-size="23" font-weight="bold" fill="{ink}">{title}</text></g>',
        ])
    for i, (device, (label, *_)) in enumerate(DEVICES.items()):
        w = 28 if device == "phone" else 40
        lines.extend([
            f'<g transform="translate(0 {135 + i * 156})">',
            f'<rect x="{58 - w//2}" y="33" width="{w}" height="51" rx="6" fill="none" stroke="#3c4c6c" stroke-width="3"/>',
            '<path d="M52 78h12" stroke="#3c4c6c" stroke-width="2.4" stroke-linecap="round"/>',
            f'<text x="58" y="113" text-anchor="middle" font-size="22" font-weight="bold">{label}</text>',
            '<path d="M480 84h32m-12-12 12 12-12 12" stroke="#056968" stroke-width="4" '
            'stroke-linecap="round" stroke-linejoin="round" fill="none"/>',
        ])
        for j, step in enumerate(STEPS):
            name = f"{device}-{step}"
            lines.append(f'<g transform="translate({116 + j * 410} 0) scale(1.4)">')
            lines.extend(window(name, images[name]))
            lines.append("</g>")
        lines.append("</g>")
    lines.extend([
        '<text x="450" y="476" text-anchor="middle" font-size="21" fill="#354564">'
        'Both lists updated without reopening Tasks. The scheduled time stayed at 14:00.</text>',
        '</g></svg>',
    ])
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--captures", type=Path, metavar="DIR", help="Reviewed output of the --screen trial")
    parser.add_argument("--check", action="store_true", help="Verify the committed illustration without writing it")
    args = parser.parse_args()
    if not args.captures and not OUT.exists():
        parser.error("Supply --captures DIR for the first capture")
    result = render(captures(args.captures, args.check))
    if args.check:
        if result != OUT.read_text(encoding="utf-8"):
            raise SystemExit("The sync illustration differs from the expected captures or annotations.")
    else:
        OUT.parent.mkdir(parents=True, exist_ok=True)
        OUT.write_text(result, encoding="utf-8")
    print("Checked four Tasks windows in sync-visible.svg.")


if __name__ == "__main__":
    main()
