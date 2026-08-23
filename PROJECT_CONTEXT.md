# Solar System Model — Project Context

## Purpose

Solar System Model is a macOS SwiftUI and SceneKit application for navigating
date-accurate celestial systems at astronomical scale. Accuracy comes from
bundled authoritative ephemerides where available; visual enlargement is used
only where true-scale objects would be impractical to see or select.

The source code is authoritative. This document records the architecture,
product rules, data provenance, and verification expectations that should be
preserved by future work.

## Project and Repository

- Xcode project: `Solar System Model.xcodeproj`
- Main scene/UI implementation: `Solar System Model/ContentView.swift`
- Solar ephemeris implementation: `Solar System Model/HorizonsEphemeris.swift`
- Mission replay implementation: `Solar System Model/VoyagerSPICEEphemeris.swift`
- Unit tests: `Solar System ModelTests/Solar_System_ModelTests.swift`
- GitHub: `https://github.com/Greencheez/Solar-System-Model`
- Current platform: macOS, using SwiftUI and SceneKit
- Simulation distance scale: one SceneKit unit equals one astronomical unit

## Current Interface

The simulation uses three compact, independently collapsible black panels:

- Top toolbar: system selector, mode title, speed, UTC time, slower/faster,
  pause/resume, and reset.
- Left panel: lock-on objects and modifiers, including moon trails and
  lightspeed movement.
- Right panel: mission replays, sorted alphabetically.

Mode and system transitions show a loading overlay until the replacement scene
has rendered its first frame. Missions are additive: entering a replay retains
the complete normal Solar System, moons, trajectory guides, labels, asteroid
belts, and controls, then adds the selected spacecraft and its progressive
trail.

## Time and Navigation

- Live mode begins at the current UTC date. Mission modes begin at their first
  bundled spacecraft sample and stop at their final sample.
- Time acceleration ranges from 1x to 1,000,000,000x when unlocked and is
  capped at 100,000x while locked. Locking while above that value lowers it.
- Pause freezes simulation time without disabling camera input.
- The renderer owns simulation time and advances it from monotonic system
  uptime. Delayed frames therefore cannot lose high-warp elapsed time.
- HUD clock delivery is latest-value coalesced, and its UTC formatter is
  cached, preventing a backlog of stale SwiftUI updates during movement.
- Normal camera translation is based on real elapsed time. Its displayed speed
  is divided by time warp because the HUD reports distance per simulated
  second.
- Lightspeed mode commands 299,792.458 km/s per simulated second, so real-time
  translation increases with the warp factor while the HUD continues to show
  light speed.
- Adaptive movement speed is proportional to distance from the nearest
  rendered surface. Detailed streamed asteroids participate in this distance.
- The Solar System movement boundary is 500 AU. Alpha Centauri has a 30,000 AU
  navigation boundary for its wide stellar architecture.
- Fresh live and replay scenes spawn with the camera facing Earth.

## Lock-On and Labels

- Lock-on is selected from the left panel. The active target label is red and
  every other label is reconciled to white on each rendered frame.
- Initial lock distance is ten times the target's rendered radius. The camera
  near plane also scales down for tiny targets.
- A locked camera stores a target-relative offset. Keyboard, scroll, and drag
  input change only this offset; the renderer alone combines it with the
  current target position. This prevents high-warp probes or planets from
  mixing positions from two timing loops.
- Labels use billboarded text and are positioned in camera-up space just above
  the rendered surface. Their attachment clearance does not grow with camera
  distance.
- Planet and probe labels share the same apparent screen-size factor. A probe
  label's authored world-space text remains several times smaller than the
  displayed probe and grows through normal distance compensation.
- Moon names use a smaller screen-size factor and fade in exact synchronization
  with their orbital guides.
- Solar System inner-planet labels finish fading at 60 AU; the Sun and outer
  planets finish at 200 AU. Alpha Centauri planet labels finish at 5,000 AU,
  ordinary stellar labels at 12,000 AU, and Alpha Centauri A/Proxima at 20,000
  AU. Barnard-system planets finish at 1 AU and its star at 2 AU.

## Solar-System Ephemeris

`Solar System Model/SolarSystemDE442.bin` is the primary runtime source. It is
a checked-in, offline pack generated from the official JPL DE442 SPK and NAIF
leap-second kernel, covering 1950-01-01 through 2650-01-24 in geometric
ECLIPJ2000 coordinates. Position and velocity samples are interpolated with
cubic Hermite curves. See `SOLAR_SYSTEM_EPHEMERIS_GUIDE.md` and
`Tools/SolarSystemDE442.sources.json` for intervals, provenance, and caveats.

- Planets and Earth's Moon are placed from the shared date-driven provider in
  live mode and every mission replay.
- Mars through Neptune use DE442 system-barycentre states for the long-span
  heliocentric solution, as documented by the asset manifest.
- Dates outside the bundled range use boundary-anchored osculating
  extrapolation and are not represented as DE442-equivalent accuracy.
- The old JPL Horizons JSON cache remains only as migration/emergency fallback;
  runtime normally requires no network call.
