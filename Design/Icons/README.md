# Proofsheet icon art

Original artwork for Proofsheet (com.ferree.proofsheet) (see spec section 9 and 15, "Icon assets").

Concept: a sheet of paper whose Markdown heading and text lines flow into a small
diagram, with one node in International Orange as the single accent.

- IconComposer/{light,dark,tinted}/ - layer SVGs for building the .icon file in Icon Composer
  (1-background, 2-page, 3-content; use 3-content-small for the 16/32 pt appearance if desired)
- AppIcon.appiconset/ - legacy asset catalog set (macOS 15 fallback)
- AppIcon.icns - ready-made icns
- DocumentIcon.icns, DocumentIcon.iconset/ - icon for .md documents when this app is the default handler
- Masters/ - 1024 px SVG and PNG masters (light, dark, tinted; document icon)
- preview-sheet.png - contact sheet of all variants and small sizes
- make_icons.py - generator; requires `pip install cairosvg pillow`, run `python3 make_icons.py`

Do not add Apple logos or glyphs. SF Symbols are for in-app UI only, not the app icon.
