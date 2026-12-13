"""Command line interface for vb-patch."""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Callable, List, Optional, Tuple

from . import __version__
from .core import (
    MODES,
    Header,
    VbmetaError,
    disable,
    flag_names,
    parse_header,
    restore,
)

COMMANDS = ("patch", "info", "restore")


class CliError(Exception):
    """A user-facing error (printed without a traceback)."""


# --------------------------------------------------------------------- output

def _color_enabled(stream) -> bool:
    return stream.isatty() and "NO_COLOR" not in os.environ


def _paint(text: str, code: str, stream=None) -> str:
    stream = stream or sys.stdout
    if not _color_enabled(stream):
        return text
    return f"\033[{code}m{text}\033[0m"


def ok(msg: str) -> None:
    print(f"{_paint('[+]', '32')} {msg}")


def note(msg: str) -> None:
    print(f"{_paint('[*]', '36')} {msg}")


def warn(msg: str) -> None:
    print(f"{_paint('[!]', '33')} {msg}", file=sys.stderr)


def err(msg: str) -> None:
    print(f"{_paint('[x]', '31', sys.stderr)} {msg}", file=sys.stderr)


def print_header(path: Path, size: int, header: Header, label: str = "") -> None:
    state = ", ".join(flag_names(header.flags)) or "none (verity & verification ON)"
    print(f"{_paint(path.name, '1')}{(' ' + label) if label else ''}")
    print(f"  size            : {size} bytes")
    print(f"  libavb version  : {header.libavb}")
    print(f"  algorithm       : {header.algorithm}")
    print(f"  release string  : {header.release or '(none)'}")
    print(f"  rollback index  : {header.rollback_index}")
    print(f"  flags           : 0x{header.flags:08x}  [{state}]")


# -------------------------------------------------------------------- helpers

def _load(path: Path) -> Tuple[bytes, Header]:
    if not path.is_file():
        raise CliError(f"file not found: {path}")
    data = path.read_bytes()
    return data, parse_header(data)


def _write_atomic(path: Path, data: bytes) -> None:
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def _resolve_output(args: argparse.Namespace, src: Path, suffix: str) -> Path:
    if args.in_place:
        backup = src.with_name(src.name + ".bak")
        if backup.exists():
            note(f"backup already exists, keeping it: {backup}")
        else:
            shutil.copy2(src, backup)
            note(f"original backed up to {backup}")
        return src
    return args.output or src.with_name(f"{src.stem}{suffix}{src.suffix}")


def _fastboot_flash(img: Path, partition: str, assume_yes: bool) -> int:
    fastboot = shutil.which("fastboot")
    if not fastboot:
        raise CliError(
            "fastboot not found in PATH. Install it (Termux: pkg install "
            "android-tools / Debian-Ubuntu: sudo apt install fastboot) or "
            "run the printed command yourself."
        )

    try:
        out = subprocess.run(
            [fastboot, "devices"], capture_output=True, text=True, timeout=15
        ).stdout.strip()
    except (subprocess.TimeoutExpired, OSError):
        out = ""
    if not out:
        warn("no device seen by `fastboot devices` - is it in bootloader mode?")

    if not assume_yes:
        if not sys.stdin.isatty():
            raise CliError("refusing to flash without a terminal; pass --yes")
        answer = input(f"Flash {img.name} to '{partition}'? [y/N] ").strip().lower()
        if answer not in ("y", "yes"):
            note("aborted, nothing flashed")
            return 1

    cmd = [fastboot, "flash", partition, str(img)]
    note("running: " + " ".join(cmd))
    return subprocess.call(cmd)


# ------------------------------------------------------------------- commands

def cmd_info(args: argparse.Namespace) -> int:
    data, header = _load(args.image)
    print_header(args.image, len(data), header)
    return 0


def _transform(
    args: argparse.Namespace,
    fn: Callable[[bytes, str], bytes],
    suffix: str,
    done: str,
) -> Tuple[int, Optional[Path]]:
    data, before = _load(args.image)
    print_header(args.image, len(data), before, "(before)")

    out = _resolve_output(args, args.image, suffix)
    result = fn(data, args.mode)
    _write_atomic(out, result)

    after = parse_header(result)
    print()
    print_header(out, len(result), after, "(after)")
    print()
    ok(f"{done}: {out}")
    if after.flags == before.flags:
        note("flags were already in the requested state - nothing changed")
    return 0, out


def cmd_patch(args: argparse.Namespace) -> int:
    rc, out = _transform(args, disable, "_patched", "patched image written")
    assert out is not None
    if args.flash:
        print()
        return _fastboot_flash(out, args.partition, args.yes)
    note(f"flash it with:  fastboot flash {args.partition} {out}")
    return rc


def cmd_restore(args: argparse.Namespace) -> int:
    rc, _ = _transform(args, restore, "_restored", "restored image written")
    return rc


# --------------------------------------------------------------------- parser

def _add_output_options(p: argparse.ArgumentParser) -> None:
    group = p.add_mutually_exclusive_group()
    group.add_argument("-o", "--output", type=Path, metavar="FILE",
                       help="where to write the result")
    group.add_argument("-i", "--in-place", action="store_true",
                       help="overwrite the input (a .bak copy is kept)")
    p.add_argument("-m", "--mode", choices=sorted(MODES), default="both",
                   help="which protection to touch (default: both)")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="vb-patch",
        description="Disable dm-verity and AVB verification in a vbmeta image.",
        epilog="Requires an unlocked bootloader. Flash at your own risk.",
    )
    parser.add_argument("-V", "--version", action="version",
                        version=f"vb-patch {__version__}")
    sub = parser.add_subparsers(dest="command", metavar="<command>")
    sub.required = True

    p_patch = sub.add_parser("patch", help="disable verity/verification",
                             description="Patch a vbmeta image so verity and/or "
                                         "verification are disabled.")
    p_patch.add_argument("image", type=Path, help="vbmeta image to patch")
    _add_output_options(p_patch)
    p_patch.add_argument("-f", "--flash", action="store_true",
                         help="flash the patched image with fastboot afterwards")
    p_patch.add_argument("-p", "--partition", default="vbmeta",
                         help="partition to flash (default: vbmeta)")
    p_patch.add_argument("-y", "--yes", action="store_true",
                         help="don't ask for confirmation before flashing")
    p_patch.set_defaults(func=cmd_patch)

    p_info = sub.add_parser("info", help="show vbmeta header information")
    p_info.add_argument("image", type=Path, help="vbmeta image to inspect")
    p_info.set_defaults(func=cmd_info)

    p_restore = sub.add_parser("restore", help="clear the flags again",
                               description="Clear the disable flags, re-enabling "
                                           "verity and/or verification.")
    p_restore.add_argument("image", type=Path, help="vbmeta image to restore")
    _add_output_options(p_restore)
    p_restore.set_defaults(func=cmd_restore)

    return parser


def main(argv: Optional[List[str]] = None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)

    # Shorthand: `vb-patch vbmeta.img` == `vb-patch patch vbmeta.img`
    if argv and not argv[0].startswith("-") and argv[0] not in COMMANDS:
        argv.insert(0, "patch")

    parser = build_parser()
    args = parser.parse_args(argv)

    try:
        return args.func(args)
    except (VbmetaError, CliError) as exc:
        err(str(exc))
        return 1
    except OSError as exc:
        err(f"{exc.__class__.__name__}: {exc}")
        return 1
    except KeyboardInterrupt:
        print()
        return 130


if __name__ == "__main__":
    sys.exit(main())
