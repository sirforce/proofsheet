#!/usr/bin/env python3
"""Extract every example from the GFM spec (cmark-gfm test/spec.txt at the pinned
revision) into Fixtures/spec/NNNN-section.md, one Markdown fixture per example."""
import os, re, sys, urllib.request

REV = "437611671145d47e6d9679761b8a5987766f4ae5"  # keep in sync with project.yml
URL = f"https://raw.githubusercontent.com/swiftlang/swift-cmark/{REV}/test/spec.txt"
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
out_dir = os.path.join(root, "Fixtures", "spec")

text = urllib.request.urlopen(URL).read().decode("utf-8")
os.makedirs(out_dir, exist_ok=True)
for name in os.listdir(out_dir):
    if name.endswith(".md"):
        os.remove(os.path.join(out_dir, name))

fence = "`" * 32
section = "intro"
count = 0
lines = text.split("\n")
i = 0
while i < len(lines):
    line = lines[i]
    m = re.match(r"^#{1,6} (.+)$", line)
    if m and not line.startswith(fence):
        section = m.group(1)
    if line.startswith(fence + " example"):
        disabled = "disabled" in line
        i += 1
        md = []
        while lines[i] != ".":
            md.append(lines[i]); i += 1
        while lines[i] != fence:
            i += 1
        count += 1
        if not disabled:
            slug = re.sub(r"[^a-z0-9]+", "-", section.lower()).strip("-")
            body = "\n".join(md).replace("→", "\t")
            body = body + "\n" if md else ""
            with open(os.path.join(out_dir, f"{count:04d}-{slug}.md"), "w", encoding="utf-8", newline="") as f:
                f.write(body)
    i += 1
print(f"wrote {len(os.listdir(out_dir))} spec fixtures to {out_dir}")
