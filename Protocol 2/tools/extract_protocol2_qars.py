#!/usr/bin/env python3
"""Extract Protocol 2 Quartus archives chronologically by filename version per board."""

from __future__ import annotations

import argparse
from collections import defaultdict
from pathlib import Path, PurePosixPath
import re
import shutil
import struct
import subprocess
import zlib

SKIP_NAMES = {"qar_info.json", "zlib_out_time_stamp_tmp.tmp"}
NON_BOARD_DIRS = {"documentation", "tools", "source"}
ATLAS_SUBBOARDS = ("Mercury", "Metis", "Penelope", "PennyLane")


def read_exact(stream, size: int) -> bytes:
    data = stream.read(size)
    if len(data) != size:
        raise ValueError("truncated QAR archive")
    return data


def version_sort_key(archive: Path) -> tuple:
    """Parse version numbers strictly from the filename."""
    stem = archive.stem

    # 1. Explicit 'v' or 'V' version tag (e.g. v11.7_7-15-18 -> (11, 7))
    match = re.search(r"(?:^|[_\-\s])v(\d+(?:\.\d+)*)(?:[_\-\s]|$)", stem, re.IGNORECASE)
    if match:
        ver_nums = tuple(int(n) for n in match.group(1).split("."))
        return (ver_nums, stem.lower())

    # 2. Dotted version numbers without a 'v' prefix (e.g. Mercury_0.1, Penelope_4.1)
    dotted = re.findall(r"\d+(?:\.\d+)+", stem)
    if dotted:
        ver_nums = tuple(int(n) for n in dotted[-1].split("."))
        return (ver_nums, stem.lower())

    # 3. Trailing number
    trailing = re.search(r"(\d+)$", stem)
    if trailing:
        return ((int(trailing.group(1)),), stem.lower())

    return ((0,), stem.lower())


