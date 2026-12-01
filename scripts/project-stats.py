#!/usr/bin/env python3
"""Project statistics for docs/STATS.md and build/marketing/stats.json.

Counts first-party code only (vendored third-party assets are reported separately).
Test counts come from a captured `xcodebuild test` log (build/test-run.log) when present.
"""
import json, os, re, subprocess, sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
os.chdir(ROOT)

def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True).stdout.strip()

tracked = git("ls-files").splitlines()

AREAS = [
    ("Viewer app (Swift)", lambda p: p.startswith("App/") and p.endswith(".swift")),
    ("Quick Look extensions (Swift)", lambda p: p.startswith(("PreviewExtension/", "ThumbnailExtension/")) and p.endswith(".swift")),
    ("RenderKit framework (Swift)", lambda p: p.startswith("RenderKit/Sources/") and p.endswith(".swift")),
    ("Page runtime (JavaScript)", lambda p: p == "RenderKit/Resources/web/runtime.js"),
    ("Page styles (CSS)", lambda p: p == "RenderKit/Resources/web/proofsheet.css"),
    ("Unit & integration tests (Swift)", lambda p: p.startswith("Tests/") and p.endswith(".swift")),
    ("UI tests (Swift)", lambda p: p.startswith("UITests/") and p.endswith(".swift")),
    ("Build & tooling scripts", lambda p: p.startswith("scripts/") and re.search(r"\.(sh|py|mjs|js)$", p) and "node_modules" not in p),
    ("Project & config (yml, xcconfig, plist, entitlements)", lambda p: re.search(r"(project\.yml|\.xcconfig|Info\.plist|\.entitlements)$", p)),
    ("Documentation (Markdown)", lambda p: p.endswith(".md") and not p.startswith(("Fixtures/", "RenderKit/Resources/vendor/")) and p != "THIRD_PARTY_NOTICES.md"),
]

def count(path):
    try:
        text = Path(path).read_text(encoding="utf-8", errors="replace")
    except (IsADirectoryError, FileNotFoundError):
        return 0, 0
    lines = text.splitlines()
    return len(lines), sum(1 for l in lines if l.strip())

loc = {}
for name, match in AREAS:
    files = [p for p in tracked if match(p)]
    total = code = 0
    for f in files:
        t, c = count(f)
        total += t; code += c
    loc[name] = {"files": len(files), "lines": total, "nonblank": code}

first_party_code = sum(v["nonblank"] for k, v in loc.items() if "Documentation" not in k and "config" not in k)
swift_files = [p for p in tracked if p.endswith(".swift")]
swift_lines = sum(count(p)[1] for p in swift_files)

# Tests
test_funcs = sum(len(re.findall(r"@Test\b", Path(p).read_text())) for p in tracked if p.startswith("Tests/") and p.endswith(".swift"))
ui_funcs = sum(len(re.findall(r"func test\w+\(", Path(p).read_text())) for p in tracked if p.startswith("UITests/") and p.endswith(".swift"))
# On demand only (screenshots, the overnight soak, the external-volume test).
ui_on_demand = sum(len(re.findall(r"func test\w+\(", Path(p).read_text())) for p in tracked if p in ("UITests/MarketingScreenshots.swift", "UITests/SoakUITests.swift")) + 1
param_cases = 0; param_funcs = 0
log = ROOT / "build/test-run.log"
if log.exists():
    for m in re.finditer(r"with (\d+) test cases", log.read_text()):
        param_cases += int(m.group(1)); param_funcs += 1
on_demand_unit = 3  # MarketingArtifactsTests (2) and SoakTests (1), enabled only on request
executed_unit_cases = (test_funcs - param_funcs - on_demand_unit) + param_cases

fixtures = [p for p in tracked if p.startswith("Fixtures/") and p.endswith(".md") and "/Reference/" not in p and "/markdownlint/" not in p]
markdownlint_fixtures = [p for p in tracked if p.startswith("Fixtures/markdownlint/") and p.endswith(".md")]
fixture_groups = defaultdict(int)
for p in fixtures:
    fixture_groups[p.split("/")[1] if p.count("/") > 1 else "."] += 1
references = [p for p in tracked if p.startswith("Fixtures/Reference/")]
snapshots = [p for p in tracked if p.startswith("Tests/Snapshots/")]

