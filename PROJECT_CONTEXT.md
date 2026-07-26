# Solar System Model - Project Context

## Purpose

Solar System Model is a macOS SwiftUI and SceneKit application that presents a
navigable, three-dimensional model of the Solar System. The long-term goal is
to represent celestial bodies, distances, sizes, orbital motion, and time as
accurately as practical while retaining smooth navigation and useful visual
guides across an enormous range of scales.

This file records the project's history, product decisions, and working
expectations. The source code remains the authoritative description of the
current implementation.

## Development Environment

- The project is an Xcode macOS application.
- The interface uses SwiftUI, with SceneKit providing the 3D simulation.
- The project has been developed and tested with Xcode 26.
- The main project file is `Solar System Model.xcodeproj`.
- Most simulation and interface behavior currently lives in
  `Solar System Model/ContentView.swift`.
- The project is tracked with Git and connected to:
  `https://github.com/Greencheez/Solar-System-Model`

## Development History

The application began as a navigable star-filled skybox. Mouse or trackpad
dragging was added for camera look, with WASD movement and additional vertical
movement controls.

The scene was then changed into a large spherical sky environment containing a
Solar System model at the starting location. The original unrelated scene
objects were removed.

The Sun, planets, orbital paths, rotations, and three-dimensional orbital
inclinations were added. Orbital guide rings were made to match the actual
tilted paths of their associated bodies.

The simulation scale was standardized so one SceneKit simulation unit
represents one astronomical unit. Planetary radii, orbital distances, and
orbital periods were converted to that scale without intentionally rounding
the underlying values.

The simulation clock begins at midnight UTC on June 1, 2026. Time acceleration
can be increased or decreased while camera movement remains independent of
simulation time. The supported acceleration range is currently 1x through
1,000,000,000x.

Earth's Moon and the major moons of the other planets were added using the same
real-scale approach. Non-Earth moon systems are loaded only when the camera is
near their parent planet to reduce rendering and scene-construction cost.

The application later gained a star-system selector. Solar System is the fully
implemented system. Alpha Centauri, Barnard's Star, Sirius, and Epsilon Eridani
exist as destinations and placeholders for future accurate system data.

The main asteroid belt and Kuiper belt were added with deterministic procedural
generation. They use inexpensive distant representations and stream nearby
individual objects only when needed.

## Current Simulation Behavior

### Navigation

- Mouse or trackpad dragging controls camera direction.
- WASD controls forward, backward, and lateral movement.
- Q and E provide vertical movement.
- Scrolling gives a smaller forward or backward movement nudge.
- The camera's adaptive speed is determined only by its distance from the
  nearest rendered object's surface.
- The speed relationship is asymptotic: movement becomes fast in empty space
  and increasingly precise near an object.
- Planetary orbital velocity and time acceleration do not add to camera speed.
- Streamed, individually rendered asteroids also participate in the
  nearest-object speed calculation.

### Object Locking

- Locking is controlled through the object menu rather than by clicking labels.
- The menu intentionally contains the Sun, planets, and Earth's Moon.
- A locked object is followed as it moves.
- Locking moves the camera to a useful nearby position and keeps it moving with
  the selected body.
- The selected object's label becomes red.
- Locking remains active until explicitly disabled in the menu.

### Labels and Markers

- The Sun, planets, and Earth's Moon have persistent name labels.
- Labels maintain a stable apparent size on screen instead of shrinking with
  distance.
- Moon labels are significantly smaller than planet labels.
- Other moons and their labels appear with their lazily loaded moon systems.
- Detailed asteroids have no names.
- When detailed asteroid rendering replaces the distant belt effect, each
  asteroid receives a tiny white visual marker.
- Asteroid markers remain a stable apparent size on screen and are positioned
  above their asteroids.

### Scale and Motion

- One simulation unit equals one astronomical unit.
- Body sizes and orbital distances are represented relative to that scale.
- Planet and moon motion is computed from elapsed simulation time and orbital
  periods.
- At 1x, celestial motion is intended to proceed at real-world speed.
- Time acceleration multiplies celestial motion but does not affect navigation.
- The HUD displays simulation time continuously and camera speed in kilometers
  per second.

### Moons

- Earth's Moon is always available and always has its name label.
- Other moon systems are preloaded before they become visible.
- Moon construction is spread over multiple frames to avoid a single loading
  hitch.