def discover_board_targets(protocol_root: Path) -> list[tuple[str, Path, list[Path]]]:
    """Return a list of (display_name, target_source_dir, sorted_qar_list) for every FPGA board."""
    targets: list[tuple[str, Path, list[Path]]] = []

    for board_dir in sorted(d for d in protocol_root.iterdir() if d.is_dir()):
        if board_dir.name.lower() in NON_BOARD_DIRS:
            continue

        # Ignore any bootloader QARs or folders containing 'bootload'
        all_qars = [
            p for p in board_dir.rglob("*.qar")
            if "bootload" not in str(p.relative_to(board_dir)).lower()
        ]
        if not all_qars:
            continue

        # 1. Protocol 2 Atlas (contains Mercury, Metis, Penelope + Skimmer_Receiver variants)
        if board_dir.name.lower() == "atlas":
            grouped: dict[tuple[bool, str], list[Path]] = defaultdict(list)

            for qar in all_qars:
                rel_parts = qar.relative_to(board_dir).parts
                is_skimmer = any("skimmer" in part.lower() for part in rel_parts[:-1])

                sub_match = next(
                    (sb for sb in ATLAS_SUBBOARDS if any(sb.lower() == part.lower() for part in rel_parts[:-1])),
                    None,
                )
                if not sub_match:
                    sub_match = next(
                        (sb for sb in ATLAS_SUBBOARDS if sb.lower() in qar.stem.lower()),
                        "Other",
                    )
                grouped[(is_skimmer, sub_match)].append(qar)

            for (is_skimmer, sub_name) in sorted(grouped):
                sorted_qars = sorted(grouped[(is_skimmer, sub_name)], key=version_sort_key)
                if is_skimmer:
                    display = f"Atlas/Skimmer_Receiver/{sub_name}"
                    target_source = board_dir / "Skimmer_Receiver" / sub_name / "source"
                else:
                    display = f"Atlas/{sub_name}"
                    target_source = board_dir / sub_name / "source"
                targets.append((display, target_source, sorted_qars))
            continue

        # 2. Protocol 1 ANAN-7000DLE_ANAN-8000DLE-Andromeda (3 distinct FPGA subdirectories)
        if "andromeda" in board_dir.name.lower():
            for fpga_dir in sorted(d for d in board_dir.iterdir() if d.is_dir()):
                fpga_qars = list(fpga_dir.rglob("*.qar"))
                if not fpga_qars:
                    continue
                boot_qars = [
                    p for p in fpga_qars
                    if "bootloader" in p.stem.lower()
                    or any("bootloader" in part.lower() for part in p.relative_to(fpga_dir).parts[:-1])
                ]
                main_qars = [p for p in fpga_qars if p not in boot_qars]
                if main_qars:
                    targets.append((
                        f"{board_dir.name}/{fpga_dir.name}",
                        fpga_dir / "source",
                        sorted(main_qars, key=version_sort_key),
                    ))
                if boot_qars:
                    targets.append((
                        f"{board_dir.name}/{fpga_dir.name}/Bootloader",
                        fpga_dir / "Bootloader" / "source",
                        sorted(boot_qars, key=version_sort_key),
                    ))
            continue

        # 3. Standard single-FPGA boards (separate Bootloader, Skimmer, and 100T builds)
        boot_qars = [
            p for p in all_qars
            if "bootloader" in p.stem.lower()
            or any("bootloader" in part.lower() for part in p.relative_to(board_dir).parts[:-1])
        ]
        skimmer_qars = [
            p for p in all_qars
            if p not in boot_qars
            and any("skimmer" in part.lower() for part in p.relative_to(board_dir).parts[:-1])
        ]
        exp_100t_qars = [
            p for p in all_qars
            if p not in boot_qars
            and any("100t" in part.lower() for part in p.relative_to(board_dir).parts[:-1])
        ]
        normal_qars = [
            p for p in all_qars
            if p not in boot_qars and p not in skimmer_qars and p not in exp_100t_qars
        ]

        if normal_qars:
            targets.append((
                board_dir.name,
                board_dir / "source",
                sorted(normal_qars, key=version_sort_key),
            ))
        if boot_qars:
            targets.append((
                f"{board_dir.name}/Bootloader",
                board_dir / "Bootloader" / "source",
                sorted(boot_qars, key=version_sort_key),
            ))
        if skimmer_qars:
            targets.append((
                f"{board_dir.name}/Skimmer_Receiver",
                board_dir / "Skimmer_Receiver" / "source",
                sorted(skimmer_qars, key=version_sort_key),
            ))
        if exp_100t_qars:
            targets.append((
                f"{board_dir.name}/Hermes_100T_firmware",
                board_dir / "Hermes_100T_firmware" / "source",
                sorted(exp_100t_qars, key=version_sort_key),
            ))

    return targets


def extract_archive_clean(archive: Path, output: Path) -> int:
    """Clear output directory and extract QAR contents cleanly, stripping any single top-level wrapper folder."""
    if output.exists():
        shutil.rmtree(output)
    output.mkdir(parents=True, exist_ok=True)

    entries: list[tuple[PurePosixPath, bytes]] = []
    with archive.open("rb") as stream:
        magic, count = struct.unpack("<HH", read_exact(stream, 4))
        if magic != 0x0271:
            raise ValueError(f"unsupported QAR signature in {archive}")

        for _ in range(count):
            data_len, _flags, name_len = struct.unpack("<IHH", read_exact(stream, 8))
            name = read_exact(stream, name_len).decode("utf-8")
            compressed = read_exact(stream, data_len)
            relative = PurePosixPath(name)

            if relative.is_absolute() or ".." in relative.parts or not relative.parts:
                raise ValueError(f"unsafe archive path: {name!r}")
            if relative.name in SKIP_NAMES:
                continue

            entries.append((relative, compressed))

        if stream.read(1):
            raise ValueError(f"unexpected trailing bytes after QAR entries in {archive}")

    # Strip redundant single top-level wrapper directory (e.g. 'Orion_NP_v0.1_source/...')
    # so files across all versions land at identical paths inside source/
    if entries and all(len(rel.parts) > 1 for rel, _ in entries):
        top_dirs = {rel.parts[0] for rel, _ in entries}
        if len(top_dirs) == 1:
            entries = [(PurePosixPath(*rel.parts[1:]), data) for rel, data in entries]

    written = 0
    for relative, compressed in entries:
        destination = output.joinpath(*relative.parts)
        if not destination.resolve().is_relative_to(output.resolve()):
            raise ValueError(f"archive path escapes output directory: {relative!r}")

        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(zlib.decompress(compressed))
        written += 1

    return written


