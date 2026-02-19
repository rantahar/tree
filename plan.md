# Voxel Tree Growth Simulation - Project Plan

## Overview
A 3D voxel-based plant growth and disease defense game. Player controls a single tree growing in voxel space, managing expansion vs. defense against exponentially spreading diseases.

## Core Mechanics
- **Growth**: Player queues root/shoot growth to new regions. Growth tips advance voxel-by-voxel following gradients toward targets
- **Resources**: Energy from leaves in light, used for growth and defenses
- **Disease**: Infections spawn and spread exponentially through tissue. Player responds by sacrificing tissue or deploying defenses
- **Connectivity**: Disconnected tissue starves over time

## Technical Stack
- Godot 4.x
- VoxelTerrain addon for rendering
- Blocky mesher with per-type materials (wood = brown, leaf = green)

## Phase 1: Basic Voxel Rendering ✓
1. ✓ Install and configure VoxelTerrain addon
2. ✓ Create simple test scene with voxel grid
3. ✓ Test blocky meshing mode with a starting seed voxel
4. ✓ Verify performance with ~1000 voxels
5. ✓ Basic camera not yet implemented (scene is observed from editor)

## Phase 2: Growth Simulation ✓
1. ✓ Voxel types: air (0), wood (1), leaf (2) in CHANNEL_TYPE
2. ✓ Growth tip system — `GrowthTip` class, timer-driven `_grow()` at 0.5 s/tick
3. ✓ Upward trunk growth from seed voxel at origin
4. ✓ Branch creation after N=20 euclidean units — `B=3` children at `BRANCH_ANGLE=50°`, evenly twisted at `TWIST=120°`
5. ✓ Collision detection with grace period; tip death on re-entry into existing wood
6. ✓ Branch thickness — `BranchSegment` tree tracking living tip pressure; segments thicken via `TIPS_PER_RADIUS=20` threshold; cross-section painted as Manhattan disk perpendicular to growth direction
7. ✓ Leaves — golden-angle phyllotaxis on radius-1 branches; spine (wood) + blade (leaf voxels) + rounded end cap; see growth.md for full description

8. ✓ Roots — plagiotropic tips (voxel type 3, dark brown); spread sideways with `ROOT_INITIAL_TIPS=3` at 120° intervals; `ROOT_N=8`, `ROOT_B=4` for dense branching; `ROOT_TIPS_PER_RADIUS=40` / `ROOT_MAX_SEGMENT_RADIUS=2` for thin growth; gentle downward drift via `ROOT_GRAVITROPISM` clamped at `ROOT_MIN_Y=-6`.

## Phase 3: Biological Realism
1. Gravitropism — upward bias on `dir` each tick (`k_g * Vector3.UP`), prevents downward-growing branches
2. Energy model — leaves produce energy proportional to unobstructed upward view; energy flows basipetally; branch tips draw vigor from it
3. Differential growth rate — step probability weighted by vigor; vigorous tips grow faster than shaded ones
4. Pruning — tips below vigor threshold die; dead segments (no living descendants) shed voxels after a delay

## Phase 4: Player Input
1. Click-to-target system — player marks voxel space for growth
2. Growth queue visualization
3. Energy resource counter (from leaves × light level)
4. Basic UI showing energy and active growth tips

## Open Questions
- Voxel scale: how large should one voxel be relative to whole tree?
- Performance: what is the practical limit for simultaneous growth tips?
- Should thickening voxels collide with and kill nearby tips? (currently yes, since they are written as type 1)
- Should leaf voxels be counted in the pipe-model thickening (currently they are not)?
- Should leaves that later become interior/shaded be retroactively pruned, or only prevented from spawning?

## Known Growth Weirdness (current build)
- All tips advance at the same rate — no vigor hierarchy, so the crown fills uniformly rather than top-heavy
- No energy model — shaded inner leaves and exposed outer leaves are treated identically
- Leaves spawn on all radius-1 branches including interior ones that would be fully shaded; no light filtering
- No pruning — dead or shaded inner branches persist until `MAX_VOXELS` is hit

## Not In Scope (Yet)
- Disease mechanics
- Defense buildings
- Multiple trees
- Complete game loop
