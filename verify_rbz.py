#!/usr/bin/env python3
"""Verify that an RBZ exactly matches the current source tree.

Release and development archives must contain the original, readable Ruby
bytes. Encoded/eval loaders are rejected, even if their payload matches source.
The mode only identifies the archive's release/development naming convention.

Usage:
    python3 verify_rbz.py [--mode auto|release|plain] [path/to.rbz]

With no path, the newest release archive is selected; development archives are
deliberately excluded. Exit code 0 means the archive matches, 1 means it does
not match or could not be read, and 2 is an argument error.
"""

import argparse
import collections
import fnmatch
import glob
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import sys
import zipfile


ROOT = Path(__file__).resolve().parent
PACKAGE_DIR = ROOT / "kitchen_crafter"
# Extension Warehouse rejects an RBZ whose root holds anything beyond ONE .rb
# loader plus the directory of the same name ("Extra files found. RBZ package
# can only contain a single root .rb file and a directory by the same name").
# LICENSE therefore ships INSIDE kitchen_crafter/, not beside it.
ROOT_FILES = {"kitchen_crafter.rb"}
EXCLUDED_NAMES = {".DS_Store", "user_presets.json"}
EXCLUDED_NAME_PATTERNS = (
    "*-HamzahPC*",
    "*.bak",
    "*.bak_bugfix*",
    "_kc_viewer*_snapshot*",
)
EXCLUDED_DIR_PATTERNS = ("_pre_K_backup_*",)
# The support folder's regression test runs during the build but is pruned from
# the package: it declares its own top-level test class and modifies $LOAD_PATH,
# both of which Extension Warehouse review flags, and a signed release has no use
# for it. Local safety snapshots are likewise not package source. build_rbz.sh
# removes both from the staged tree; keep the inventories in step.
EXCLUDED_DIRS = {"backups", "test", "KitchenCrafterData"}
# A submission may never hide Ruby behind a loader. Check the source as well
# as the package so accidentally wrapping both cannot make equality pass.
EVAL_RE = re.compile(rb'\b(?:eval|instance_eval|class_eval|module_eval)\s*\(')


def relative_source_path(path):
    return path.relative_to(ROOT).as_posix()


def excluded_source(path):
    relative = path.relative_to(ROOT)
    if path.name in EXCLUDED_NAMES or "__MACOSX" in relative.parts:
        return True
    if any(fnmatch.fnmatchcase(path.name.lower(), pattern.lower()) for pattern in EXCLUDED_NAME_PATTERNS):
        return True
    return any(
        part.lower() in {name.lower() for name in EXCLUDED_DIRS} or
        any(fnmatch.fnmatchcase(part.lower(), pattern.lower()) for pattern in EXCLUDED_DIR_PATTERNS)
        for part in relative.parts
    )


# Discover every shipped Ruby file, including newly added support modules.
IMPL = {
    relative_source_path(path)
    for path in PACKAGE_DIR.rglob("*.rb")
    if path.is_file() and not excluded_source(path)
}


def expected_source_files():
    expected = set(ROOT_FILES)
    for path in PACKAGE_DIR.rglob("*"):
        if path.is_file() and not excluded_source(path):
            expected.add(relative_source_path(path))
    return expected


def digest(data):
    return hashlib.sha256(data).hexdigest()[:12]


def default_release_path():
    candidates = [
        Path(path)
        for path in glob.glob(str(ROOT / "dist" / "kitchen_crafter-*.rbz"))
        if not path.endswith("-dev.rbz")
    ]
    if not candidates:
        return None
    return max(candidates, key=lambda path: path.stat().st_mtime)


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rbz", nargs="?", type=Path, help="archive to verify")
    parser.add_argument(
        "--mode", choices=("auto", "release", "plain"), default="auto",
        help="archive naming mode; all modes require plain source",
    )
    return parser.parse_args(argv)


def archive_mode(path, requested):
    if requested != "auto":
        return requested
    return "plain" if path.name.endswith("-dev.rbz") else "release"


def safe_entry_name(name):
    path = PurePosixPath(name)
    return not path.is_absolute() and ".." not in path.parts and "\\" not in name