def find_top_verilog_comments(source_dir: Path) -> str:
    """Find the main top-level .v file and return its leading comment block."""
    candidates = sorted(source_dir.glob("*.v"))
    candidates.sort(
        key=lambda p: (
            0 if re.match(r"^(hermes|angelia|orion|mercury|metis|penelope)", p.stem, re.I) else 1,
            len(p.name),
        )
    )

    for vfile in candidates:
        text = vfile.read_text(encoding="utf-8", errors="replace")
        if "module " not in text:
            continue
        lines = []
        for line in text.splitlines()[:150]:
            stripped = line.strip()
            if stripped.startswith("//") or stripped.startswith("/*") or stripped.startswith("*"):
                cleaned = stripped.lstrip("/* ").rstrip("*/ ").strip()
                if cleaned:
                    lines.append(cleaned)
            elif stripped.startswith("module "):
                break
        if len(lines) >= 3:
            return "\n".join(lines)
    return ""


def get_version_changelog(prev_comments: str, curr_comments: str) -> str:
    """Return only newly added comment lines compared to the previous QAR (empty on first QAR)."""
    if not prev_comments or not curr_comments:
        return ""

    prev_set = set(prev_comments.splitlines())
    new_lines = [line for line in curr_comments.splitlines() if line not in prev_set]
    return "\n".join(new_lines[:40]).strip()


def git_commit(repo_root: Path, target_dir: Path, message: str) -> None:
    """Stage changes in target_dir and create a Git commit if files changed."""
    subprocess.run(["git", "add", "-A", str(target_dir)], cwd=repo_root, check=True)
    diff = subprocess.run(["git", "diff", "--cached", "--quiet"], cwd=repo_root)
    if diff.returncode == 0:
        print("    (No file changes detected, skipping empty commit)")
        return
    subprocess.run(["git", "commit", "-q", "-m", message], cwd=repo_root, check=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "protocol2_dir",
        nargs="?",
        type=Path,
        default=Path(__file__).resolve().parents[1],
        help="Path to the 'Protocol 2' directory (defaults to parent of tools/)",
    )
    parser.add_argument(
        "--board",
        type=str,
        default="",
        help="Only process board targets matching this substring (case-insensitive)",
    )
    parser.add_argument(
        "--commit",
        action="store_true",
        help="Run 'git add' and 'git commit' after each QAR extraction",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Preview the version-sorted extraction plan without modifying files",
    )
    args = parser.parse_args()

    protocol2_root = args.protocol2_dir.resolve()
    if not protocol2_root.is_dir():
        parser.error(f"Not a directory: {protocol2_root}")

    repo_root = protocol2_root.parent
    targets = discover_board_targets(protocol2_root)

    if args.board:
        needle = args.board.lower()
        targets = [t for t in targets if needle in t[0].lower()]
        if not targets:
            parser.error(f"No board target matched --board {args.board!r}")

    for display_name, target_source_dir, qars in targets:
        print(f"\n=== {display_name} ({len(qars)} QARs) -> {target_source_dir.relative_to(protocol2_root)} ===")
        prev_comments = ""

        for qar in qars:
            ver_nums = version_sort_key(qar)[0]
            ver_label = f"v{'.'.join(map(str, ver_nums))}" if ver_nums != (0,) else qar.stem
            rel_qar = qar.relative_to(protocol2_root)
            print(f"  {ver_label:<10} | {rel_qar}")

            if args.dry_run:
                continue

            written = extract_archive_clean(qar, target_source_dir)
            print(f"    Extracted {written} files.")

            curr_comments = find_top_verilog_comments(target_source_dir)
            delta_notes = get_version_changelog(prev_comments, curr_comments)
            prev_comments = curr_comments

            if args.commit:
                msg = f"[{display_name}] {ver_label} ({qar.name})"
                if delta_notes:
                    msg += f"\n\n{delta_notes}"
                git_commit(repo_root, target_source_dir, msg)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())

