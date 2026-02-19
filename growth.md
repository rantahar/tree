# Tree Growth Model

## Overview

The tree grows as a set of active **growth tips** simulated one step per timer tick (every 0.5 s). Each tip moves in a fixed unit-vector direction, painting voxels as it goes. When a tip has travelled a set euclidean distance it **branches**, spawning `B` child tips and continuing itself. Tips die on collision with an already-filled voxel. Growth halts globally once `MAX_VOXELS` voxels have been placed.

---

## Parameters

| Constant | Value | Meaning |
|---|---|---|
| `MAX_VOXELS` | 5000 | Global voxel budget (wood + leaf combined) |
| `N` | 20.0 | Euclidean distance between branching events |
| `B` | 3 | Number of child branches spawned per branching event |
| `BRANCH_ANGLE` | 50° | Angle each child's direction makes with the parent direction |
| `TWIST` | 120° | Rotation applied to `branch_dir` around the parent growth axis between successive children at one branching event |
| `BRANCH_TWIST` | 90° | Rotation applied to a newly spawned child's direction around the parent's growth direction immediately after spawning |
| `TIPS_PER_RADIUS` | 20 | Living tips a segment can support per unit of radius before thickening |
| `MAX_SEGMENT_RADIUS` | 5 | Maximum rendered radius (in voxels) of any segment |
| `LEAF_RATE` | 3.0 | Euclidean distance between successive leaf spawns on a radius-1 branch |
| `LEAF_SPINE_LENGTH` | 2 | Wood voxels in the leaf spine |
| `LEAF_VOXEL_THICKNESS` | 2 | Leaf voxels placed on each side of the spine per spine step (blade half-width) |
| `LEAF_GOLDEN_ANGLE` | 137.508° | Phyllotaxis rotation between consecutive leaves around the branch axis |

---

## GrowthTip State

Each tip carries:

- `float_pos` — continuous Euclidean position; advances by `dir` every tick.
- `last_voxel` — the most recently successfully written voxel coordinate.
- `dir` — unit growth direction vector.
- `dist` — accumulated Euclidean distance since the last branching event; triggers a branch when it reaches `N`.
- `grace` — collision immunity counter; starts at 5 and counts down each tick. A tip ignores occupied voxels during its grace period so that a newly spawned child can leave its parent's volume without immediately dying.
- `branch_dir` — unit vector at `BRANCH_ANGLE` from `dir` that defines the direction the *next* child will grow. Rotated by `TWIST` after each child is emitted, distributing children evenly around the parent axis.
- `depth` — number of branching generations from the seed.
- `branch_count` — how many times this particular tip has branched.
- `segment` — reference to the `BranchSegment` this tip is currently extending. `null` for leaf tips.
- `leaf_dist` — distance accumulated since last leaf spawn (branch tips only).
- `leaf_index` — phyllotaxis counter; the next leaf will be spawned at angle `leaf_index × LEAF_GOLDEN_ANGLE` around the branch axis.
- `is_leaf` — if `true` this is a leaf tip (spine + blade), not a branch tip.
- `spine_left` — leaf tips only: wood spine voxels still to place; tip erases itself when this reaches 0.
- `blade_j` — leaf tips only: tracks the current expansion phase. `0` = spine mode, `> 0` = blade expanding outward (current width step j), `< 0` = end cap advancing forward (current row i = `-blade_j`).

---

## BranchSegment

A `BranchSegment` represents all voxels placed by one `GrowthTip` between two consecutive branching events. Segments form a tree structure mirroring the topological tree of branches.

Each segment carries:

- `voxels` — ordered list of voxels placed by the owning tip since the segment was created.
- `parent` — the segment that was active when this segment was spawned; `null` for the root segment.
- `children` — child segments created at the branching event that closed this segment's parent, or at future branching events of the owning tip.
- `tip_count` — the number of currently living `GrowthTip` instances whose `segment` is this segment or any descendant. **Invariant**: `tip_count` = sum of living tips in the subtree rooted here.
- `radius` — the currently rendered cross-section radius in voxels. Monotonically non-decreasing. `radius = ceil(tip_count / TIPS_PER_RADIUS)`, capped at `MAX_SEGMENT_RADIUS`.
- `dir` — the growth direction of the owning tip at the moment the segment was created; used to orient the cross-section disk when painting thickening voxels.

