#!/usr/bin/env python3
"""Generate standalone root shell scripts and SHA256SUMS from src/unix/."""

from __future__ import annotations

import argparse
import hashlib
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC_UNIX = ROOT / "src" / "unix"

INSTALL_TARGETS = (
    ("install.sh", "auto", "Unified installer for Claude Code, Codex CLI, OpenCode, and IDE tools."),
    ("install_claude.sh", "claude", "Configure Claude Code to use the NormaHub gateway."),
    ("install_codex.sh", "codex", "Configure OpenAI Codex CLI to use the NormaHub gateway."),
    ("install_opencode.sh", "opencode", "Configure OpenCode to use the NormaHub gateway."),
    ("install_continue.sh", "continue", "Configure Continue (~/.continue/config.yaml) for NormaHub."),
    ("install_roo.sh", "roo", "Write a Roo Code import profile for the NormaHub gateway."),
    ("install_cline.sh", "cline", "Configure Cline OpenAI-compatible provider for NormaHub."),
    ("install_cursor.sh", "cursor", "Write a Cursor reference setup manifest for NormaHub."),
)

DOCTOR_TARGETS = (
    "doctor.sh",
    "check_normahub.sh",
)

CHECKSUM_FILES = (
    "install.sh",
    "install_claude.sh",
    "install_codex.sh",
    "install_opencode.sh",
    "install_continue.sh",
    "install_roo.sh",
    "install_cline.sh",
    "install_cursor.sh",
    "doctor.sh",
    "check_normahub.sh",
    "install.ps1",
    "doctor.ps1",
    "install_claude.bat",
    "install_codex.bat",
    "install_opencode.bat",
    "install_continue.bat",
    "install_roo.bat",
    "install_cline.bat",
    "install_cursor.bat",
    "check_normahub.bat",
)

CONFIGURE_PLACEHOLDER = "# __CONFIGURE_PY_PLACEHOLDER__\n"


def render_installer(
    script_name: str,
    default_tool: str,
    description: str,
    common_sh: str,
    configure_py: str,
) -> str:
    if CONFIGURE_PLACEHOLDER not in common_sh:
        raise RuntimeError("Missing configure.py placeholder in src/unix/common.sh")
    header = (
        "#!/usr/bin/env sh\n"
        f"# {description}\n"
        "# GENERATED FILE — edit src/unix/common.sh or src/unix/configure.py, "
        "then run python3 scripts/build.py.\n"
        "set -eu\n"
        f'INSTALL_SCRIPT_NAME="{script_name}"\n'
        f'DEFAULT_TOOL="{default_tool}"\n\n'
    )
    body = common_sh.replace(CONFIGURE_PLACEHOLDER, configure_py.rstrip("\n") + "\n", 1)
    return header + body.rstrip("\n") + "\n"


def render_doctor(doctor_sh: str) -> str:
    note = (
        "# GENERATED FILE — edit src/unix/doctor.sh, then run python3 scripts/build.py.\n"
    )
    first_nl = doctor_sh.find("\n")
    if first_nl == -1:
        return doctor_sh + "\n" + note
    return doctor_sh[: first_nl + 1] + note + doctor_sh[first_nl + 1 :].rstrip("\n") + "\n"


def compute_sha256sums() -> str:
    lines: list[str] = []
    for name in CHECKSUM_FILES:
        path = ROOT / name
        if not path.is_file():
            raise RuntimeError(f"Expected distribution file missing for SHA256SUMS: {name}")
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        lines.append(f"{digest}  {name}")
    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Build standalone NormaHub installer scripts.")
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify generated scripts and SHA256SUMS are up to date without writing.",
    )
    args = parser.parse_args()

    common_sh = (SRC_UNIX / "common.sh").read_bytes().decode("utf-8")
    configure_py = (SRC_UNIX / "configure.py").read_bytes().decode("utf-8")
    doctor_sh = (SRC_UNIX / "doctor.sh").read_bytes().decode("utf-8")

    expected: dict[Path, tuple[str, int]] = {}
    for filename, tool, desc in INSTALL_TARGETS:
        expected[ROOT / filename] = (
            render_installer(filename, tool, desc, common_sh, configure_py),
            0o755,
        )
    for filename in DOCTOR_TARGETS:
        expected[ROOT / filename] = (render_doctor(doctor_sh), 0o755)

    drifted: list[str] = []
    if not args.check:
        for path, (content, mode) in expected.items():
            path.write_bytes(content.encode("utf-8"))
            if os.name != "nt":
                os.chmod(path, mode)
        for bat_name in CHECKSUM_FILES:
            if bat_name.endswith(".bat"):
                bat_path = ROOT / bat_name
                raw_bat = bat_path.read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
                bat_path.write_bytes(raw_bat)
        sums = compute_sha256sums()
        sums_path = ROOT / "SHA256SUMS"
        sums_path.write_bytes(sums.encode("utf-8"))
        if os.name != "nt":
            os.chmod(sums_path, 0o644)
        print(f"Generated {len(expected)} standalone shell script(s) and SHA256SUMS.")
        return 0

    for path, (content, mode) in expected.items():
        if not path.exists() or path.read_bytes().decode("utf-8") != content:
            drifted.append(path.name)
        elif os.name != "nt" and (path.stat().st_mode & 0o777) != mode:
            drifted.append(f"{path.name} (mode)")

    sums = compute_sha256sums()
    sums_path = ROOT / "SHA256SUMS"
    if not sums_path.exists() or sums_path.read_bytes().decode("utf-8") != sums:
        drifted.append("SHA256SUMS")

    if drifted:
        print(
            "Out-of-date generated artifact(s): " + ", ".join(drifted) +
            ". Run python3 scripts/build.py.",
            file=sys.stderr,
        )
        return 1
    print("All generated scripts and SHA256SUMS are up to date.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
