# Mission Replay Integration Guide

This is the repeatable path for adding historical mission replays without
changing or replacing the normal Solar System simulation.

## Non-negotiable replay behavior

- A replay is an additive layer over the complete live Solar System scene.
  Planets, moons, orbit guides, asteroid belts, labels, navigation, pause,
  time-warp controls, and lock-on must continue to work.
- The replay clock starts at the first valid spacecraft sample and stops at the
  final bundled sample. Leaving replay mode returns to a newly built live scene.
- Spacecraft and celestial bodies must use compatible geometric ECLIPJ2000
  states. Celestial positions always come from the shared DE442 provider;
  mission packs contain only their spacecraft.
- A replay spacecraft is a lockable scene node with a label. Its trail grows
  only up to the current replay time, with a short live segment joining the last
  completed sample to the interpolated spacecraft position.
- Runtime playback must be offline and deterministic. Network downloads and
  CSPICE processing belong in the asset-generation step, not app startup.

## 1. Establish authoritative data

1. Obtain mission SPKs and supporting kernels from the official NAIF archive.
2. Record every source URL and SHA-256 digest in
   `Tools/<MissionName>.sources.json`.
3. Determine the true spacecraft-kernel coverage. Never silently extrapolate
   the spacecraft beyond that coverage. The shared 1950-2650 DE442 asset owns
   the solar-system coverage independently.
4. Use the project's existing coordinate convention unless a migration is
   deliberately planned:
   - frame: `ECLIPJ2000`
   - observer: `10` (Sun)
   - aberration correction: `NONE` (geometric states)
   - stored position: AU
   - stored velocity: AU/day
   - stored epoch: UTC Unix seconds
5. Identify encounter windows and sample them more densely than uneventful
   cruise phases. Voyager 1 uses one-hour encounter samples, six-hour early
   cruise samples, and two-day later samples.

## 2. Generate and validate the bundled replay pack

1. Add a `Mission` entry to `Tools/generate_mission_replay_packs.py`.
2. Set its binary magic/version, NAIF spacecraft ID, kernel load order,
   coverage, and any mission-specific sampling windows.
3. Generate `Solar System Model/<MissionName>SPICE.bin` with
   `generate_mission_replay_packs.py <kernel-dir> "Solar System Model"
   --mission <key>`.
4. Validate before adding UI:
   - binary magic and complete reads;
   - monotonically increasing epochs;
   - at least two spacecraft samples;
   - finite position and velocity values;
   - known closest-approach geometry against a direct CSPICE query;
   - source and generated-asset SHA-256 digests.
5. Keep the binary in the synchronized app source group so Xcode copies it into
   the application bundle.

## 3. Add the runtime ephemeris reader

1. Reuse `MissionReplayEphemerisStore`; it owns the generic `Sample`, `Body`,
   binary reader, Hermite interpolation, segment-count, and trail-tip logic.
2. Give each mission a small descriptor containing:
   - simulation mode;
   - menu/title text;
   - spacecraft node name and NAIF ID;
   - bundle resource and binary magic/version;
   - actual physical-size metadata, the shared 10 km visible envelope, and
     trail color;
   - start/stop dates derived from the loaded samples.
3. Loading must fail closed with a useful error if the resource is missing,
   corrupt, version-mismatched, incomplete, or contains invalid time ordering.
   Do not substitute invented spacecraft positions.
4. Clamp interpolation to recorded coverage and expose:
   - `scenePosition(for:date:)`;
   - `sceneSpeedAUPerSecond(for:date:)`;
   - full trajectory positions;
   - completed trail segment count;
   - interpolated trail-tip start position.

## 4. Register the mission in the app

Mission-specific switches stay centralized in `SimulationMode` and
`MissionReplayStores`. Do not spread new `if mode == ...` checks through the
renderer. The mode supplies the ephemeris provider, spacecraft name, menu text,
and trail color for each non-live replay.

Integration points currently located in `ContentView.swift` are:

1. Add the mode to `SimulationMode`.
2. Let the existing Missions panel enumerate it from `SimulationMode.allCases`.
3. Use the descriptor for the button label, loading title, replay start date,
   replay stop date, spacecraft lock-menu name, and displayed title.
4. In `addSolarSystem`, always build the complete standard scene first, then
   add only the selected spacecraft, label, full trail geometry, and trail tip.
   Normalize the NASA model to the shared 10 km displayed diameter. Give its
   label the same apparent-size factor as planet labels while keeping the
   authored glyph several times smaller than the spacecraft envelope.
5. In `applySimulationTime`, place every celestial body with
   `SolarSystemEphemerisStore` and update only the selected spacecraft and its
   trail from `MissionReplayEphemerisStore`.
6. In the renderer, clamp elapsed time to the descriptor's coverage.
7. In the speed HUD, read the locked spacecraft velocity from the active replay
   provider.
8. Keep mode transitions routed through `beginModeTransition` so the loading
   overlay appears before synchronous SceneKit scene construction.

## 5. Required regression tests

Add mission-specific tests following the Voyager 1 tests in
`Solar_System_ModelTests.swift`:

1. The pack loads, contains exactly its spacecraft, and exposes valid coverage.
2. One or more documented encounter epochs match direct CSPICE separation
   geometry within a tolerance justified by the sampling interval.
3. Replay scene creation adds exactly one spacecraft, label, trail, and trail
   tip.
4. Live scene creation contains none of that mission's nodes.
5. At an intermediate epoch, spacecraft position and trail segment count move
   forward together.
6. Before/after coverage clamps safely without extrapolation or crashes.
7. Switching replay → live → replay rebuilds clean state with no duplicate
   nodes or retained locks.
8. Planets, moons, orbit trajectories, and both asteroid belts remain present
   in the replay scene.

## 6. Manual acceptance pass

- Enter and leave the replay using the Missions panel.
- Confirm the loading overlay covers each transition.
- Pause, resume, reset, and exercise supported time warps.
- Lock onto the spacecraft; test WASD/QE, drag orbit, and scroll zoom at both
  1x and high warp. Input must change only the target-relative camera offset;
  the render frame owns absolute probe-follow placement.
- Verify the spacecraft label stays centered and the speed/time HUD is stable.
- Check launch and encounter dates against direct SPICE results.
- Confirm the trail grows like a pencil line and never draws future segments.
- Confirm standard bodies, moon fades, orbit rings, and belt streaming look and
  behave exactly as they do in live mode.

Voyager 1, Voyager 2, Mars Curiosity, and Cassini-Huygens now share the
reference implementation. New missions should add configuration and verified
assets, not duplicate the runtime reader or SceneKit replay machinery.