### Segment lifecycle

1. **Root segment** — created at startup, assigned to the seed tip. `tip_count = 1`.
2. **At each branch event** — the current segment is *sealed* (becomes a branch point). The parent tip moves into a new *continuation segment* (child of the sealed segment). Each of the `B` new child tips receives a new segment (also children of the sealed segment). `_propagate_tip_count(sealed_seg, +1)` is called once per child, walking up to the root and incrementing `tip_count` at every ancestor.
3. **At tip death** — `_propagate_tip_count(tip.segment, -1)` decrements the count up to the root. No voxels are removed; radius only grows, never shrinks.

Note: leaf tips have `segment = null` and do **not** participate in tip-count propagation or thickening.

### Thickening formula

```
radius = clamp(ceil(tip_count / TIPS_PER_RADIUS), 1, MAX_SEGMENT_RADIUS)
```

With `TIPS_PER_RADIUS = 20`:

| `tip_count` | radius |
|---|---|
| 1–20 | 1 |
| 21–40 | 2 |
| 41–60 | 3 |
| 61–80 | 4 |
| 81+ | 5 (max) |

Cross-sections use a **Manhattan-distance disk** (blocky plus shape) in the plane perpendicular to `dir`, computed via Gram-Schmidt orthonormalization. Thickening voxels are painted as solid wood (type `1`) and **do** count against `MAX_VOXELS`.

---

## Per-Tick Step (`_step_tip`)

1. Advance `float_pos += dir` (one Euclidean unit).
2. Increment `dist`; decrement `grace` (floor at 0).
3. Compute `target` voxel by flooring `float_pos`.
4. **If `target == last_voxel`** (tip stayed in the same voxel this tick): check for a branch trigger and return early — no voxel write needed.
5. **Otherwise**, build a connected path from `last_voxel` to `target` one axis step at a time:
   - Collect the axes that differ, shuffle them for randomness.
   - Walk each axis step in that random order.
   - **Collision check**: if the candidate voxel is already filled (value `1`) and `grace == 0`, call `_propagate_tip_count(tip.segment, -1)`, print a collision message, and erase the tip (it dies). If still in grace period, skip that voxel silently.
   - **Out-of-bounds / unloaded check**: if writing a voxel and reading it back gives a value other than `1`, undo the step and retry next tick.
   - On success, record `last_voxel = current`, increment `total_voxels`, append to `tip.segment.voxels`, and if `tip.segment.radius > 1` paint its cross-section immediately.
6. **Leaf spawning**: if `tip.segment.radius == 1`, increment `leaf_dist`. When `leaf_dist >= LEAF_RATE`, reset `leaf_dist = 0` and call `_spawn_leaf(tip)`.
7. After the path walk, if `dist >= N`, trigger `_branch`.

The shuffled axis-walk ensures diagonal moves produce a connected (face-adjacent) voxel path rather than a diagonal gap.

---

## Branching (`_branch`)

Called when `dist >= N`. Resets `dist = 0` and increments `branch_count`. First, seals the current segment and reassigns the parent tip to a new continuation segment (see BranchSegment lifecycle above). Then emits `B` children:

For each child `k` in `0 … B-1`:

1. **Child direction** = current `branch_dir` (already at `BRANCH_ANGLE` from `dir`).
2. **Child `branch_dir`** is computed to maintain the invariant for that child's future branches:
   - Project parent `dir` onto the plane perpendicular to the child direction to get `ortho`.
   - `child.branch_dir = normalize(cos(BRANCH_ANGLE)·b − sin(BRANCH_ANGLE)·ortho)` — this places the grandchild direction at `BRANCH_ANGLE` from the child direction, "leaning away" from the parent trunk.
3. **Spawn-twist**: both `child.dir` and `child.branch_dir` are immediately rotated by `BRANCH_TWIST` (90°) around the *parent* growth direction. This lifts the child out of the parent–grandparent plane so successive branching generations do not stay flat.
4. **Child segment**: a new `BranchSegment` is created with `parent = sealed_seg` and assigned to the child. `_propagate_tip_count(sealed_seg, +1)` is called, incrementing `tip_count` all the way to the root and triggering any thickening threshold crossings.
5. **Advance parent's `branch_dir`**: rotate `tip.branch_dir` by `TWIST` (120°) around `dir`. With `B = 3` and `TWIST = 120°` the three children are evenly distributed at 120° intervals around the parent axis.

