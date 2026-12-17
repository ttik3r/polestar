---
section: forge
---
- Added the format-6 3D convex-polygon navigation mesh compiler (`forge-navmesh`,
  `forge nav pack-mesh`, `forge guide bake --navmesh`), aggregate recording
  telemetry fusion pipeline (`forge-navmesh-telemetry`), and side-by-side Lua
  5.1 3D navmesh engine (`Polestar_Nav/Nav3D`, `Routing/Backend.lua`) alongside
  the existing format-5 grid backend. Includes V5 unreachable-roof and buried
  city-terrain pruning, non-lethal drop-down shortcuts (up to 52 yd automatic /
  58 yd zero-death player-recorded, disabled in Roads/Safest/Hardcore/danger
  zones), elevator-aware macro routing, 8-state 3D Log-Viterbi floor tracking,
  and wall-breathing funnel clearance.
