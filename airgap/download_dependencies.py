#!/usr/bin/env python3
"""Download every AI Platform dependency listed in airgap/dependencies.txt into airgap/dependencies/.

Run on a machine WITH internet access (needs: python3, docker, npm, git). Then copy the whole
repository to the air-gapped server and run airgap/install_server.sh there.

  python3 airgap/download_dependencies.py                 # everything (except model weights)
  python3 airgap/download_dependencies.py --only image    # one kind: image | binary | npm | git
  python3 airgap/download_dependencies.py --force         # re-download even if present

Idempotent: finished files are skipped. Writes airgap/dependencies/SHA256SUMS at the end
(verified by install_server.sh). Model weights are deliberately not downloaded.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "dependencies"
MANIFEST = HERE / "dependencies.txt"


def log(msg: str) -> None:
    print(f"[airgap] {msg}", flush=True)


def run(cmd: list[str], **kw) -> subprocess.CompletedProcess:
    log("$ " + " ".join(cmd))
    return subprocess.run(cmd, check=True, **kw)


def parse_manifest() -> list[dict]:
    entries = []
    for line in MANIFEST.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        kind, name, ref, source, dest = [p.strip() for p in line.split("|")]
        entries.append({"kind": kind, "name": name, "ref": ref, "source": source, "dest": dest})
    return entries


def fetch(url: str, dest: Path) -> None:
    tmp = dest.with_suffix(dest.suffix + ".part")
    log(f"GET {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "ai-platform-airgap-downloader"})
    with urllib.request.urlopen(req, timeout=600) as r, open(tmp, "wb") as f:
        shutil.copyfileobj(r, f, length=1 << 20)
    tmp.rename(dest)


def do_image(e: dict, dest: Path) -> None:
    image = e["name"]                       # e.g. ollama/ollama:0.17.7
    repo = image.rsplit(":", 1)[0]
    pinned = f"{repo}@{e['ref']}"
    run(["docker", "pull", "--quiet", pinned])
    run(["docker", "tag", pinned, image])   # the tag docker-compose.yml references
    tmp = dest.with_suffix(dest.suffix + ".part")
    log(f"docker save {image} | gzip > {dest.relative_to(HERE)}")
    with gzip.open(tmp, "wb", compresslevel=6) as gz:
        proc = subprocess.Popen(["docker", "save", image], stdout=subprocess.PIPE)
        shutil.copyfileobj(proc.stdout, gz, length=1 << 20)
        if proc.wait() != 0:
            raise RuntimeError(f"docker save {image} failed")
    tmp.rename(dest)


def do_binary(e: dict, dest: Path) -> None:
    fetch(e["source"], dest)


def do_npm(e: dict, dest: Path) -> None:
    """Resolve @opencode-ai/plugin exactly as opencode does in its config dir and bundle node_modules."""
    npm = shutil.which("npm") or shutil.which("npm.cmd")
    if not npm:
        raise RuntimeError("npm is required for the npm dependency")
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "package.json").write_text(json.dumps({"dependencies": {e["name"]: e["ref"]}}, indent=2) + "\n")
        run([npm, "install", "--no-audit", "--no-fund", "--omit=dev"], cwd=t, stdout=subprocess.DEVNULL)
        with tarfile.open(dest, "w:gz") as tar:
            for name in ("package.json", "package-lock.json", "node_modules"):
                tar.add(t / name, arcname=name)
        # zip twin for Windows (Expand-Archive), same content
        zdest = dest.with_name(dest.name.replace(".tar.gz", ".zip"))
        with zipfile.ZipFile(zdest, "w", zipfile.ZIP_DEFLATED) as z:
            for p in sorted(t.rglob("*")):
                if p.is_file():
                    z.write(p, p.relative_to(t).as_posix())


def do_git(e: dict, dest: Path) -> None:
    if e["source"].startswith("local:"):
        # build a small repository from a folder of this repo (e.g. the curated skills)
        src = HERE.parent / e["source"][len("local:"):]
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "repo"
            # every <group>/<skill>/SKILL.md under src becomes skills/<skill>/ (the marketplace path layout)
            for skill_md in sorted(src.glob("*/*/SKILL.md")):
                shutil.copytree(skill_md.parent, repo / "skills" / skill_md.parent.name)
            for extra in sorted(src.glob("*/LICENSE")) + sorted(src.glob("*/SOURCE.txt")):
                shutil.copy2(extra, repo / f"{extra.parent.name}-{extra.name}")
            git = ["git", "-C", str(repo), "-c", "user.name=ai-platform", "-c", "user.email=ai-platform@localhost"]
            run(["git", "init", "--quiet", "-b", "main", str(repo)])
            run(git + ["add", "-A"])
            run(git + ["commit", "--quiet", "-m", "AI Platform curated skills"])
            run(git + ["bundle", "create", str(dest), "--all"])
        return
    with tempfile.TemporaryDirectory() as tmp:
        repo = Path(tmp) / "repo"
        run(["git", "clone", "--quiet", "--no-checkout", e["source"], str(repo)])
        run(["git", "-C", str(repo), "cat-file", "-e", e["ref"] + "^{commit}"])
        run(["git", "-C", str(repo), "branch", "-f", "airgap-pinned", e["ref"]])
        run(["git", "-C", str(repo), "bundle", "create", str(dest), "--all"])


HANDLERS = {"image": do_image, "binary": do_binary, "npm": do_npm, "git": do_git}


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", choices=sorted(HANDLERS), help="download only one kind of dependency")
    ap.add_argument("--force", action="store_true", help="re-download files that already exist")
    a = ap.parse_args()

    failures = []
    for e in parse_manifest():
        if e["kind"] == "model":
            log(f"skip model weights {e['name']} (provide separately, see docs/AIRGAP.md)")
            continue
        if a.only and e["kind"] != a.only:
            continue
        dest = OUT / e["dest"]
        dest.parent.mkdir(parents=True, exist_ok=True)
        if dest.exists() and not a.force:
            log(f"have {e['dest']}")
            continue
        try:
            HANDLERS[e["kind"]](e, dest)
            log(f"ok   {e['dest']} ({dest.stat().st_size / 1e6:.1f} MB)")
        except Exception as ex:  # keep going, report at the end
            failures.append(f"{e['kind']} {e['name']}: {ex}")
            log(f"FAIL {e['name']}: {ex}")

    files = sorted(p for p in OUT.rglob("*")
                   if p.is_file() and p.name != "SHA256SUMS" and not p.name.endswith(".part"))
    (OUT / "SHA256SUMS").write_text("".join(f"{sha256(p)}  {p.relative_to(OUT).as_posix()}\n" for p in files))
    log(f"{len(files)} files, {sum(p.stat().st_size for p in files) / 1e9:.2f} GB in {OUT}")
    if failures:
        log("failures:\n  " + "\n  ".join(failures))
        sys.exit(1)


if __name__ == "__main__":
    main()
