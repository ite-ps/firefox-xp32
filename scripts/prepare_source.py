#!/usr/bin/env python3
"""Fetch Firefox ESR 153.10.0 and apply the Windows XP 32-bit port.

The port is based on the community "Firefox for Windows 7 REWORK" patch
series for esr153 (commit da5b9b83d135c4879b09f9e459ead7f6e8fc0e96), plus a
small set of local patches from patches/local/.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE_DIR = ROOT / "firefox-src"
CACHE_DIR = ROOT / ".cache"
TARBALL_PATH = CACHE_DIR / "firefox-esr153.10.0-da5b9b83.tar.gz"
REWORK_DIR = ROOT / "third_party" / "rework-153.10.0"
FEODOR2_DIR = REWORK_DIR / "Feodor2"
FFVPX_DIR = REWORK_DIR / "ffvpx"
OVERRIDE_PATCH_DIR = ROOT / "patches" / "overrides"
LOCAL_PATCH_DIR = ROOT / "patches" / "local"

UPSTREAM_COMMIT = "da5b9b83d135c4879b09f9e459ead7f6e8fc0e96"
UPSTREAM_GIT_URL = "https://github.com/mozilla-firefox/firefox.git"
TARBALL_URL = (
    "https://codeload.github.com/mozilla-firefox/firefox/tar.gz/"
    + UPSTREAM_COMMIT
)
# Optional expected SHA-256 of the full upstream source tarball. The digest of
# the downloaded archive is always printed; set it here if you want the script
# to enforce a specific archive.
TARBALL_SHA256: str | None = None

MARKER_SOURCE = ".xp32-source-commit"
MARKER_PATCHES = ".xp32-patches-applied"


def log(msg: str) -> None:
    print(f"[xp32] {msg}", flush=True)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def run(cmd: list[str], cwd: Path | None = None, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=str(cwd) if cwd else None, check=check)


def git_apply(source: Path, patch_path: Path, check_first: bool = True) -> None:
    base = ["git", "-C", str(source), "apply", "--ignore-space-change"]
    if check_first:
        res = subprocess.run(
            base + ["--check", str(patch_path)],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(
                f"Patch does not apply: {patch_path}\n{res.stderr.strip()}"
            )
    res = subprocess.run(
        base + [str(patch_path)],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if res.returncode != 0:
        raise RuntimeError(f"git apply failed for {patch_path}\n{res.stderr.strip()}")


def download(url: str, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    headers = {"User-Agent": "firefox-xp32-port/1.0"}
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token and ("github" in url or "codeload" in url):
        # Authenticated codeload requests avoid the HTTP 429 shared-IP limits
        # that GitHub Actions runners frequently hit.
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    last_error: Exception | None = None
    for attempt in range(1, 4):
        try:
            log(f"downloading {url} (attempt {attempt}/3)")
            with urllib.request.urlopen(req, timeout=180) as resp, tmp.open("wb") as out:
                total = int(resp.headers.get("Content-Length") or 0)
                done = 0
                last = time.monotonic()
                while True:
                    chunk = resp.read(1024 * 1024)
                    if not chunk:
                        break
                    out.write(chunk)
                    done += len(chunk)
                    now = time.monotonic()
                    if now - last > 15:
                        last = now
                        if total:
                            log(f"  {done / 1048576:.0f} / {total / 1048576:.0f} MiB")
                        else:
                            log(f"  {done / 1048576:.0f} MiB")
            if total and done != total:
                raise RuntimeError(f"short download: {done} of {total} bytes")
            tmp.replace(dest)
            return
        except Exception as exc:  # noqa: BLE001
            last_error = exc
            tmp.unlink(missing_ok=True)
            log(f"download failed: {exc}")
            if attempt < 3:
                log("retrying in 20 seconds; you can also download the archive manually and pass --tarball")
                time.sleep(20)
    raise RuntimeError(
        f"could not download {url}: {last_error}. "
        "Download the archive manually and pass it via --tarball."
    )


def fetch_source_git(force: bool = False) -> None:
    """Fetch the exact upstream commit with git (avoids codeload rate limits)."""
    if SOURCE_DIR.exists() and not force:
        marker = SOURCE_DIR / MARKER_SOURCE
        if marker.exists() and marker.read_text().strip() == UPSTREAM_COMMIT:
            log(f"source already present at {SOURCE_DIR}")
            return
        raise RuntimeError(
            f"{SOURCE_DIR} exists but was not prepared by this script; "
            "use --force to replace it"
        )
    if force and SOURCE_DIR.exists():
        shutil.rmtree(SOURCE_DIR)
    SOURCE_DIR.mkdir(parents=True, exist_ok=True)
    run(["git", "init", "-q"], cwd=SOURCE_DIR)
    run(["git", "config", "core.autocrlf", "false"], cwd=SOURCE_DIR)
    run(["git", "config", "core.eol", "lf"], cwd=SOURCE_DIR)
    run(["git", "remote", "add", "origin", UPSTREAM_GIT_URL], cwd=SOURCE_DIR)

    # Optional auth header (used by GitHub Actions to avoid anonymous throttling).
    extra: list[str] = []
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token:
        b64 = base64.b64encode(f"x-access-token:{token}".encode()).decode()
        extra = ["-c", f"http.extraHeader=AUTHORIZATION: basic {b64}"]

    log(f"fetching {UPSTREAM_COMMIT} via git (shallow, HTTP/1.1)...")
    last_err: Exception | None = None
    for attempt in range(1, 4):
        cmd = [
            "git",
            "-c",
            "http.version=HTTP/1.1",
            "-c",
            "http.lowSpeedLimit=0",
            "-c",
            "http.lowSpeedTime=999999",
            *extra,
            "fetch",
            "--depth",
            "1",
            "--no-tags",
            "origin",
            UPSTREAM_COMMIT,
        ]
        res = subprocess.run(cmd, cwd=str(SOURCE_DIR))
        if res.returncode == 0:
            last_err = None
            break
        last_err = RuntimeError(f"git fetch exited with {res.returncode}")
        log(f"git fetch attempt {attempt}/3 failed; retrying in 15s")
        if attempt < 3:
            time.sleep(15)
    if last_err is not None:
        raise RuntimeError(f"git fetch failed: {last_err}")

    run(["git", "checkout", "-q", "FETCH_HEAD"], cwd=SOURCE_DIR)
    # Drop the shallow pack after checkout; re-init a cheap empty repo for git apply.
    shutil.rmtree(SOURCE_DIR / ".git")
    run(["git", "init", "-q"], cwd=SOURCE_DIR)
    (SOURCE_DIR / MARKER_SOURCE).write_text(UPSTREAM_COMMIT + "\n")
    log(f"source checked out to {SOURCE_DIR}")


def fetch_source(tarball: str | None = None, force: bool = False) -> None:
    if SOURCE_DIR.exists() and not force:
        marker = SOURCE_DIR / MARKER_SOURCE
        if marker.exists() and marker.read_text().strip() == UPSTREAM_COMMIT:
            log(f"source already present at {SOURCE_DIR}")
            return
        raise RuntimeError(
            f"{SOURCE_DIR} exists but was not prepared by this script; "
            "use --force to replace it"
        )

    CACHE_DIR.mkdir(exist_ok=True)
    if tarball:
        src_tar = Path(tarball).expanduser().resolve()
        if not src_tar.is_file():
            raise RuntimeError(f"tarball not found: {src_tar}")
    else:
        src_tar = TARBALL_PATH
        if not src_tar.is_file() or (
            TARBALL_SHA256 is not None and sha256_file(src_tar) != TARBALL_SHA256
        ):
            download(TARBALL_URL, src_tar)

    digest = sha256_file(src_tar)
    log(f"tarball sha256: {digest}")
    if TARBALL_SHA256 is not None and digest != TARBALL_SHA256:
        raise RuntimeError("tarball SHA-256 mismatch")

    if force and SOURCE_DIR.exists():
        shutil.rmtree(SOURCE_DIR)

    tmp_dir = ROOT / ".firefox-extract-tmp"
    if tmp_dir.exists():
        shutil.rmtree(tmp_dir)
    tmp_dir.mkdir()

    log("extracting Firefox source (this takes a few minutes)...")
    with tarfile.open(src_tar, "r:gz") as tf:
        members = tf.getmembers()
        top = members[0].name.split("/", 1)[0] if members else ""
        for m in members:
            name = m.name
            if name == top:
                continue
            if name.startswith(top + "/"):
                m.name = name[len(top) + 1 :]
            elif top:
                continue
            if not m.name:
                continue
            tf.extract(m, tmp_dir, filter="data") if hasattr(tarfile, "data_filter") else tf.extract(m, tmp_dir)

    tmp_dir.rename(SOURCE_DIR)
    run(["git", "init", "-q"], cwd=SOURCE_DIR)
    (SOURCE_DIR / MARKER_SOURCE).write_text(UPSTREAM_COMMIT + "\n")
    log(f"source extracted to {SOURCE_DIR}")


def read_hashes() -> list[str]:
    hashes = []
    with (FEODOR2_DIR / "commit_hashes.txt").open(encoding="utf-8-sig") as f:
        for line in f:
            h = line.strip()
            if h:
                hashes.append(h)
    missing = [h for h in hashes if not (FEODOR2_DIR / f"{h}.diff").is_file()]
    if missing:
        raise RuntimeError(f"missing patch files: {missing}")
    return hashes


def update_rust_checksums(patches: list[Path]) -> None:
    """Refresh .cargo-checksum.json for patched vendored Rust crates.

    REWORK patches modify a handful of files under third_party/rust/. Cargo
    verifies vendored file hashes and refuses to build when they differ, so we
    update the checksum entries for exactly the files touched by the patches.
    """
    changed: set[str] = set()
    for p in patches:
        text = p.read_text(encoding="utf-8", errors="ignore")
        for m in re.finditer(
            r"^(?:diff --git a/|[-+]{3} [ab]/)(third_party/rust/[^\s]+)", text, re.M
        ):
            changed.add(m.group(1).strip())

    updated = 0
    missing = 0
    for rel in sorted(changed):
        parts = rel.split("/")
        if len(parts) < 4 or parts[0] != "third_party" or parts[1] != "rust":
            continue
        crate = parts[2]
        inner = "/".join(parts[3:])
        crate_dir = SOURCE_DIR / "third_party" / "rust" / crate
        cs_path = crate_dir / ".cargo-checksum.json"
        if not cs_path.is_file():
            missing += 1
            continue
        data = json.loads(cs_path.read_text(encoding="utf-8"))
        files = data.setdefault("files", {})
        target = crate_dir / inner
        if target.is_file():
            digest = sha256_file(target)
            if files.get(inner) != digest:
                files[inner] = digest
                updated += 1
        elif inner in files:
            del files[inner]
            updated += 1
        cs_path.write_text(
            json.dumps(data, separators=(",", ":"), sort_keys=True) + "\n",
            encoding="utf-8",
        )
    log(
        f"updated Cargo checksums for {updated} patched vendored file(s)"
        + (f" ({missing} crate(s) without .cargo-checksum.json skipped)" if missing else "")
    )


def apply_patches() -> None:
    marker = SOURCE_DIR / MARKER_SOURCE
    if not marker.exists() or marker.read_text().strip() != UPSTREAM_COMMIT:
        raise RuntimeError("Run the fetch step first (source is not prepared).")
    if (SOURCE_DIR / MARKER_PATCHES).exists():
        log("patches already applied; nothing to do")
        return

    hashes = read_hashes()
    # Upstream apply_patches.bat applies commit_hashes.txt in reverse order:
    # newest upstream commits first, so older XP-restoring patches come last.
    order = list(reversed(hashes))
    log(f"applying {len(order)} REWORK patches (reverse commit_hashes.txt order)...")
    applied = []
    local_patched_files: set[str] = set()

    def record_patch_files(patch_path: Path, dest: set[str]) -> None:
        for line in patch_path.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("+++ b/"):
                name = line[6:].strip()
                if name and name != "/dev/null":
                    dest.add(name)

    for idx, h in enumerate(order, 1):
        override = OVERRIDE_PATCH_DIR / f"{h}.diff"
        diff = override if override.is_file() else FEODOR2_DIR / f"{h}.diff"
        try:
            git_apply(SOURCE_DIR, diff, check_first=True)
        except Exception:
            log(f"failed at patch {idx}/{len(order)}: {h}.diff")
            log("patches applied before failure: " + " ".join(applied))
            raise
        applied.append(h)
        if idx % 25 == 0 or idx == len(order):
            log(f"  {idx}/{len(order)} patches applied")

    log("replacing media/ffvpx with the XP-compatible ffvpx overlay...")
    target = SOURCE_DIR / "media" / "ffvpx"
    if target.exists():
        shutil.rmtree(target)
    shutil.copytree(
        FFVPX_DIR,
        target,
        ignore=shutil.ignore_patterns("changes.patch"),
    )

    local: list[Path] = []
    if LOCAL_PATCH_DIR.is_dir():
        local = sorted(LOCAL_PATCH_DIR.glob("*.patch"))
        log(f"applying {len(local)} local patch(es)...")
        for p in local:
            log(f"  {p.name}")
            git_apply(SOURCE_DIR, p, check_first=True)
            record_patch_files(p, local_patched_files)

    # Only local patches can differ from the cached objdir; REWORK patches are
    # a fixed snapshot, so retouching all of their files would force pointless
    # rebuilds (especially Rust).
    (SOURCE_DIR / ".xp32-patched-files").write_text(
        "\n".join(sorted(local_patched_files)) + "\n", encoding="utf-8"
    )

    all_patches = [OVERRIDE_PATCH_DIR / f"{h}.diff" if (OVERRIDE_PATCH_DIR / f"{h}.diff").is_file() else FEODOR2_DIR / f"{h}.diff" for h in order]
    all_patches += local
    update_rust_checksums(all_patches)

    (SOURCE_DIR / MARKER_PATCHES).write_text(
        f"rework=153.10.0+{UPSTREAM_COMMIT}\nupstream_patches={len(order)}\n"
        f"local_patches={len(list(LOCAL_PATCH_DIR.glob('*.patch'))) if LOCAL_PATCH_DIR.is_dir() else 0}\n"
    )
    log("done: Firefox source is prepared for Windows XP 32-bit development.")
    log("Next: see docs/build-windows.md (toolchain + mozconfig).")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("step", choices=["fetch", "apply", "all"], nargs="?", default="all")
    ap.add_argument("--tarball", help="use an already downloaded source tarball")
    ap.add_argument(
        "--git",
        action="store_true",
        help="fetch source via git fetch --depth 1 instead of the codeload tarball",
    )
    ap.add_argument("--force", action="store_true", help="replace firefox-src")
    args = ap.parse_args()

    if args.step in ("fetch", "all"):
        if args.git:
            fetch_source_git(args.force)
        else:
            fetch_source(args.tarball, args.force)
    if args.step in ("apply", "all"):
        apply_patches()
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001
        print(f"[xp32] ERROR: {exc}", file=sys.stderr)
        sys.exit(1)