The parent tip **survives** the branching event unchanged in direction; only `dist` is reset.

---

## Leaf System

### Overview

Leaves are spawned only on **radius-1 branches** (thin terminal growth). Each branch tip tracks `leaf_dist`; when it reaches `LEAF_RATE` a new leaf tip is spawned and `leaf_dist` resets. The rotation angle around the branch axis is `leaf_index × LEAF_GOLDEN_ANGLE`, giving golden-angle phyllotaxis.

### Leaf tip lifecycle

`_spawn_leaf(parent)` builds an orthonormal frame perpendicular to `parent.dir`, computes the phyllotaxis angle for this leaf, and creates a `GrowthTip` with `is_leaf = true` and `spine_left = LEAF_SPINE_LENGTH`. The leaf tip's `dir` is the computed spine direction (outward from the branch axis). `segment` is `null`.

`_step_leaf_tip` runs each tick instead of the normal branch step and operates in one of three modes driven by `blade_j`:

**Spine mode** (`blade_j == 0`): Advance `float_pos` one step in `tip.dir` and place a **wood** voxel (type 1). Compute the side direction `u = dir × UP` (or `dir × RIGHT` if nearly vertical). Place the j=1 **leaf** voxels (type 2) immediately adjacent on both sides (`pos ± side`). Set `blade_j = 2` to begin blade expansion next tick.

**Blade mode** (`blade_j > 0`): Place leaf voxels at `last_voxel ± side × blade_j`, then increment `blade_j`. When `blade_j > LEAF_VOXEL_THICKNESS`, transition: if `spine_left == 0` set `blade_j = -1` (enter end cap), else set `blade_j = 0` (return to spine mode).

**End cap mode** (`blade_j < 0`): With `cap_i = -blade_j`, place all leaf voxels at `last_voxel + forward × cap_i + side × j` where `sqrt(cap_i² + j²) ≤ LEAF_VOXEL_THICKNESS`. Decrement `blade_j`. When `-blade_j > LEAF_VOXEL_THICKNESS` the tip erases itself.

This spreads one leaf's growth across `(LEAF_SPINE_LENGTH × (LEAF_VOXEL_THICKNESS - 1)) + LEAF_VOXEL_THICKNESS` additional ticks, so the blade widens outward visibly rather than materialising all at once.

### Leaf shape (LEAF_SPINE_LENGTH = 2, LEAF_VOXEL_THICKNESS = 2)

```
  G          ← end cap tip  (i=2, j=0)
G G G        ← end cap row  (i=1, j=-1/0/+1)
G W G G      ← spine step 2 + sides
G W G G      ← spine step 1 + sides
```

Leaf voxels are always face-adjacent to their spine voxel (j=1) or to another leaf voxel that chains back to the spine (j=2, etc.), providing a connected nutrient path through the blade.

### Limitations of current leaf model

- Leaf tips are not counted in `tip_count` and do not drive thickening.
- Leaves are spawned on **all** radius-1 branches including those deep in the interior of the crown that would be fully shaded. There is no light-based filtering.
- All leaf tips advance at the same rate as branch tips; there is no vigor or priority ordering.

---

## Rotation Utility (`_twist_axis`)

Implements **Rodrigues' rotation formula**:

```
rotate(axis, around, angle) =
    axis·cos(a)  +  (around × axis)·sin(a)  +  around·(around·axis)·(1 − cos(a))
```

Used for both the per-child spawn-twist and the inter-child `branch_dir` advance.

---

## Termination

Growth stops when `total_voxels >= MAX_VOXELS` (5 000). Both `_grow` and `_step_tip` check this guard before doing any work. The seed voxel counts as 1 toward this limit.

---

## Seed

A single tip is created at `(0.5, 0.0, 0.5)` growing straight up (`dir = (0, 1, 0)`). Its initial `branch_dir` is `(0, cos(50°), sin(50°))` — 50° from vertical in the Y-Z plane.

---

## Known Issues

### Branches growing downward or into the ground

`BRANCH_ANGLE` is fixed and applied symmetrically around the parent axis. When a parent branch is already growing at a shallow or downward angle (which can happen after two or three generations of branching), its children inherit directions that cross below the horizontal plane. Nothing in the current model checks whether a new direction has a negative Y component.

### Branches merging with the trunk

