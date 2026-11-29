#!/bin/zsh
# Render every fixture with GitHub's Markdown API and save the reference HTML
# under Fixtures/Reference/ (committed, so tests run offline).
#
#   <fixture>.gfm.html       POST /markdown {"mode":"gfm"}       (all GitHub features, comment-style breaks)
#   <fixture>.markdown.html  POST /markdown {"mode":"markdown"}  (file-view headings/anchors, soft breaks)
#
# Token: $GITHUB_TOKEN, else `gh auth token`. Existing references are kept unless --force.
set -euo pipefail
cd "${0:A:h}/.."
export GITHUB_TOKEN=${GITHUB_TOKEN:-$(gh auth token 2>/dev/null || true)}
[[ -n "$GITHUB_TOKEN" ]] || { echo "Set GITHUB_TOKEN or log in with gh" >&2; exit 1; }
exec python3 - "$@" <<'PY'
import concurrent.futures, json, os, pathlib, sys, time, urllib.request, urllib.error

force = "--force" in sys.argv
root = pathlib.Path("Fixtures")
ref = root / "Reference"
token = os.environ["GITHUB_TOKEN"]

def decode(data: bytes) -> str:
    for bom, enc in ((b"\xef\xbb\xbf", "utf-8"), (b"\xff\xfe", "utf-16-le"), (b"\xfe\xff", "utf-16-be")):
        if data.startswith(bom):
            return data[len(bom):].decode(enc)
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return data.decode("cp1252")

def fetch(text: str, mode: str) -> str:
    body = json.dumps({"text": text, "mode": mode}).encode()
    for attempt in range(6):
        req = urllib.request.Request("https://api.github.com/markdown", data=body, method="POST", headers={
            "Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "markdown-parity-harness"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return r.read().decode("utf-8")
        except urllib.error.HTTPError as e:
            if e.code in (403, 429, 502, 503):
                time.sleep(2 ** attempt * 5)
                continue
            raise
    raise RuntimeError("rate limited")

jobs = []
for md in sorted(root.rglob("*.md")):
    if ref in md.parents:
        continue
    rel = md.relative_to(root)
    for mode in ("gfm", "markdown"):
        out = ref / rel.parent / f"{rel.name}.{mode}.html"
        if force or not out.exists():
            jobs.append((md, out, mode))

def run(job):
    md, out, mode = job
    html = fetch(decode(md.read_bytes()).replace("\r\n", "\n"), mode)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(html, encoding="utf-8")
    return out

print(f"{len(jobs)} references to fetch")
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    for i, out in enumerate(pool.map(run, jobs), 1):
        if i % 100 == 0:
            print(f"  {i}/{len(jobs)}")
print("done")
PY
