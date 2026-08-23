#!/usr/bin/env python3
"""Build compact mission replay assets from official NAIF SPICE kernels.

The Swift app does not ship CSPICE. This script samples geometric,
heliocentric ECLIPJ2000 states (position in AU and velocity in AU/day) into the
same compact format used by the original Voyager 1 replay. Runtime cubic
Hermite interpolation uses both values to preserve curved encounter paths.
"""

from __future__ import annotations

import argparse
import datetime as dt
import struct
from dataclasses import dataclass
from pathlib import Path

import spiceypy as spice


AU_KM = 149_597_870.7
DAY_SECONDS = 86_400.0

@dataclass(frozen=True)
class Mission:
    key: str
    spacecraft_name: str
    spacecraft_id: int
    magic: bytes
    output_name: str
    kernels: tuple[str, ...]
    coverage_kernel: str
    stop_utc: str


MISSIONS = {
    "voyager2": Mission(
        key="voyager2",
        spacecraft_name="Voyager 2",
        spacecraft_id=-32,
        magic=b"VGR2SPK1",
        output_name="Voyager2SPICE.bin",
        kernels=("vgr2.x2100.bsp", "Voyager_2.m05016u.merged.bsp"),
        coverage_kernel="Voyager_2.m05016u.merged.bsp",
        stop_utc="2035-01-01T00:00:00",
    ),
    "curiosity": Mission(
        key="curiosity",
        spacecraft_name="Mars Curiosity",
        spacecraft_id=-76,
        magic=b"MSLSPK01",
        output_name="MarsCuriositySPICE.bin",
        kernels=("msl_cruise.bsp",),
        coverage_kernel="msl_cruise.bsp",
        # JPL's EDL timeline places atmospheric entry at 05:10:45.7 UTC.
        stop_utc="2012-08-06T05:10:45",
    ),
    "cassini": Mission(
        key="cassini",
        spacecraft_name="Cassini-Huygens",
        spacecraft_id=-82,
        magic=b"CASSPK01",
        output_name="CassiniHuygensSPICE.bin",
        kernels=(
            "co_1997288_97318_launch_v1.bsp",
            "co_1997319_99311_i_cru_v1.bsp",
            "co_1999312_01066_o_cru_v1.bsp",
            "040909R_SCPSE_01066_04199.bsp",
            "180628RU_SCPSE_04183_17258.bsp",
        ),
        coverage_kernel="co_1997288_97318_launch_v1.bsp",
        # One second before the published start of Saturn atmospheric entry.
        stop_utc="2017-09-15T10:43:59",
    ),
}


def utc_unix_seconds(et: float) -> float:
    stamp = spice.et2utc(et, "ISOC", 6)
    parsed = dt.datetime.fromisoformat(stamp).replace(tzinfo=dt.timezone.utc)
    return parsed.timestamp()


def uniform_epochs(start_et: float, stop_et: float, step_seconds: float) -> list[float]:
    epochs: list[float] = []
    epoch = start_et
    while epoch < stop_et:
        epochs.append(epoch)
        epoch += step_seconds
    epochs.append(stop_et)
    return epochs


def spacecraft_epochs(mission: Mission, start_et: float, stop_et: float) -> list[float]:
    if mission.key == "voyager2":
        encounters = (
            ("1979-06-01T00:00:00", "1979-08-15T00:00:00"),
            ("1981-07-01T00:00:00", "1981-10-01T00:00:00"),
            ("1985-12-01T00:00:00", "1986-03-01T00:00:00"),
            ("1989-07-01T00:00:00", "1989-10-01T00:00:00"),
        )
        windows = tuple((spice.str2et(a), spice.str2et(b)) for a, b in encounters)
        result: list[float] = []
        epoch = start_et
        while epoch < stop_et:
            result.append(epoch)
            if any(a <= epoch <= b for a, b in windows):
                step = 3_600.0
            elif epoch < spice.str2et("1990-01-01T00:00:00"):
                step = 6 * 3_600.0
            else:
                step = 2 * DAY_SECONDS
            epoch += step
        result.append(stop_et)
        return result

    if mission.key == "curiosity":
        # Six-hour cruise states, one-hour approach states, and one-minute
        # states during the final six hours before atmospheric entry.
        result: list[float] = []
        approach = stop_et - 7 * DAY_SECONDS
        final_approach = stop_et - 6 * 3_600.0
        epoch = start_et
        while epoch < stop_et:
            result.append(epoch)
            step = (
                60.0
                if epoch >= final_approach
                else 3_600.0
                if epoch >= approach
                else 6 * 3_600.0
            )
            epoch += step
        result.append(stop_et)
        return result

    # Cassini's heliocentric cruise changes slowly, while one-hour samples
    # preserve the repeated, tightly curved Saturn-tour flybys.
    saturn_arrival = spice.str2et("2004-07-01T00:00:00")
    result = []
    epoch = start_et
    while epoch < stop_et:
        result.append(epoch)
        epoch += (6 * 3_600.0) if epoch < saturn_arrival else 3_600.0
    result.append(stop_et)
    return result


def write_pack(mission: Mission, kernel_dir: Path, output_dir: Path) -> Path:
    spice.kclear()
    spice.furnsh(str(kernel_dir / "naif0012.tls"))
    spice.furnsh(str(kernel_dir / "de440s.bsp"))
    for kernel in mission.kernels:
        spice.furnsh(str(kernel_dir / kernel))

    coverage = spice.spkcov(
        str(kernel_dir / mission.coverage_kernel), mission.spacecraft_id
    )
    start_et = float(coverage[0])
    stop_et = spice.str2et(mission.stop_utc)
    # Celestial states live in SolarSystemDE442.bin and are shared by live
    # mode and every replay. Keeping mission packs spacecraft-only prevents
    # two slightly different ephemerides from competing for the same body.
    objects = ((mission.spacecraft_name, mission.spacecraft_id),)
    output = output_dir / mission.output_name
    output.parent.mkdir(parents=True, exist_ok=True)

    with output.open("wb") as stream:
        stream.write(mission.magic)
        stream.write(struct.pack("<I", len(objects)))
        for name, target_id in objects:
            encoded_name = name.encode("utf-8")
            epochs = (
                spacecraft_epochs(mission, start_et, stop_et)
                if target_id == mission.spacecraft_id
                else uniform_epochs(
                    start_et,
                    stop_et,
                    6 * 3_600.0 if mission.key == "curiosity" else 2 * DAY_SECONDS,
                )
            )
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
    return output


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("kernel_dir", type=Path)
    parser.add_argument("output_dir", type=Path)
    parser.add_argument(
        "--mission",
        choices=tuple(MISSIONS) + ("all",),
        default="all",
    )
    args = parser.parse_args()
    selected = MISSIONS.values() if args.mission == "all" else (MISSIONS[args.mission],)
    for mission in selected:
        output = write_pack(mission, args.kernel_dir, args.output_dir)
        print(output)


if __name__ == "__main__":
    main()
