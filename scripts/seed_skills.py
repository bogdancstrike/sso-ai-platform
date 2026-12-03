#!/usr/bin/env python3
"""Seed LiteLLM's skills store with every skill under a directory (stdlib only, idempotent).

Each sub-directory containing a SKILL.md is zipped (<name>/SKILL.md + its files) and uploaded
to LiteLLM's DB-backed skills store (POST /v1/skills, custom_llm_provider=litellm_proxy).
Unchanged skills are skipped and changed ones (SKILL.md differs from LiteLLM's copy) are replaced,
so re-running is safe.

It also registers every skill in LiteLLM's Claude Code plugin marketplace (/claude-code/plugins),
which is what the LiteLLM admin UI "Skills" page lists. Those entries point at the skill folder in a
git repository (ECC_GIT_URL, default the upstream ECC repo; set it to an internal mirror when air-gapped).

Usage:
  python3 scripts/seed_skills.py [--dir skills/ecc --dir skills/platform] [--url http://localhost:4000] [--key sk-...] [--prune]
Env: LITELLM_URL, LITELLM_MASTER_KEY, SKILLS_DIR (comma separated), ECC_GIT_URL, ECC_GIT_PATH_PREFIX (default "skills")
"""
from __future__ import annotations

import argparse
import io
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
import uuid
import zipfile
from pathlib import Path

FRONTMATTER = re.compile(r"^---\s*\n(.*?)\n---", re.S)


def frontmatter(skill_md: str) -> dict[str, str]:
    m = FRONTMATTER.match(skill_md)
    out: dict[str, str] = {}
    if m:
        for line in m.group(1).splitlines():
            if ":" in line and not line.startswith((" ", "\t")):
                k, v = line.split(":", 1)
                out[k.strip()] = v.strip().strip("'\"")
    return out


def zip_skill(skill_dir: Path) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(skill_dir.rglob("*")):
            if f.is_file():
                z.write(f, Path(skill_dir.name) / f.relative_to(skill_dir))
    return buf.getvalue()


def multipart(fields: dict[str, str], files: dict[str, tuple[str, bytes]]) -> tuple[bytes, str]:
    boundary = uuid.uuid4().hex
    out = io.BytesIO()
    for k, v in fields.items():
        out.write(f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode())
    for k, (name, data) in files.items():
        out.write(f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"; filename="{name}"\r\n'
                  f"Content-Type: application/zip\r\n\r\n".encode())
        out.write(data + b"\r\n")
    out.write(f"--{boundary}--\r\n".encode())
    return out.getvalue(), f"multipart/form-data; boundary={boundary}"


def request(url: str, key: str, data: bytes | None = None, ctype: str | None = None) -> dict:
    headers = {"Authorization": f"Bearer {key}"}
    if ctype:
        headers["Content-Type"] = ctype
    with urllib.request.urlopen(urllib.request.Request(url, data=data, headers=headers), timeout=60) as r:
        return json.load(r)


def existing_skills(base: str, key: str) -> dict[str, str]:
    """display_title -> skill id. The litellm_proxy store ignores after_id, so fetch one large page."""
    page = request(f"{base}/v1/skills?custom_llm_provider=litellm_proxy&limit=5000", key)
    return {s["display_title"]: s["id"] for s in page.get("data", [])}


def published_archives(base: str) -> dict[str, str]:
    """name -> archive URL from LiteLLM's public skills index (empty if the index is disabled)."""
    try:
        with urllib.request.urlopen(f"{base}/.well-known/skills/index.json", timeout=30) as r:
            return {s["name"]: s["url"] for s in json.load(r).get("skills", [])}
    except Exception:
        return {}


def published_skill_md(url: str | None) -> str | None:
    """SKILL.md text stored in LiteLLM for one skill, or None if it cannot be read (then nothing is replaced)."""
    if not url:
        return None
    try:
        with urllib.request.urlopen(url, timeout=30) as r:
            z = zipfile.ZipFile(io.BytesIO(r.read()))
        name = next(n for n in z.namelist() if n.rsplit("/", 1)[-1] == "SKILL.md")
        return z.read(name).decode("utf-8", errors="ignore")
    except Exception:
        return None


def delete(url: str, key: str) -> None:
    req = urllib.request.Request(url, method="DELETE", headers={"Authorization": f"Bearer {key}"})
    urllib.request.urlopen(req, timeout=60).read()