The `grace` period (5 ticks) is the only mechanism preventing a new child from immediately colliding with its parent's voxels. If the child's direction curves back toward the trunk, grace may expire before the child has moved far enough away.

### All tips grow at the same rate

Every living tip advances exactly one Euclidean unit per tick regardless of depth, resource availability, or shading. In a real tree, deeper or shaded branches grow more slowly and are eventually suppressed. Without a differential growth rate, the crown fills uniformly rather than developing a believable hierarchy.

### No energy model

Leaves currently produce no energy. The pipe-model thickening uses raw tip count as a proxy, but there is no resource that flows from leaves down to the root and back up. This means:
- Shaded inner leaves have the same "value" as exposed outer ones.
- There is no basis for preferring or pruning branches.
- The tree cannot run out of resources.

### No pruning of shaded or interior leaves

Leaves are spawned on every radius-1 segment, including those that are deep inside the crown and would receive no light. Without energy flow or a light ray-cast, these leaves are never removed and consume a disproportionate fraction of `MAX_VOXELS`.

---

## Missing Features

### Gravitropism

**What is missing:** No gravitropic correction to `dir` is applied during growth or at branch events. Branch directions are set once at spawn and never updated.

**Design sketch:**

- Add a `tropism_strength: float` field to `GrowthTip`.
- In `_step_tip`, after advancing `float_pos`, apply:
  ```
  tip.dir = (tip.dir + Vector3(0, k_g, 0) * tip.tropism_strength).normalized()
  ```
- `k_g` ≈ 0.1 for a mild upward bias. Tune per depth: trunk = 0, depth-1 = 0.05, deeper = 0.15.
- Add a **floor guard**: if `tip.dir.y < -0.1` after a branch event, reflect the Y component.

**Biological basis:** Negative gravitropism (auxin-driven, reaction wood). Modelled in L-systems via a tropism vector `T = (0,1,0)` added to the turtle heading each step (Prusinkiewicz & Lindenmayer 1990, §2.6).

---

### Energy model and resource flow

**What is missing:** Leaves do not produce energy; there is no resource flowing from leaves down the skeleton to the root.

**Design sketch:**

- Each leaf voxel with unobstructed upward view contributes `E_leaf` per tick to the branch segment it is attached to.
- Energy flows basipetally: each tick, a segment's stored energy = its own leaf contribution + sum of children's forwarded energy, minus a maintenance cost proportional to `voxels.size()`.
- Branch tips draw vigor from their segment's available energy. Tips below `VIGOR_MIN` for `K` consecutive ticks die.
- Replace raw `tip_count` in the thickening formula with a leaf-area proxy (total live leaf voxels above the segment).

**Biological basis:** Pipe model (Shinozaki 1964), bud vigor model (Palubicki et al. SIGGRAPH 2009).

---

### Pruning

**What is missing:** Tips die only on collision. Branches with no light and no energy contribution continue occupying voxels forever.

**Design sketch:**

- **Tip death by starvation:** vigor computed from energy flow; tips below threshold die.
- **Branch shedding:** segments with no living descendant tips for `N_dead` ticks have their voxels cleared.
- The energy model above is a prerequisite.

---

### Roots

**What is missing:** Growth begins at Y=0 and only goes upward. No underground root system.

**Design sketch:** Mirror of shoot system with positive gravitropism (`dir.y` bias downward). Separate root voxel type (value 3) for distinct rendering.

---

### Differential growth rate

**What is missing:** All tips advance at the same rate. High-vigor branches near the top of the crown should outpace weak interior ones.

**Design sketch:** Each tick, instead of stepping every tip once, weight step probability by `vigor`. Tips with vigor above a threshold step; others may skip ticks or grow at fractional speed.

---

## References

- Prusinkiewicz & Lindenmayer (1990) — *The Algorithmic Beauty of Plants*. L-system formalism; tropism vector (§2.6).
- Runions et al. (2007) — *Modeling Trees with a Space Colonization Algorithm*. EG Natural Phenomena workshop.
- Palubicki et al. (2009) — *Self-organizing Tree Models for Image Synthesis*. SIGGRAPH 2009. Bud vigor, resource flow, apical control.
- Shinozaki et al. (1964) — Original pipe model: cross-section area ∝ leaf area above.
- Douady & Couder (1992) — Physical basis of the golden angle in phyllotaxis.
