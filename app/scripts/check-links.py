#!/usr/bin/env python3
"""Fails if a relative link or image in the docs or the website points at nothing."""
import pathlib, re, sys

root = pathlib.Path(__file__).resolve().parents[2]
skip = {".git", ".build", "dist", "notes", ".vercel"}
bad, count = [], 0


def slug(heading):
    return re.sub(r"[^\w\- ]", "", heading.strip().lower()).replace(" ", "-")


for page in sorted([*root.rglob("*.md"), *root.rglob("*.html")]):
    if skip & set(page.relative_to(root).parts) or page.name.startswith("._"):
        continue
    text = page.read_text(encoding="utf-8")
    if page.suffix == ".md":
        text = re.sub(r"```.*?```", "", text, flags=re.S)
    links = re.findall(r"\]\(([^)\s]+)\)", text) if page.suffix == ".md" else []
    links += re.findall(r'(?:href|src|poster)="([^"]*)"', text)
    for link in links:
        if re.match(r"[a-z]+:", link) or link in ("", "#", "/") or link.startswith(("../../", "$")):
            continue
        count += 1
        path, _, anchor = link.partition("#")
        base = root / "site" if path.startswith("/") else page.parent
        target = base / path.lstrip("/") if path else page
        if not target.exists():
            bad.append(f"{page.relative_to(root)}: {link}")
        elif anchor and target.suffix in (".md", ".html"):
            body = target.read_text(encoding="utf-8")
            ids = set(re.findall(r'id="([^"]+)"', body)) | {slug(h) for h in re.findall(r"(?m)^#+ (.+)$", body)}
            if anchor not in ids:
                bad.append(f"{page.relative_to(root)}: {link} (no such heading)")

print("\n".join(bad) or f"{count} relative links and images, all found")
sys.exit(bool(bad))
