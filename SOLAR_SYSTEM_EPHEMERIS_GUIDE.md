# Offline Solar-System Ephemeris

The live Solar System and every mission replay use one date-driven ephemeris
pipeline. Runtime playback does not need JPL Horizons, CSPICE, or a network
connection.

## Authoritative long-span data

`SolarSystemDE442.bin` is generated from the official JPL DE442 SPK and the
NAIF leap-second kernel. Its app-facing UTC coverage is 1950-01-01 through
2650-01-24. Every record stores geometric ECLIPJ2000 position and velocity;
the app evaluates arbitrary dates with cubic Hermite interpolation.

Sampling intervals reflect the curvature and speed of each orbit:

| Body | Interval |
|---|---:|
| Moon, Earth-relative | 6 hours |
| Mercury | 1 day |
| Venus and Earth | 2 days |
| Mars-system barycentre | 3 days |
| Jupiter-system barycentre | 10 days |
| Saturn-system barycentre | 20 days |
| Uranus-system barycentre | 50 days |
| Neptune-system barycentre | 100 days |

These intervals are not periodic corrections or new measurements. Each sample
is an independently evaluated state from DE442's fitted numerical integration.
Stored velocity makes the interpolant follow the local curved trajectory and
its rate, rather than connecting positions with straight lines.

DE442 contains the inner planet centres, Earth, and the Moon directly. For
Mars through Neptune it contains the system barycentres, which the app uses for
the authoritative 700-year heliocentric trajectory. This is recorded in
`Tools/SolarSystemDE442.sources.json` rather than concealed as planet-centre
precision.

## Other moons

Shipping every planetary satellite SPK would add multiple gigabytes. The app
instead stores a reusable JPL Horizons osculating state at J2000 for each
modelled moon in `MoonOrbitAnchors.bin`. It propagates that state with a
two-body ellipse plus the parent planet's dominant J2 nodal and apsidal
precession. This preserves measured phase, eccentricity, orientation,
direction, and mean motion while remaining lightweight. It does not claim to
reproduce every resonance, close interaction, or chaotic irregular-moon
perturbation over seven centuries. Earth's Moon remains a direct DE442 body.

## Runtime and fallback rules

- Dates inside 1950-2650 use the bundled DE442 states directly.
- Dates outside that range use a boundary-anchored osculating extrapolation;
  this is a fallback, not DE442-equivalent accuracy.
- The old Horizons JSON cache remains readable for migration and emergency
  fallback but is not refreshed when the bundled pack is available.
- Mission packs are spacecraft-only. Replays use the same celestial provider
  as live mode, eliminating conflicting planet timelines.
- Orbit guides are reconstructed from the same date/state used to place each
  body, include that exact position, and use the DE442 trajectory-ring style.
  Stale existing rings are refreshed at most one per 0.25 real seconds so high
  warp cannot turn simultaneous geometry rebuilds into a pulsating frame load.
- The renderer advances simulation time from monotonic system uptime and
  coalesces HUD delivery to the newest value, so a delayed movement/render
  frame cannot discard high-warp elapsed time.

## Reproduction and verification

Generate the pack with:

```sh
python -m pip install -r Tools/requirements-ephemeris.txt
python Tools/generate_solar_system_de442_pack.py \
  de442.bsp naif0012.tls "Solar System Model/SolarSystemDE442.bin"
```

Generate the compact moon anchors with:

```sh
python Tools/generate_horizons_moon_anchors.py \
  "Solar System Model/MoonOrbitAnchors.bin"
```

Source URLs and coverage are recorded beside the generators in `Tools/*.sources.json`.
Regression tests compare a bundled J2000 Earth state with a direct DE442 query,
check exact coverage, verify mission packs are spacecraft-only, and confirm
replays use the shared historical Moon track.