- Their bodies, names, and orbit guides fade or appear when the camera reaches
  the relevant planet.
- Distant moon systems are unloaded to control scene complexity.
- The object-locking menu deliberately excludes moons other than Earth's Moon.

### Asteroid and Kuiper Belts

- The main asteroid belt and Kuiper belt use deterministic generation.
- A given seed and sector always recreate the same asteroid arrangement; the
  application does not store a persistent record for every asteroid.
- At long range, each belt is represented as a low-cost point cloud.
- Near a belt, angular sectors around the camera are generated incrementally.
- At most one missing sector is constructed per streaming update to reduce
  frame hitches.
- Nearby objects switch between lower- and higher-detail shared geometry based
  on distance.
- Once detailed sectors are available, the overlapping distant point-cloud
  representation is hidden.
- Detailed sectors are discarded after the camera leaves their useful range.
- Individual asteroids are intentionally unlabeled and have no orbit guides.

### Sky and Reset

- The scene uses a spherical star background with a uniform dark color.
- Stars are designed to look like points of starlight rather than a color
  gradient.
- The sky sphere follows the camera, preventing the user from reaching its
  edge.
- Reset restores the simulation, camera, locks, time state, streamed content,
  and scene to their initial configuration.

## Performance Direction

Performance has been a recurring concern because the simulation spans many
objects and extreme viewing distances.

The preferred architecture is:

- Cache or retain direct SceneKit node references when practical instead of
  repeatedly searching the full scene tree by name.
- Avoid routing continuously changing simulation state through SwiftUI when it
  can be updated directly in the SceneKit view.
- Throttle HUD-only state updates when full display-frequency updates are not
  visually necessary.
- Use inexpensive billboard or plane-based labels instead of large quantities
  of tessellated 3D text when expanding the object count.
- Cache procedurally generated textures and shared geometries.
- Load expensive moon, asteroid, and future small-body content only near the
  camera.
- Spread scene construction over multiple frames.
- Keep deterministic procedural generation so dense populations can be
  recreated without storing every object.

Some existing code may still use recursive name lookups or other older
patterns. Future optimization should preserve behavior while progressively
moving hot per-frame paths toward cached references.

## Product and Implementation Expectations

- Preserve real-scale relationships unless a visual minimum is explicitly
  necessary to keep an object renderable.
- Do not silently change user-adjusted values unless the requested feature
  requires it.
- Keep orbital speeds based on precise values rather than deliberately rounded
  approximations.
- Camera movement must remain independent of celestial time acceleration.
- Visual guides must not replace or alter the underlying textured celestial
  bodies.
- Favor smooth transitions and preloading over sudden work at visibility
  thresholds.
- New dense populations should use level of detail, instancing, batching,
  streaming, or deterministic procedural generation rather than creating the
  entire population as independent high-detail nodes.
- Keep explanatory comments in `ContentView.swift`, especially around major
  sections and adjustable behavior.
- After editing `ContentView.swift`, update the editable variable line index at
  the bottom so its line references remain accurate.
- Avoid deleting, rewriting, or reverting unrelated project files and
  user-authored changes.

## Verification Workflow

After meaningful code changes:

1. Build the macOS target with `xcodebuild`.
2. Resolve compiler errors and relevant warnings introduced by the change.
3. Run `git diff --check`.
4. Review Git status without reverting unrelated modifications.
5. Test interaction and visual behavior in the running application when the
   change cannot be adequately verified by compilation alone.

The standard command-line build uses the `Solar System Model` scheme and a
temporary Derived Data directory.

## Git Context

The project is initialized as a Git repository and has a GitHub remote. The
normal workflow is to review changes, commit locally with a descriptive message,
and push the current branch to GitHub. Existing uncommitted work should be
treated as user-owned and preserved unless the user explicitly asks for it to
be changed or discarded.

## Future Expansion

Likely future work includes:

- Accurate objects and orbital data for the placeholder star systems.
- Additional dwarf planets, comets, asteroids, and trans-Neptunian objects.
- More scalable node-reference caching and rendering architecture.
- Better level-of-detail transitions for extremely small bodies.
- Further texture and lighting improvements.
- More extensive profiling as the number of simulated objects grows.

When adding another star system, it should occupy its own simulation area and
follow the same principles as the Solar System: explicit scale, accurate body
data, correct time-based motion, adaptive navigation, and streamed detail where
object counts are large.
