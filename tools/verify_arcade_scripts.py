"""Compile the inline browser JavaScript without requiring a DOM/browser."""
from pathlib import Path
import re
import subprocess

browser_dir = Path("lib/games")
scripts = sorted(p for p in browser_dir.rglob("*_browser.dart"))
scripts.append(Path("lib/core/network/arcade_browser_page.dart"))
scripts.append(Path("lib/core/network/browser_guest_audio.dart"))
assert len(scripts) == 10, f"Expected eight guest views, the shell, and guest audio, found {len(scripts)}"
for path in scripts:
    snippets = re.findall(r"r'''(.*?)''';", path.read_text(encoding="utf-8"), re.S)
    assert len(snippets) == 1, f"Expected one script in {path}"
    subprocess.run(["node", "--check"], input=snippets[0], text=True, check=True)
    print(f"JS parse passed: {path}")
