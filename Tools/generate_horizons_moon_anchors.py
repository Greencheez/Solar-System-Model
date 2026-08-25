#!/usr/bin/env python3
"""Fetch one reusable J2000 osculating-state anchor for modelled moons."""

from __future__ import annotations

import argparse
import csv
import io
import json
import struct
import time
import urllib.parse
import urllib.request
from pathlib import Path


MAGIC = b"SSMOON01"
START_UNIX = 946_684_800.0
MOONS = (
    ("Phobos", 401, 499), ("Deimos", 402, 499),
    ("Io", 501, 599), ("Europa", 502, 599), ("Ganymede", 503, 599),
    ("Callisto", 504, 599), ("Amalthea", 505, 599), ("Himalia", 506, 599),
    ("Elara", 507, 599), ("Thebe", 514, 599),
    ("Metis", 516, 599), ("Adrastea", 515, 599),
    ("Mimas", 601, 699), ("Enceladus", 602, 699), ("Tethys", 603, 699),
    ("Dione", 604, 699), ("Rhea", 605, 699), ("Titan", 606, 699),
    ("Hyperion", 607, 699), ("Iapetus", 608, 699), ("Phoebe", 609, 699),
    ("Janus", 610, 699),
    ("Ariel", 701, 799), ("Umbriel", 702, 799), ("Titania", 703, 799),
    ("Oberon", 704, 799), ("Miranda", 705, 799), ("Cressida", 709, 799),
    ("Desdemona", 710, 799), ("Juliet", 711, 799), ("Portia", 712, 799),
    ("Puck", 715, 799),
    ("Triton", 801, 899), ("Nereid", 802, 899), ("Naiad", 803, 899),
    ("Thalassa", 804, 899), ("Despina", 805, 899), ("Galatea", 806, 899),
    ("Larissa", 807, 899), ("Proteus", 808, 899), ("Halimede", 809, 899),
    ("Hippocamp", 814, 899),
)


def fetch(name: str, target: int, center: int) -> list[tuple[float, ...]]:
    parameters = {
        "format": "json", "COMMAND": f"'{target}'", "OBJ_DATA": "'NO'",
        "MAKE_EPHEM": "'YES'", "EPHEM_TYPE": "'VECTORS'",
        "CENTER": f"'500@{center}'", "START_TIME": "'2000-01-01 00:00'",
        "STOP_TIME": "'2000-01-02 00:00'", "STEP_SIZE": "'1 d'",
        "OUT_UNITS": "'AU-D'", "REF_PLANE": "'ECLIPTIC'",
        "REF_SYSTEM": "'ICRF'", "VEC_TABLE": "'3'", "CSV_FORMAT": "'YES'",
        "VEC_CORR": "'NONE'", "TIME_TYPE": "'UT'",
    }
    url = "https://ssd.jpl.nasa.gov/api/horizons.api?" + urllib.parse.urlencode(parameters)
    with urllib.request.urlopen(url, timeout=60) as response:
        payload = json.load(response)
    result = payload.get("result", "")
    if "$$SOE" not in result or "$$EOE" not in result:
        raise RuntimeError(f"Horizons returned no vectors for {name}: {payload.get('error', '')}")
    block = result.split("$$SOE", 1)[1].split("$$EOE", 1)[0]
    rows = []
    for columns in csv.reader(io.StringIO(block)):
        if len(columns) < 8:
            continue
        try:
            rows.append(tuple(float(value.strip()) for value in columns[2:8]))
        except ValueError:
            continue
    if len(rows) != 2:
        raise RuntimeError(f"Expected two Horizons vectors for {name}, got {len(rows)}")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    records = []
    for index, moon in enumerate(MOONS):
        name, target, center = moon
        print(f"Fetching {name}", flush=True)
        records.append((moon, fetch(*moon)))
        if index + 1 < len(MOONS):
            time.sleep(0.2)

    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("wb") as stream:
        stream.write(MAGIC)
        stream.write(struct.pack("<I", len(records)))
        for ((name, target, center), states) in records:
            encoded = name.encode("utf-8")
            stream.write(struct.pack("<H", len(encoded)))
            stream.write(encoded)
            stream.write(struct.pack("<iiI", target, center, 2))
            for index, state in enumerate(states):
                stream.write(struct.pack("<7d", START_UNIX + index * 86_400.0, *state))
    print(args.output)


if __name__ == "__main__":
    main()