def verify_archive(rbz, mode):
    print(f"verifying: {os.path.relpath(rbz, ROOT)}")
    print(f"mode: {mode}\n")

    expected = expected_source_files()
    mismatch = 0
    extra = 0
    missing = 0
    problems = []

    try:
        archive = zipfile.ZipFile(rbz)
    except (FileNotFoundError, OSError, zipfile.BadZipFile) as error:
        print(f"RESULT: could not read rbz ({error})")
        return 1

    with archive:
        names = archive.namelist()
        file_entries = [name for name in names if not name.endswith("/")]
        counts = collections.Counter(names)
        duplicates = sorted(name for name, count in counts.items() if count > 1)
        if duplicates:
            print(f"[entries] duplicate paths: {len(duplicates)} -> BAD")
            problems.append(f"{len(duplicates)} duplicate entries")
        else:
            print("[entries] duplicate paths: 0 -> OK")

        unsafe = sorted(name for name in names if not safe_entry_name(name))
        print(f"[paths] unsafe/non-POSIX entries: {len(unsafe)} -> {'OK' if not unsafe else 'BAD'}")
        if unsafe:
            problems.append(f"{len(unsafe)} unsafe/non-POSIX entries")

        # Extension Warehouse layout gate. The uploader rejects the package with
        # "Extra files found. RBZ package can only contain a single root .rb file
        # and a directory by the same name" — catch that here rather than after a
        # round trip through the upload form.
        loader = sorted(ROOT_FILES)[0]
        expected_roots = {loader, loader[: -len(".rb")]}
        actual_roots = sorted({name.split("/")[0] for name in names})
        stray_roots = sorted(set(actual_roots) - expected_roots)
        print(
            f"[warehouse] root entries: {actual_roots} -> "
            f"{'OK' if not stray_roots else 'BAD'}"
        )
        for name in stray_roots:
            print(
                f"[root] {name}: Extension Warehouse allows only {loader} and "
                f"{loader[: -len('.rb')]}/ at the package root"
            )
        if stray_roots:
            problems.append(
                f"{len(stray_roots)} extra root entries ({', '.join(stray_roots)})"
            )

        bad_permissions = []
        for info in archive.infolist():
            expected_mode = 0o755 if info.is_dir() else 0o644
            actual_mode = (info.external_attr >> 16) & 0o777
            if actual_mode != expected_mode:
                bad_permissions.append((info.filename, actual_mode, expected_mode))
        print(
            f"[permissions] non-normalized entries: {len(bad_permissions)} -> "
            f"{'OK' if not bad_permissions else 'BAD'}"
        )
        for name, actual_mode, expected_mode in bad_permissions:
            print(f"[mode] {name}: {actual_mode:04o}, expected {expected_mode:04o}")
        if bad_permissions:
            problems.append(f"{len(bad_permissions)} non-normalized permissions")

        in_rbz = set()
        for name in file_entries:
            in_rbz.add(name)
            if not safe_entry_name(name):
                continue
            if name not in expected:
                print(f"[extra]  {name}: present in rbz but not in package source inventory")
                extra += 1
                continue

            data = archive.read(name)
            kind = "plain"
            disk = (ROOT / PurePosixPath(name)).read_bytes()
            if name in IMPL | ROOT_FILES and (EVAL_RE.search(data) or EVAL_RE.search(disk)):
                print(f"[source] {name}: eval loader is forbidden in a submission")
                problems.append(f"{name} contains eval")
            if data != disk:
                print(
                    f"[DIFFER] {name} ({kind}): rbz {len(data)}B/{digest(data)} "
                    f"!= source {len(disk)}B/{digest(disk)}"
                )
                mismatch += 1

        for name in sorted(expected - in_rbz):
            print(f"[missing] {name}: in source inventory but not in rbz")
            missing += 1

    summary = (
        f"{len(file_entries)} files checked | mismatched {mismatch} | "
        f"extra {extra} | missing {missing}"
    )
    if not problems and mismatch == extra == missing == 0:
        print(f"\nRESULT: rbz MATCHES current source ({summary})")
        return 0

    detail = "; ".join(problems) if problems else "see above"
    print(f"\nRESULT: rbz does NOT match ({summary}; {detail})")
    return 1


def main(argv=None):
    args = parse_args(argv)
    rbz = args.rbz or default_release_path()
    if rbz is None:
        print("no release dist/kitchen_crafter-*.rbz found")
        return 1
    rbz = rbz.expanduser().resolve()
    return verify_archive(rbz, archive_mode(rbz, args.mode))


if __name__ == "__main__":
    sys.exit(main())
