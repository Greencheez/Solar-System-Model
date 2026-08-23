# Catalogued Star-System Data

The Solar System is driven by JPL Horizons/SPICE data. Nearby stellar systems
are not covered by Horizons at equivalent fidelity, so their definitions in
`StarfieldSceneFactory.cataloguedSystems` use published orbital solutions and
the NASA Exoplanet Archive.

Last audited: 2026-08-02.

## Sources

- Confirmed exoplanet status and published planet parameters: [NASA Exoplanet
  Archive](https://exoplanetarchive.ipac.caltech.edu/)
- Alpha Centauri A/B physical properties and orbit, plus Proxima's wide orbit:
  [Akeson et al. 2021](https://doi.org/10.3847/1538-3881/abfaff)
- Proxima Centauri b and d: current default solutions in the NASA Exoplanet
  Archive. Proxima c remains a candidate and is intentionally not rendered.
- Barnard b, c, d, and e: [Basant et al.
  2025](https://arxiv.org/abs/2503.08095). The older 233-day Barnard b signal is
  not treated as a confirmed planet.
- Sirius A/B physical properties and visual-binary orbit: [Bond et al.
  2017](https://doi.org/10.3847/1538-4357/aa6af8)
- Epsilon Eridani b's revised near-circular, disk-aligned orbit: [Thompson et
  al. 2025](https://arxiv.org/abs/2502.20561)
- Epsilon Eridani's outer belt geometry: [Booth et al.
  2023](https://arxiv.org/abs/2303.13584)
- Epsilon Eridani's interferometric stellar radius: [Di Folco et al.
  2007](https://arxiv.org/abs/0710.1731)

## Rendering assumptions

- Radial-velocity planets in these systems have no measured physical radii.
  Their sphere sizes are mass-radius visual estimates and do not represent a
  direct radius measurement. Epsilon Eridani b uses approximately one Jupiter
  radius.
- Orbital rings are osculating Keplerian ellipses from the cited solutions.
  They do not model secular perturbations or future refinements to those fits.
- The two unresolved warm Epsilon Eridani debris components are illustrative
  radial zones. Their plane is aligned with the measured outer disk; the outer
  belt's radius, width, inclination, and node are measured values.
- Surface maps for unresolved planets are deterministic generated predictions
  based on the adopted class, temperature, mass, and visualization colour.
  They are not observations. Extra-solar star maps are colour-matched variants
  derived from the bundled solar surface rather than resolved stellar images.