def register_marketplace(base: str, key: str, skills: list[Path], prune: bool = False) -> None:
    """Register each skill in the Claude Code marketplace (shown on the LiteLLM UI "Skills" page)."""
    git_url = os.getenv("ECC_GIT_URL", "https://github.com/affaan-m/ecc.git")
    prefix = os.getenv("ECC_GIT_PATH_PREFIX", "skills").strip("/")
    try:
        listing = request(f"{base}/claude-code/plugins?limit=5000", key)
    except urllib.error.HTTPError as e:
        print(f"marketplace: listing failed ({e.code}), skipped", file=sys.stderr)
        return
    items = listing.get("plugins", listing.get("data", listing)) if isinstance(listing, dict) else listing
    have = {p["name"] for p in items} if isinstance(items, list) else set()
    created = failed = 0
    for d in skills:
        meta = frontmatter((d / "SKILL.md").read_text(encoding="utf-8", errors="ignore"))
        name = re.sub(r"[^a-z0-9-]+", "-", (meta.get("name") or d.name).lower()).strip("-")
        if name in have:
            continue
        body = json.dumps({
            "name": name,
            "description": meta.get("description", "")[:1000],
            "source": {"source": "git-subdir", "url": git_url, "path": f"{prefix}/{d.name}"},
            "category": "ecc", "domain": "Engineering", "namespace": "ecc",
            "author": {"name": "ECC (affaan-m/ecc)"}, "homepage": "https://github.com/affaan-m/ecc",
            "keywords": ["ecc", "skill"],
        }).encode()
        try:
            request(f"{base}/claude-code/plugins", key, body, "application/json")
            try:
                request(f"{base}/claude-code/plugins/{name}/enable", key, b"{}", "application/json")
            except urllib.error.HTTPError:
                pass
            created += 1
        except urllib.error.HTTPError as e:
            failed += 1
            print(f"  ! marketplace {name}: {e.code} {e.read()[:200]!r}", file=sys.stderr)
    removed = 0
    if prune:
        wanted = {re.sub(r"[^a-z0-9-]+", "-", (frontmatter((d / "SKILL.md").read_text(encoding="utf-8", errors="ignore"))
                  .get("name") or d.name).lower()).strip("-") for d in skills}
        for p in items if isinstance(items, list) else []:
            if p["name"] not in wanted:
                delete(f"{base}/claude-code/plugins/{p['name']}", key)
                removed += 1
    print(f"marketplace: {len(skills)} skills, {created} registered, {len(have)} already present, "
          f"{removed} removed, {failed} failed")


def wait_ready(base: str, timeout: int = 300) -> None:
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            urllib.request.urlopen(f"{base}/health/liveliness", timeout=5)
            return
        except Exception:
            time.sleep(3)
    sys.exit(f"LiteLLM not reachable at {base}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", action="append",
                    help="skills folder (repeatable); default: $SKILLS_DIR (comma separated) or skills/ecc + skills/platform")
    ap.add_argument("--url", default=os.getenv("LITELLM_URL", "http://localhost:4000"))
    ap.add_argument("--key", default=os.getenv("LITELLM_MASTER_KEY", "sk-ai-platform-master-key"))
    ap.add_argument("--prune", action="store_true",
                    help="delete skills (store + marketplace) that are no longer in --dir; makes the dir the source of truth")
    a = ap.parse_args()
    base = a.url.rstrip("/")
    wait_ready(base)

    dirs = a.dir or [d for d in os.getenv("SKILLS_DIR", "skills/ecc,skills/platform").split(",") if d]
    skills = sorted((p.parent for d in dirs for p in Path(d).glob("*/SKILL.md")), key=lambda p: p.name)
    have = existing_skills(base, a.key)
    archive_urls = published_archives(base)
    created = skipped = updated = failed = 0
    for d in skills:
        local_md = (d / "SKILL.md").read_text(encoding="utf-8", errors="ignore")
        meta = frontmatter(local_md)
        title = meta.get("name") or d.name
        if title in have:
            if published_skill_md(archive_urls.get(title)) in (None, local_md):
                skipped += 1
                continue
            # content changed in the folder: replace the stored copy
            delete(f"{base}/v1/skills/{have[title]}?custom_llm_provider=litellm_proxy", a.key)
            updated += 1
        body, ctype = multipart(
            {"display_title": title, "description": meta.get("description", "")[:1024],
             "custom_llm_provider": "litellm_proxy"},
            {"files[]": (f"{d.name}.zip", zip_skill(d))},
        )
        try:
            request(f"{base}/v1/skills?beta=true", a.key, body, ctype)
            created += 0 if title in have else 1
        except urllib.error.HTTPError as e:
            failed += 1
            print(f"  ! {title}: {e.code} {e.read()[:200]!r}", file=sys.stderr)
    removed = 0
    if a.prune:
        wanted = {frontmatter((d / "SKILL.md").read_text(encoding="utf-8", errors="ignore")).get("name") or d.name
                  for d in skills}
        for title, sid in have.items():
            if title not in wanted:
                delete(f"{base}/v1/skills/{sid}?custom_llm_provider=litellm_proxy", a.key)
                removed += 1
    print(f"skills: {len(skills)} found, {created} created, {updated} updated, {skipped} unchanged, "
          f"{removed} removed, {failed} failed")
    register_marketplace(base, a.key, skills, prune=a.prune)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