- Smaller moons use bundled Horizons J2000 osculating anchors propagated with
  a two-body ellipse and dominant parent-J2 nodal/apsidal precession. This is a
  deliberate compact approximation rather than a claim of full n-body SPICE
  precision.

## Orbit Guides and Motion

- Planet and Earth-Moon guide lines use the DE442 trajectory-ring style. Each
  line is generated from the same state provider and date as its body, so the
  body lies exactly on the rendered trajectory.
- Rings refresh when date drift would make the existing osculating trajectory
  stale. Existing-ring rebuilds are globally staggered to avoid pulsating
  high-warp frame loads; initial or missing rings are built immediately.
- Smaller moon guides use the same secular state model as their moon bodies.
- Body spin periods and axes are kept separate from orbital transforms so a
  star's rotation cannot rotate its planetary frame.
- Moon trails are optional, glowing, absolute histories under the stable system
  root. They remain behind as the planet/moon system travels and are destroyed
  safely in bounded batches when disabled.

## Mission Replays

Implemented missions are Cassini–Huygens, Mars Curiosity, Voyager 1, and
Voyager 2. Mission binaries contain spacecraft-only geometric ECLIPJ2000
states. All celestial bodies come from the shared DE442/secular-moon provider.
Runtime is offline and deterministic; CSPICE and downloads are asset-generation
steps.

Each spacecraft:

- uses a bundled NASA model when available;
- is normalized to a common visible 10 km displayed diameter while retaining
  actual physical-size metadata;
- is lockable and has a planet-sized apparent nametag just above it;
- draws only the completed portion of its path plus a short interpolated live
  tip, so the trail remains attached and smooth;
- clamps replay time to exact bundled mission coverage.

Curiosity begins just after launch and ends before atmospheric entry. The
Cassini–Huygens replay follows the bundled interplanetary/mission coverage; any
future landing replay must likewise end before atmospheric entry rather than
inventing an atmospheric trajectory unsupported by the selected SPK.

New missions must follow `MISSION_REPLAY_GUIDE.md`, record source URLs and
hashes, reuse `MissionReplayEphemerisStore`, and add regression coverage.

## Other Star Systems

Alpha Centauri, Barnard's Star, Sirius, and Epsilon Eridani are implemented as
navigable catalogued systems rather than placeholders. Their adopted orbital
solutions, star properties, and source notes are recorded in
`STAR_SYSTEM_DATA_SOURCES.md` and represented by the catalogue definitions in
`ContentView.swift`.

- A floating-origin root keeps camera and nearby geometry numerically stable.
- Planets move along fixed host-relative orbital guide geometry; star spin does
  not rotate those guides.
- Epsilon Eridani includes inclined inner, intermediate, and outer debris
  structures using the adopted measured plane.
- Every system uses the same two-level belt approach and streams nearby marked
  objects in the belt's own plane.
- Unresolved bodies use distinct generated predicted textures. Extra-solar
  stars use color-matched stellar materials.
- Catalogue data is necessarily less exact than Solar System DE442 data and
  must not be presented as equivalent ephemeris precision.

## Asteroid and Debris Belts

- Distant belts are deterministic, batched point clouds with distance-adjusted
  opacity and size so projected density stays dense without becoming brighter
  when zooming out.
- Near a belt, camera-adjacent angular sectors are generated incrementally.
  Detailed asteroids use shared low/high-detail geometry and slightly enlarged
  constant-screen markers.
- At most one missing sector is built per streaming update. Old sectors unload
  outside their useful range.
- The distant layer hides only after detailed replacements are ready, avoiding
  an empty belt during transition.
- This same pipeline is used in the Solar System and all catalogued systems.

## Textures and Models

- Solar System bodies use checked-in textures sourced from NASA, USGS
  Astrogeology, Solar System Scope, and documented supplementary sources.
- Source manifests in `Tools/*.sources.json` record provenance and hashes.
- Known mapped moons use photographic/cartographic textures. Unresolved moons
  and extra-solar planets use deterministic generated textures based on their
  expected class and coloration.
- The sky uses the bundled NASA star background when available, with a
  procedural fallback.
- Mission model provenance is recorded in
  `Tools/NASAMissionModels.sources.json`.

## Performance and Implementation Rules

- Keep simulation truth in SceneKit/runtime stores rather than routing hot
  per-frame transforms through SwiftUI.
- Use one transform generation per render frame for bodies, lock camera,
  labels, orbit visibility, and trails.
- Prefer cached or direct references in hot paths and deterministic
  reconstruction for dense populations.
- Load moons and asteroid detail lazily and spread construction over frames.
- Avoid implicit SceneKit actions on date-driven transforms.
- Preserve unrelated user changes in a dirty worktree.
- Keep the editable variable line index at the bottom of `ContentView.swift`
  current after edits that move indexed definitions.
- Do not claim more precision than the underlying source supports.

## Verification Workflow

For meaningful changes:

1. Build the macOS target with a temporary Derived Data path.
2. Run `Solar System ModelTests` and add focused regression tests.
3. Run `git diff --check`.
4. Inspect changed and untracked assets, including file sizes and provenance.
5. Manually exercise visual behavior that cannot be proven by unit tests.
6. Commit with a descriptive message and push `main` when explicitly asked.
