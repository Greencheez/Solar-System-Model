#!/usr/bin/env python3
"""Remove duplicated celestial records from legacy mission replay packs.

The shared DE442 pack now supplies every replay's celestial timeline, so a
mission asset contains only its spacecraft record and trajectory samples.
"""

from __future__ import annotations

import argparse
import struct
from pathlib import Path


RECORD_SIZE = 7 * 8


def strip(path: Path) -> None:
    data = path.read_bytes()
    if len(data) < 12:
        raise ValueError(f"Invalid pack: {path}")
    magic = data[:8]
    body_count = struct.unpack_from("<I", data, 8)[0]
    if body_count == 1:
        return
    offset = 12
    name_length = struct.unpack_from("<H", data, offset)[0]
    header_size = 2 + name_length + 4 + 4
    sample_count = struct.unpack_from("<I", data, offset + 2 + name_length + 4)[0]
    end = offset + header_size + sample_count * RECORD_SIZE
    if end > len(data):
        raise ValueError(f"Truncated pack: {path}")
    path.write_bytes(magic + struct.pack("<I", 1) + data[offset:end])


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("packs", type=Path, nargs="+")
    args = parser.parse_args()
    for pack in args.packs:
        strip(pack)
        print(pack)


if __name__ == "__main__":
    main()
