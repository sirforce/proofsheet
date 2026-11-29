#!/usr/bin/env python3
"""Generate original icon art for Proofsheet.

Concept: a sheet of paper whose top half is Markdown (a heading mark and text
lines) and whose bottom half has become a small flow diagram, with one node in
International Orange as the single accent (a nod to the Golden Gate release).

Outputs (under ./Icons):
  IconComposer/<variant>/{background,page,content}.svg  layers for Icon Composer
  Masters/AppIcon-<variant>-1024.{svg,png}              squircle-masked masters
  AppIcon.appiconset/                                   legacy asset catalog set
  AppIcon.icns, DocumentIcon.icns                       ready-made icns files
  Masters/DocumentIcon-1024.{svg,png}, DocumentIcon.iconset/
  preview-sheet.png                                     contact sheet for review
"""
import json, os, shutil
import cairosvg
from PIL import Image

OUT = "Icons"
S = 1024

PALETTES = {
    "light": dict(bg1="#2F6CA6", bg2="#103659", page1="#FFFFFF", page2="#EEF2F7",
                  fold="#D5DEE9", ink="#1B2B3F", line="#C7D1DD", node="#2F6FB0",
                  wire="#8A9BB0", accent="#E5482D", nodefill="#FFFFFF"),
    "dark": dict(bg1="#1C2534", bg2="#0A1019", page1="#2A3446", page2="#222B3A",
                 fold="#3A465B", ink="#E9EFF6", line="#4B586C", node="#6FA9E8",
                 wire="#6E7D92", accent="#FF6B4E", nodefill="#2A3446"),
    "tinted": dict(bg1="#4A4A4A", bg2="#1F1F1F", page1="#F4F4F4", page2="#E2E2E2",
                   fold="#C8C8C8", ink="#2A2A2A", line="#C2C2C2", node="#6A6A6A",
                   wire="#9A9A9A", accent="#2A2A2A", nodefill="#F4F4F4"),
}

# ---------- geometry helpers ----------

def page_path(x, y, w, h, r, fold):
    x2, y2 = x + w, y + h
    return (f"M{x + r},{y} H{x2 - fold} L{x2},{y + fold} V{y2 - r} "
            f"Q{x2},{y2} {x2 - r},{y2} H{x + r} Q{x},{y2} {x},{y2 - r} "
            f"V{y + r} Q{x},{y} {x + r},{y} Z")

def fold_path(x, y, w, fold, r=22):
    x2 = x + w
    return (f"M{x2 - fold},{y} V{y + fold - r} Q{x2 - fold},{y + fold} "
            f"{x2 - fold + r},{y + fold} H{x2} Z")

def hash_mark(cx, cy, size, stroke, color):
    # original heading glyph built from four rounded strokes, slightly slanted
    h = size / 2
    sl = size * 0.12
    g = size * 0.22
    return f"""
    <g stroke="{color}" stroke-width="{stroke}" stroke-linecap="round" fill="none">
      <line x1="{cx - g + sl}" y1="{cy - h}" x2="{cx - g - sl}" y2="{cy + h}"/>
      <line x1="{cx + g + sl}" y1="{cy - h}" x2="{cx + g - sl}" y2="{cy + h}"/>
      <line x1="{cx - h}" y1="{cy - g}" x2="{cx + h}" y2="{cy - g}"/>
      <line x1="{cx - h}" y1="{cy + g}" x2="{cx + h}" y2="{cy + g}"/>
    </g>"""