def parity(report):
    path = ROOT / "build" / report
    if not path.exists(): return None
    m = re.search(r"\*\*(\d+)/(\d+) \(([\d.]+)%\)\*\*", path.read_text())
    return {"passed": int(m.group(1)), "total": int(m.group(2)), "percent": float(m.group(3))} if m else None

vendor_dir = ROOT / "RenderKit/Resources/vendor"
vendor = {}
for d in sorted(p for p in vendor_dir.iterdir() if p.is_dir()):
    files = [f for f in d.rglob("*") if f.is_file()]
    vendor[d.name] = {"files": len(files), "bytes": sum(f.stat().st_size for f in files)}
notices = (ROOT / "THIRD_PARTY_NOTICES.md").read_text()
npm_packages = len(re.findall(r"^## (@?[\w./-]+) \d", notices, re.M))
grammar_notices = notices.count("Files:")

linguist = json.loads((vendor_dir / "linguist/languages.json").read_text())
emoji = json.loads((vendor_dir / "gemoji/emoji.json").read_text())
custom_emoji = json.loads((vendor_dir / "gemoji/custom.json").read_text())
shiki_chunks = len(list((vendor_dir / "shiki/chunks").glob("*.js")))

# After the history is squashed for publishing, keep the development count via PROOFSHEET_DEV_COMMITS.
commits = os.environ.get("PROOFSHEET_DEV_COMMITS") or git("rev-list", "--count", "HEAD")
first = git("log", "--reverse", "--format=%aI").splitlines()[0]
last = git("log", "-1", "--format=%aI")
# Each "###" finding counts once; a dated "##" section without "###" findings is one finding itself.
_sections = re.split(r"^## ", (ROOT / "docs/DECISIONS.md").read_text(), flags=re.M)[1:]
decisions = sum(max(1, len(re.findall(r"^### ", section, re.M))) for section in _sections)

def size(path):
    p = ROOT / path
    if not p.exists(): return None
    if p.is_file(): return p.stat().st_size
    return sum(f.stat().st_size for f in p.rglob("*") if f.is_file())

app_bytes = size("build/release/Proofsheet.app")
_version = re.search(r"^MARKETING_VERSION = (\S+)", (ROOT / "Config/Base.xcconfig").read_text(), re.M).group(1)
dmg_bytes = size(f"build/release/Proofsheet-{_version}.dmg")

stats = {
    "generated": git("log", "-1", "--format=%cs"),
    "lines_of_code": loc,
    "first_party_code_nonblank": first_party_code,
    "swift_files": len(swift_files),
    "swift_nonblank_lines": swift_lines,
    "tests": {
        "unit_integration_test_functions": test_funcs,
        "parameterized_functions": param_funcs,
        "parameterized_cases": param_cases,
        "executed_unit_integration_cases": executed_unit_cases,
        "ui_test_functions": ui_funcs - ui_on_demand,
        "on_demand_screenshot_tests": ui_on_demand + on_demand_unit,
        "github_parity_documents": (parity("parity-report.md") or {}).get("total"),
        "snapshot_baselines": len(snapshots),
        "xss_payloads": 32,
    },
    "parity": {"documents": parity("parity-report.md"), "headings": parity("heading-parity-report.md")},
    "fixtures": {"markdown_fixtures": len(fixtures), "by_group": dict(sorted(fixture_groups.items())),
                 "github_reference_files": len(references)},
    "vendored": {"components": vendor, "npm_packages_in_bundles": npm_packages, "grammar_license_notices": grammar_notices,
                 "linguist_language_names": len(linguist["lookup"]), "shiki_grammars": len(linguist["shiki"]),
                 "shiki_chunks": shiki_chunks, "emoji_shortcodes": len(emoji), "github_custom_emoji": len(custom_emoji)},
    "history": {"commits": int(commits), "first_commit": first, "last_commit": last, "phases": 13,
                "documented_decisions": decisions},
    "release": {"app_bundle_bytes": app_bytes, "dmg_bytes": dmg_bytes, "architecture": "arm64",
                "deployment_target": "macOS 26", "primary_os": "macOS 27"},
    "performance_m2_max": {
        "quick_look_50kb_content_ms": "164-183 warm (budget 250)",
        "quick_look_5_diagrams_full_ms": "435-544 (budget 800)",
        "thumbnail_ms": "28-350 warm (budget 500)",
        "render_1mb_release_ms": 210,
        "pdf_export_ms": 340,
    },
}

