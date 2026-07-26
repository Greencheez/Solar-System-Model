#!/usr/bin/env python3
"""Generate the bundled Voyager 1 replay pack from official NAIF SPICE kernels.

Required kernels:
  - Voyager_1.a54206u_V0.2_merged.bsp
  - vgr1.x2100.bsp
  - de440s.bsp
  - naif0012.tls

The resulting binary is deliberately simple so the Swift app can read the
SPICE-derived states without shipping CSPICE or requiring network access.
Every state is heliocentric, geometric, and expressed in ECLIPJ2000.
"""

from __future__ import annotations

import argparse
import datetime as dt
import struct
from pathlib import Path

import spiceypy as spice


AU_KM = 149_597_870.7
DAY_SECONDS = 86_400.0
MAGIC = b"VGR1SPK1"

OBJECTS = (
    ("Voyager 1", -31),
    ("Mercury", 199),
    ("Venus", 299),
    ("Earth", 399),
    ("Moon", 301),
    ("Mars", 4),
    ("Jupiter", 5),
    ("Saturn", 6),
    ("Uranus", 7),
    ("Neptune", 8),
)


def utc_unix_seconds(et: float) -> float:
    stamp = spice.et2utc(et, "ISOC", 6)
    parsed = dt.datetime.fromisoformat(stamp).replace(tzinfo=dt.timezone.utc)
    return parsed.timestamp()


def sample_epochs(start_et: float, stop_et: float, target_id: int) -> list[float]:
    # Six-hour states preserve the early cruise geometry. Two-day states are
    # sufficient after the encounters because runtime cubic Hermite
    # interpolation also uses SPICE velocity vectors. The encounter windows
    # use one-hour states so the rapidly changing acceleration near closest
    # approach remains accurate at arbitrary replay times.
    if target_id == -31:
        dense_stop = min(spice.str2et("1981-01-01T00:00:00"), stop_et)
        encounter_windows = (
            (
                spice.str2et("1979-02-01T00:00:00"),
                spice.str2et("1979-04-01T00:00:00"),
            ),
            (
                spice.str2et("1980-10-01T00:00:00"),
                spice.str2et("1980-12-01T00:00:00"),
            ),
        )
        dense = []
        epoch = start_et
        while epoch < dense_stop:
            dense.append(epoch)
            is_encounter = any(
                window_start <= epoch <= window_stop
                for window_start, window_stop in encounter_windows
            )
            epoch += (1 if is_encounter else 6) * 3_600.0
        epoch = dense_stop
        while epoch < stop_et:
            dense.append(epoch)
            epoch += 2 * DAY_SECONDS
        dense.append(stop_et)
        return dense

    epochs = []
    epoch = start_et
    while epoch < stop_et:
        epochs.append(epoch)
        epoch += 2 * DAY_SECONDS
    epochs.append(stop_et)
    return epochs


def write_pack(kernel_dir: Path, output: Path) -> None:
    spice.furnsh(str(kernel_dir / "naif0012.tls"))
    # Later-loaded segments have priority. The merged kernel supplies the
    # reconstructed launch and encounter phases; DE440s supplies the latest
    # generic planet ephemeris without replacing the spacecraft target.
    spice.furnsh(str(kernel_dir / "vgr1.x2100.bsp"))
    spice.furnsh(str(kernel_dir / "Voyager_1.a54206u_V0.2_merged.bsp"))
    spice.furnsh(str(kernel_dir / "de440s.bsp"))

    coverage = spice.spkcov(
        str(kernel_dir / "Voyager_1.a54206u_V0.2_merged.bsp"), -31
    )
    start_et = float(coverage[0])
    stop_et = spice.str2et("2035-01-01T00:00:00")

    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("wb") as stream:
        stream.write(MAGIC)
        stream.write(struct.pack("<I", len(OBJECTS)))

        for name, target_id in OBJECTS:
            encoded_name = name.encode("utf-8")
            epochs = sample_epochs(start_et, stop_et, target_id)
            stream.write(struct.pack("<H", len(encoded_name)))
            stream.write(encoded_name)
            stream.write(struct.pack("<iI", target_id, len(epochs)))

            for et in epochs:
                state_km, _ = spice.spkezr(
                    str(target_id), et, "ECLIPJ2000", "NONE", "10"
                )
                values = (
                    utc_unix_seconds(et),
                    state_km[0] / AU_KM,
                    state_km[1] / AU_KM,
                    state_km[2] / AU_KM,
                    state_km[3] * DAY_SECONDS / AU_KM,
                    state_km[4] * DAY_SECONDS / AU_KM,
                    state_km[5] * DAY_SECONDS / AU_KM,
                )
                stream.write(struct.pack("<7d", *values))

    spice.kclear()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("kernel_dir", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    write_pack(args.kernel_dir, args.output)


if __name__ == "__main__":
    main()