def page_content(p, px, py, pw, ph, detail=True):
    """Markdown heading + text lines on top, flow diagram below.
    Coordinates are expressed relative to the page box so the same artwork
    serves both the app icon and the document icon."""
    u = pw / 500.0                      # design unit: page designed at 500 wide
    X = lambda v: px + v * u
    Y = lambda v: py + v * u
    out = []
    # heading
    out.append(hash_mark(X(86), Y(92), 64 * u, 15 * u, p["ink"]))
    out.append(f'<rect x="{X(140)}" y="{Y(76)}" width="{200*u}" height="{32*u}" rx="{16*u}" fill="{p["ink"]}"/>')
    if detail:
        for (yy, ww) in [(150, 404), (192, 330)]:
            out.append(f'<rect x="{X(48)}" y="{Y(yy)}" width="{ww*u}" height="{18*u}" rx="{9*u}" fill="{p["line"]}"/>')
    # diagram
    nw, nh, r = 150 * u, 78 * u, 20 * u
    top = (X(175), Y(258))
    bl = (X(56), Y(450))
    br = (X(294), Y(450))
    sw = 11 * u
    def node(xy, filled=False):
        x, y = xy
        fill = p["accent"] if filled else p["nodefill"]
        stroke = p["accent"] if filled else p["node"]
        bar = p["nodefill"] if filled else p["node"]
        return (f'<rect x="{x}" y="{y}" width="{nw}" height="{nh}" rx="{r}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}"/>'
                f'<rect x="{x + 38*u}" y="{y + nh/2 - 7*u}" width="{nw - 76*u}" height="{14*u}" rx="{7*u}" fill="{bar}" opacity="{1 if filled else 0.55}"/>')
    # connectors: elbow from top node down, then branch
    cx = top[0] + nw / 2
    ty = top[1] + nh
    midy = Y(394)
    lx = bl[0] + nw / 2
    rx_ = br[0] + nw / 2
    by = bl[1] - 18 * u
    ah = 17 * u
    out.append(f'<g fill="none" stroke="{p["wire"]}" stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round">'
               f'<path d="M{cx},{ty + sw} V{midy}"/>'
               f'<path d="M{lx},{by} V{midy} H{rx_} V{by}"/>'
               f'</g>')
    for ax in (lx, rx_):
        out.append(f'<path d="M{ax - ah},{by - ah*0.2} L{ax},{by + ah*0.9} L{ax + ah},{by - ah*0.2} Z" fill="{p["wire"]}" stroke="{p["wire"]}" stroke-width="{4*u}" stroke-linejoin="round"/>')
    out.append(node(top))
    out.append(node(bl))
    out.append(node(br, filled=True))
    return "\n".join(out)

def simple_content(p, px, py, pw, ph):
    """Reduced artwork for 16 and 32 px: heading mark, one bar, one accent node."""
    u = pw / 500.0
    X = lambda v: px + v * u
    Y = lambda v: py + v * u
    return "\n".join([
        hash_mark(X(120), Y(130), 120 * u, 30 * u, p["ink"]),
        f'<rect x="{X(60)}" y="{Y(250)}" width="{300*u}" height="{40*u}" rx="{20*u}" fill="{p["line"]}"/>',
        f'<rect x="{X(240)}" y="{Y(400)}" width="{200*u}" height="{150*u}" rx="{36*u}" fill="{p["accent"]}"/>',
    ])

# ---------- app icon ----------
PX, PY, PW, PH, PR, PF = 262, 190, 500, 644, 40, 112

def defs(p):
    return f"""<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{p['bg1']}"/><stop offset="1" stop-color="{p['bg2']}"/>
  </linearGradient>
  <linearGradient id="pg" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{p['page1']}"/><stop offset="1" stop-color="{p['page2']}"/>
  </linearGradient>
  <filter id="sh" x="-20%" y="-20%" width="140%" height="140%">
    <feDropShadow dx="0" dy="14" stdDeviation="18" flood-color="#000" flood-opacity="0.28"/>
  </filter>
  <filter id="iconsh" x="-10%" y="-10%" width="120%" height="125%">
    <feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity="0.30"/>
  </filter>
  <clipPath id="sq"><rect x="100" y="100" width="824" height="824" rx="185.4"/></clipPath>
</defs>"""

def svg(body, p):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}">{defs(p)}{body}</svg>'

def page_layer(p, simple=False):
    return (f'<g filter="url(#sh)"><path d="{page_path(PX, PY, PW, PH, PR, PF)}" fill="url(#pg)"/></g>'
            f'<path d="{fold_path(PX, PY, PW, PF)}" fill="{p["fold"]}"/>')

def content_layer(p, simple=False):
    return simple_content(p, PX, PY, PW, PH) if simple else page_content(p, PX, PY, PW, PH)

def app_icon(p, simple=False):
    # legacy (pre-Icon Composer) master: squircle on the Apple 1024 grid with shadow
    body = (f'<g filter="url(#iconsh)"><rect x="100" y="100" width="824" height="824" rx="185.4" fill="url(#bg)"/></g>'
            f'<g clip-path="url(#sq)">{page_layer(p)}{content_layer(p, simple)}</g>')
    return svg(body, p)

