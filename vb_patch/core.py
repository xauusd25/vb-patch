"""Core logic: parse and patch the AVB (vbmeta) header.

The vbmeta header is 256 bytes, big-endian. The part we care about:

    offset   0  magic "AVB0"
    offset   4  required libavb version (major, minor)   2 x uint32
    offset  12  authentication block size                uint64
    offset  20  auxiliary block size                     uint64
    offset  28  algorithm type                           uint32
    offset 112  rollback index                           uint64
    offset 120  flags                                    uint32   <-- patched
    offset 128  release string                           char[48]

Flag bits:
    0x1  HASHTREE_DISABLED      (dm-verity off)
    0x2  VERIFICATION_DISABLED  (verification off)
"""

from __future__ import annotations

import struct
from dataclasses import dataclass
from typing import List

MAGIC = b"AVB0"
HEADER_SIZE = 256
FLAGS_OFFSET = 120
RELEASE_OFFSET = 128
RELEASE_SIZE = 48

HASHTREE_DISABLED = 0x1
VERIFICATION_DISABLED = 0x2

MODES = {
    "both": HASHTREE_DISABLED | VERIFICATION_DISABLED,
    "verity": HASHTREE_DISABLED,
    "verification": VERIFICATION_DISABLED,
}

ALGORITHMS = {
    0: "NONE",
    1: "SHA256_RSA2048",
    2: "SHA256_RSA4096",
    3: "SHA256_RSA8192",
    4: "SHA512_RSA2048",
    5: "SHA512_RSA4096",
    6: "SHA512_RSA8192",
}


class VbmetaError(ValueError):
    """Raised when the input is not a usable vbmeta image."""


@dataclass(frozen=True)
class Header:
    libavb_major: int
    libavb_minor: int
    auth_block_size: int
    aux_block_size: int
    algorithm: str
    rollback_index: int
    flags: int
    release: str

    @property
    def libavb(self) -> str:
        return f"{self.libavb_major}.{self.libavb_minor}"

    @property
    def verity_disabled(self) -> bool:
        return bool(self.flags & HASHTREE_DISABLED)

    @property
    def verification_disabled(self) -> bool:
        return bool(self.flags & VERIFICATION_DISABLED)


def flag_names(flags: int) -> List[str]:
    names = []
    if flags & HASHTREE_DISABLED:
        names.append("HASHTREE_DISABLED")
    if flags & VERIFICATION_DISABLED:
        names.append("VERIFICATION_DISABLED")
    return names


def parse_header(data: bytes) -> Header:
    """Parse and validate a vbmeta header. Raises VbmetaError on bad input."""
    if len(data) < HEADER_SIZE:
        raise VbmetaError("file is too small to be a vbmeta image")
    if data[:4] != MAGIC:
        raise VbmetaError(
            "no 'AVB0' magic at offset 0 - this is not a vbmeta image "
            "(boot/vendor_boot images carry a vbmeta *footer*, which is not "
            "what the bootloader reads flags from)"
        )

    major, minor, auth_size, aux_size, algo = struct.unpack_from(">IIQQI", data, 4)
    rollback = struct.unpack_from(">Q", data, 112)[0]
    flags = struct.unpack_from(">I", data, FLAGS_OFFSET)[0]
    release = (
        data[RELEASE_OFFSET:RELEASE_OFFSET + RELEASE_SIZE]
        .split(b"\0", 1)[0]
        .decode("ascii", errors="replace")
    )

    if HEADER_SIZE + auth_size + aux_size > len(data):
        raise VbmetaError(
            "image looks truncated (header says it should be at least "
            f"{HEADER_SIZE + auth_size + aux_size} bytes, file is {len(data)})"
        )

    return Header(
        libavb_major=major,
        libavb_minor=minor,
        auth_block_size=auth_size,
        aux_block_size=aux_size,
        algorithm=ALGORITHMS.get(algo, f"UNKNOWN({algo})"),
        rollback_index=rollback,
        flags=flags,
        release=release,
    )


def set_flags(data: bytes, flags: int) -> bytes:
    """Return a copy of `data` with the header flags replaced."""
    buf = bytearray(data)
    struct.pack_into(">I", buf, FLAGS_OFFSET, flags & 0xFFFFFFFF)
    return bytes(buf)


def disable(data: bytes, mode: str = "both") -> bytes:
    """Set the flag bits for `mode` (both / verity / verification)."""
    header = parse_header(data)
    return set_flags(data, header.flags | MODES[mode])


def restore(data: bytes, mode: str = "both") -> bytes:
    """Clear the flag bits for `mode`, re-enabling that protection."""
    header = parse_header(data)
    return set_flags(data, header.flags & ~MODES[mode])
