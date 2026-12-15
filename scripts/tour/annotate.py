"""Lay a numbered SVG guide over an unmodified native Daymark preview.

Each of three callouts supplies a heading, two caption lines, an (x, y, w, h)
rectangle in native screenshot pixels and a badge side. Use only screenshots
from disposable preview fixtures. The resulting SVG includes the entire PNG.
"""
import base64
from html import escape
from pathlib import Path
import re
import struct
from textwrap import wrap

COLORS = (("#244cc0", "#ecf1ff"), ("#056968", "#e6f6f3"), ("#743ca3", "#f4edff"))
SIDES = {"left": (0, .5), "right": (1, .5), "top": (.5, 0), "bottom": (.5, 1),
         "tl": (0, 0), "tr": (1, 0), "bl": (0, 1), "br": (1, 1)}


def capture(source):
    """Reuse the original capture when adjusting captions on a different Mac."""
    source = Path(source)
    if source.suffix == ".svg":
        encoded = re.search(r'data:image/png;base64,([^"]+)', source.read_text(encoding="utf-8"))
        if not encoded:
            raise ValueError(f"Missing embedded screenshot in {source}")
        return base64.b64decode("".join(encoded[1].split()), validate=True)
    return source.read_bytes()


def render(source, title, steps):
    data = capture(source)
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Expected a PNG preview in {source}")
    width, height = struct.unpack(">II", data[16:24])
    if len(steps) != len(COLORS) or width < 240 or height < 120:
        raise ValueError("Use exactly three callouts on a full native preview")
    scale = 1220 / width
    bottom = round(height * scale + 40)
    h = bottom + 152
    descriptions = " ".join(f"{n}. {label}. {a} {b}" for n, (label, a, b, _, _) in enumerate(steps, 1))
    text = [
        '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"',
        f'     width="1260" height="{h}" viewBox="0 0 1260 {h}" role="img" aria-labelledby="title desc">',
        f'<title id="title">{escape(title)}</title>',
        f'<desc id="desc">{escape(descriptions)}</desc>',
        f'<rect width="1260" height="{h}" rx="20" fill="#fff"/>',
        f'<rect x="19" y="19" width="1222" height="{bottom - 38}" fill="#cfd6e4"/>',
        f'<image x="20" y="20" width="1220" height="{bottom-40}" xlink:href="data:image/png;base64,',
        *wrap(base64.b64encode(data).decode("ascii"), 108),
        '"/>',
        '<g font-family="Arial,Helvetica,sans-serif">'
    ]

    def badge(x, y):
        return (f'<circle cx="{x}" cy="{y}" r="18" fill="{ink}" stroke="white" stroke-width="3"/>'
                f'<text x="{x}" y="{y+7}" text-anchor="middle" fill="white" font-size="21" font-weight="bold">{n}</text>')

    for n, ((label, line1, line2, region, side), (ink, tint)) in enumerate(zip(steps, COLORS), 1):
        x, y, w, r = region
        if x < 0 or y < 0 or w <= 0 or r <= 0 or x + w > width or y + r > height:
            raise ValueError(f"{title} step {n} outside the preview")
        x, y, w, r = 20+round(x*scale), 20+round(y*scale), round(w*scale), round(r*scale)
        dx, dy = SIDES[side]
        mx = min(1240, max(20, round(x + dx * w + (dx - .5) * 26)))
        my = min(bottom - 20, max(20, round(y + dy * r + (dy - .5) * 26)))
        px = (n - 1) * 412 + 20
        text.extend([
            f'<g id="step{n}">',
            f'<rect x="{x}" y="{y}" width="{w}" height="{r}" rx="9" fill="none" stroke="white" stroke-width="6"/>',
            f'<rect x="{x}" y="{y}" width="{w}" height="{r}" rx="9" fill="none" stroke="{ink}" stroke-width="3.5"/>',
            badge(mx, my),
            f'<rect x="{px}" y="{bottom}" width="396" height="132" rx="15" fill="{tint}"/>',
            badge(px + 34, bottom + 34),
            f'<text x="{px+65}" y="{bottom+42}" font-weight="bold" font-size="24" fill="{ink}">{escape(label)}</text>',
            f'<text x="{px+20}" y="{bottom+82}" font-size="22" fill="#222b42">{escape(line1)}</text>',
            f'<text x="{px+20}" y="{bottom+111}" font-size="22" fill="#222b42">{escape(line2)}</text>',
            '</g>'
        ])
    return "\n".join(text + ["</g>", "</svg>", ""])


def annotate(source_png, output_svg, title, steps):
    target = Path(output_svg)
    if target.suffix != ".svg":
        raise ValueError("Output must use the .svg extension")
    svg = render(source_png, title, steps)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(svg, encoding="utf-8")