# ---------- document icon (.md files) ----------
def doc_icon(p):
    x, y, w, h, r, f = 212, 72, 600, 880, 44, 170
    body = (f'<g filter="url(#sh)"><path d="{page_path(x, y, w, h, r, f)}" fill="url(#pg)" stroke="{p["fold"]}" stroke-width="4"/></g>'
            f'<path d="{fold_path(x, y, w, f, 30)}" fill="{p["fold"]}"/>'
            + page_content(p, x + 20, y + 150, w - 40, h - 200))
    return svg(body, p)

def render(svg_text, path, size):
    cairosvg.svg2png(bytestring=svg_text.encode(), write_to=path, output_width=size, output_height=size)

def build_iconset(dirname, master_full, master_small, icns_path):
    os.makedirs(dirname, exist_ok=True)
    specs = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
    files = []
    for pt, sc in specs:
        px = pt * sc
        name = f"icon_{pt}x{pt}{'@2x' if sc == 2 else ''}.png"
        src = master_small if px <= 32 else master_full
        render(src, os.path.join(dirname, name), px)
        files.append((pt, sc, name))
    # icns from the largest renders
    big = Image.open(os.path.join(dirname, "icon_512x512@2x.png"))
    big.save(icns_path, format="ICNS")
    return files

def main():
    if os.path.exists(OUT):
        shutil.rmtree(OUT)
    os.makedirs(f"{OUT}/Masters")
    # Icon Composer layers (full-bleed; Icon Composer applies the mask, glass and shadow)
    for v, p in PALETTES.items():
        d = f"{OUT}/IconComposer/{v}"
        os.makedirs(d)
        open(f"{d}/1-background.svg", "w").write(svg('<rect width="1024" height="1024" fill="url(#bg)"/>', p))
        open(f"{d}/2-page.svg", "w").write(svg(page_layer(p), p))
        open(f"{d}/3-content.svg", "w").write(svg(content_layer(p), p))
        open(f"{d}/3-content-small.svg", "w").write(svg(content_layer(p, simple=True), p))
        m = app_icon(p)
        open(f"{OUT}/Masters/AppIcon-{v}-1024.svg", "w").write(m)
        render(m, f"{OUT}/Masters/AppIcon-{v}-1024.png", 1024)
        ms = app_icon(p, simple=True)
        open(f"{OUT}/Masters/AppIcon-{v}-small.svg", "w").write(ms)

    light = PALETTES["light"]
    # legacy asset catalog for macOS 15 fallback
    ais = f"{OUT}/AppIcon.appiconset"
    files = build_iconset(ais, app_icon(light), app_icon(light, simple=True), f"{OUT}/AppIcon.icns")
    contents = {"images": [{"idiom": "mac", "size": f"{pt}x{pt}", "scale": f"{sc}x", "filename": n} for pt, sc, n in files],
                "info": {"version": 1, "author": "xcode"}}
    json.dump(contents, open(f"{ais}/Contents.json", "w"), indent=2)

    # document icon
    dsvg = doc_icon(light)
    open(f"{OUT}/Masters/DocumentIcon-1024.svg", "w").write(dsvg)
    render(dsvg, f"{OUT}/Masters/DocumentIcon-1024.png", 1024)
    dset = f"{OUT}/DocumentIcon.iconset"
    build_iconset(dset, dsvg, dsvg, f"{OUT}/DocumentIcon.icns")

    # contact sheet for review
    tiles = [Image.open(f"{OUT}/Masters/AppIcon-{v}-1024.png").resize((384, 384), Image.LANCZOS) for v in PALETTES]
    tiles.append(Image.open(f"{OUT}/Masters/DocumentIcon-1024.png").resize((384, 384), Image.LANCZOS))
    sheet = Image.new("RGBA", (384 * 4 + 50 * 5, 384 + 230), (236, 238, 242, 255))
    for i, t in enumerate(tiles):
        sheet.alpha_composite(t, (50 + i * 434, 40))
    # small sizes row
    x = 50
    for pt, name in [(16, "icon_16x16.png"), (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"), (128, "icon_128x128.png")]:
        im = Image.open(f"{ais}/{name}")
        sheet.alpha_composite(im, (x, 470 + (128 - im.height)))
        x += im.width + 40
    sheet.save(f"{OUT}/preview-sheet.png")

if __name__ == "__main__":
    main()
