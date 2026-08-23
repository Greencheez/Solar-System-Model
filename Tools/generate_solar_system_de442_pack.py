#!/usr/bin/env python3
"""Generate the shared 1950-2650 offline solar-system ephemeris.

The source kernel is JPL DE442.  Samples contain UTC Unix time plus geometric
ECLIPJ2000 position and velocity, allowing the app to use cubic Hermite
interpolation without needing CSPICE or a network connection at runtime.
"""

from __future__ import annotations

import argparse
import datetime as dt
import struct
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import spiceypy as spice


AU_KM = 149_597_870.7
DAY_SECONDS = 86_400.0
MAGIC = b"SSDE4421"
START = dt.datetime(1950, 1, 1, tzinfo=dt.timezone.utc)
STOP = dt.datetime(2650, 1, 24, tzinfo=dt.timezone.utc)


@dataclass(frozen=True)
class Body:
    name: str
    target: int
    center: int
    step_hours: int


# DE442 directly supplies planet centres for the inner planets, the Earth and
# Moon, and system barycentres for Mars through Neptune. Those barycentres are
# the authoritative long-span DE442 states; specialised satellite models in
# the app provide planet-relative moon motion without requiring multi-GB SPKs.
BODIES = (
    Body("Sun", 10, 10, 24 * 365),
    Body("Mercury", 199, 10, 24),
    Body("Venus", 299, 10, 48),
    Body("Earth", 399, 10, 48),
    Body("Moon", 301, 399, 6),
    Body("Mars", 4, 10, 72),
    Body("Jupiter", 5, 10, 240),
    Body("Saturn", 6, 10, 480),
    Body("Uranus", 7, 10, 1_200),
    Body("Neptune", 8, 10, 2_400),
)


def epochs(step_hours: int) -> np.ndarray:
    start = START.timestamp()
    stop = STOP.timestamp()
    step = step_hours * 3_600.0
    result = np.arange(start, stop, step, dtype=np.float64)
    if result.size == 0 or result[-1] != stop:
        result = np.append(result, stop)
    return result


def utc_strings(unix_seconds: np.ndarray) -> list[str]:
    return [
        dt.datetime.fromtimestamp(float(value), tz=dt.timezone.utc).strftime(
            "%Y-%m-%dT%H:%M:%S.%f"
        )
        for value in unix_seconds
    ]


def write_body(stream, body: Body, chunk_size: int = 32_768) -> None:
    body_epochs = epochs(body.step_hours)
    encoded_name = body.name.encode("utf-8")
    stream.write(struct.pack("<H", len(encoded_name)))
    stream.write(encoded_name)
    stream.write(struct.pack("<iiI", body.target, body.center, len(body_epochs)))

    for start in range(0, len(body_epochs), chunk_size):
        unix_chunk = body_epochs[start : start + chunk_size]
        et = spice.str2et(utc_strings(unix_chunk))
        if body.target == body.center:
            states = np.zeros((len(unix_chunk), 6), dtype=np.float64)
        else:
            states, _ = spice.spkezr(
                str(body.target), et, "ECLIPJ2000", "NONE", str(body.center)
            )
        records = np.empty((len(unix_chunk), 7), dtype="<f8")
        records[:, 0] = unix_chunk
        records[:, 1:4] = states[:, 0:3] / AU_KM
        records[:, 4:7] = states[:, 3:6] * DAY_SECONDS / AU_KM
        stream.write(records.tobytes(order="C"))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("de442", type=Path)
    parser.add_argument("leapseconds", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    spice.furnsh(str(args.leapseconds))
    spice.furnsh(str(args.de442))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    try:
        with args.output.open("wb") as stream:
            stream.write(MAGIC)
            stream.write(struct.pack("<I", len(BODIES)))
            for body in BODIES:
                print(f"Sampling {body.name} every {body.step_hours} h", flush=True)
                write_body(stream, body)
    finally:
        spice.kclear()
    print(args.output)


if __name__ == "__main__":
    main()