out = ROOT / "build/marketing"
out.mkdir(parents=True, exist_ok=True)
(out / "stats.json").write_text(json.dumps(stats, indent=2) + "\n")

mb = lambda b: f"{b / 1_000_000:.1f} MB" if b else "—"
rows = "\n".join(f"| {k} | {v['files']} | {v['nonblank']:,} | {v['lines']:,} |" for k, v in loc.items())
md = f"""# Project stats

Generated {stats['generated']} by `scripts/project-stats.py` (first-party code only; vendored assets listed separately).

## At a glance

| | |
| --- | --- |
| First-party code (non-blank lines, excl. docs/config) | **{first_party_code:,}** |
| Swift | {swift_lines:,} lines in {len(swift_files)} files |
| Automated test cases (unit + integration, executed) | **{executed_unit_cases}** ({test_funcs - on_demand_unit} test functions, {param_funcs} parameterized → {param_cases} cases) |
| UI tests (XCUITest, real app) | **{ui_funcs - ui_on_demand}** |
| GitHub parity | **{stats['parity']['documents']['percent'] if stats['parity']['documents'] else '—'}%** of {stats['parity']['documents']['total'] if stats['parity']['documents'] else '—'} documents · headings {stats['parity']['headings']['percent'] if stats['parity']['headings'] else '—'}% |
| Markdown fixtures | {len(fixtures)} (+ {len(references)} GitHub reference files, {len(markdownlint_fixtures)} markdownlint test documents) |
| Visual snapshot baselines | {len(snapshots)} (light + dark) |
| XSS payloads neutralized | 32 + 4 security fixtures + whole-corpus check |
| Mermaid diagram types verified | 22 |
| Save crash test (process killed mid-save) | 150 kills per run, 0 partial files |
| Library soak (10 min) | ~111,000 verified saves, ~886,000 edits, 0 corrupted |
| Overnight UI soak (8 h, real app) | 101,518 actions, 4,054 saves verified byte for byte, 0 failures; 480 bytes leaked (TextKit) |
| Folders (2,000 files): scan · Find in Folder · link check | 63 ms · 15–21 ms · 1.4 s (budgets 500 ms · 200 ms · 2 s) |
| Keystroke to screen, 1 MB file with coloring | p95 14.3 ms (budget 16 ms, Debug build) |
| Open Quickly (2,000 files): worst keystroke | ~3 ms optimized (budget 50 ms) |
| Languages recognized for highlighting | {len(linguist['lookup']):,} names/aliases → {len(linguist['shiki'])} grammars |
| Emoji shortcodes | {len(emoji):,} Unicode + {len(custom_emoji)} GitHub-only |
| Third-party npm packages bundled (all license-tracked) | {npm_packages} |
| Commits · phases · documented decisions | {commits} · 13 (1–12, 9b) · {decisions} |
| App bundle · DMG | {mb(app_bytes)} · {mb(dmg_bytes)} |

## Lines of code

| Area | Files | Non-blank lines | Total lines |
| --- | ---: | ---: | ---: |
{rows}

## Fixtures

| Group | Files |
| --- | ---: |
""" + "\n".join(f"| {k} | {v} |" for k, v in sorted(fixture_groups.items())) + f"""

## Vendored components (third party, pinned)

| Component | Files | Size |
| --- | ---: | ---: |
""" + "\n".join(f"| {k} | {v['files']} | {mb(v['bytes'])} |" for k, v in vendor.items()) + """

## Performance (Apple M2 Max, macOS 27.2, Release)

| Metric | Result | Budget |
| --- | --- | --- |
| Quick Look, 50 KB README, content visible | 164–183 ms warm | 250 ms |
| Quick Look, 5 Mermaid diagrams, fully rendered | 435–544 ms | 800 ms |
| Thumbnail | 28–350 ms warm | 500 ms |
| Render 1 MB of Markdown | ~210 ms | 1.5 s |
| Export a document as PDF (with bookmarks) | ~340 ms | — |
| Edit mode: keystroke to screen, 1 MB file, syntax coloring (Debug) | p95 14.3 ms, max 33 ms | 16 ms |
| Edit mode: preview refresh, typical README (Debug) | 41 ms | 300 ms |
"""
(ROOT / "docs/STATS.md").write_text(md)
print(json.dumps({k: stats[k] for k in ("first_party_code_nonblank", "swift_nonblank_lines", "tests")}, indent=1))
