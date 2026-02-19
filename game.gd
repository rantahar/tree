extends Node3D

@onready var terrain: VoxelTerrain = $VoxelTerrain


const MAX_VOXELS := 5000  # stop growing after this many voxels (including seed)


# Growth rule. Tip grows N steps, then branches in b branches.
# Branches deviate from the parent direction by a fixed angle, and from each other
# by a rotation around the parent direction.
const N := 15.0    # euclidean distance between branching events
const BRANCH_ANGLE := 50.0  # degrees a new branch deviates from its parent direction
const B := 3      # branches per branching event
const TWIST := 120.0  # degrees to rotate branch_axis around growth dir at each branch event
const BRANCH_TWIST := 90.0  # degrees to rotate a new branch immediately after spawning
const TIPS_PER_RADIUS := 20   # radius = ceil(tip_count / TIPS_PER_RADIUS); 1-3 tips → r1, 4-6 → r2, etc.
const MAX_SEGMENT_RADIUS := 5 # cap to prevent runaway trunk thickening
const BRANCH_DISTANCE := 10.0  # distance within a segment where the branch junction is marked (must be < N)
const GRAVITROPISM := 0.02     # upward bias added to shoot dir each tick (antigravitropism)

const LEAF_RATE := 4.0          # euclidean distance between leaf spawns on radius-1 branches
const LEAF_SPINE_LENGTH := 2     # wood voxels in the leaf spine
const LEAF_VOXEL_THICKNESS := 2  # leaf voxels on each side of the spine (blade half-width)
const LEAF_GOLDEN_ANGLE := 137.508  # phyllotaxis golden angle (degrees)

# Root growth parameters — all tunable from here
const ROOT_N := 10.0              # euclidean distance between root branching events
const ROOT_BRANCH_ANGLE := 65.0  # degrees a new root branch deviates from its parent
const ROOT_B := 4                # root branches per branching event
const ROOT_TWIST := 120.0         # degrees to rotate root branch_dir around growth dir per event
const ROOT_BRANCH_TWIST := 0.0  # degrees to rotate a new root branch immediately after spawning
const ROOT_TIPS_PER_RADIUS := 40 # roots thicken more slowly (need more tips per radius unit)
const ROOT_MAX_SEGMENT_RADIUS := 2
const ROOT_BRANCH_DISTANCE := 6.0
const ROOT_INITIAL_TIPS := 4     # number of root tips spawned from seed (spread evenly around)
const ROOT_INITIAL_DOWNWARD := 0  # y-component before normalising (gentle initial downward tilt)
const ROOT_GRAVITROPISM := 0.02  # downward bias added to dir each tick
const ROOT_MIN_Y := -5.0        # roots die below this Y (no oxygen)
const ROOT_MAX_Y := 0.0          # roots die above this Y (above ground)

class GrowthTip:
	var float_pos: Vector3    # continuous tip position in euclidean space
	var last_voxel: Vector3i  # last voxel successfully filled
	var dir: Vector3          # unit growth direction
	var dist: float = 0.0     # euclidean distance since last branch
	var grace: float = 5.0    # ignore collisions for this many steps after spawning
	var branch_dir: Vector3   # unit vector at BRANCH_ANGLE from dir; direction the next child will grow
	var depth: int = 0
	var branch_count: int = 0  # how many times this tip has branched
	var segment: BranchSegment  # the segment this tip is currently extending
	var branch_voxel: Vector3i = Vector3i.ZERO  # segment voxel where the branch junction will be
	var branch_seg_idx: int = -1                 # index in segment.voxels at the junction; -1 = not yet set
	# leaf fields
	var leaf_dist: float = 0.0  # distance since last leaf spawn (used by normal radius-1 tips)
	var leaf_index: int = 0     # phyllotaxis counter: angle = leaf_index × LEAF_GOLDEN_ANGLE
	var is_leaf: bool = false   # true → this is a leaf tip (spine + leaf voxels), not a branch tip
	var spine_left: int = 0     # leaf tips only: wood spine voxels still to place
	var tick: int = 0           # leaf tips only: counts steps since this tip started
	var spine_voxels: Array[Vector3i] = []  # leaf tips only: spine positions in order of placement
	var is_root: bool = false   # true → this is a root tip growing sideways/below ground

class BranchSegment:
	var voxels: Array[Vector3i] = []     # voxels placed by the owning tip, in order
	var parent: BranchSegment            # null for root segment
	var children: Array[BranchSegment] = []
	var tip_count: int = 1               # living tips in subtree (this segment + all descendants)
	var radius: int = 1                  # current rendered radius (1 = single voxel)
	var dir: Vector3 = Vector3.UP        # growth direction for cross-section orientation
	var is_root: bool = false            # true → uses root thickening params and root voxel type
	var voxel_type: int = 1              # voxel type to paint: 1=wood, 3=root

var voxel_tool: VoxelTool
var tips: Array[GrowthTip] = []
var total_voxels := 1   # seed counts as 1
var root_segment: BranchSegment


func _ready() -> void:
	_setup_sky()
	_setup_terrain()


func _setup_sky() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.08, 0.37, 0.73)
	sky_mat.sky_horizon_color = Color(0.56, 0.75, 0.94)
	sky_mat.ground_horizon_color = Color(0.56, 0.75, 0.94)
	sky_mat.ground_bottom_color = Color(0.2, 0.17, 0.13)

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.5

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)


func _setup_terrain() -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.28, 0.12)

	var library := VoxelBlockyLibrary.new()
	var air := VoxelBlockyModelEmpty.new()
	var wood := VoxelBlockyModelCube.new()
	wood.set_material_override(0, mat)

	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.albedo_color = Color(0.15, 0.55, 0.10)
	var leaf_model := VoxelBlockyModelCube.new()
	leaf_model.set_material_override(0, leaf_mat)

	var root_mat := StandardMaterial3D.new()
	root_mat.albedo_color = Color(0.30, 0.15, 0.05)
	var root_model := VoxelBlockyModelCube.new()
	root_model.set_material_override(0, root_mat)

	library.models = [air, wood, leaf_model, root_model]  # 0=air, 1=wood, 2=leaf, 3=root
	library.bake()

	var mesher := VoxelMesherBlocky.new()
	mesher.library = library

	terrain.mesher = mesher
	terrain.generator = load("res://single_voxel_generator.gd").new() as VoxelGenerator
	terrain.bounds = AABB(Vector3(-32, -8, -32), Vector3(64, 256, 64))

	voxel_tool = terrain.get_voxel_tool()
	voxel_tool.channel = VoxelBuffer.CHANNEL_TYPE

	var seed_tip := GrowthTip.new()
	seed_tip.float_pos = Vector3(0.5, 0.0, 0.5)
	seed_tip.last_voxel = Vector3i(0, 0, 0)
	seed_tip.dir = Vector3(0.0, 1.0, 0.0)
	var _ba_rad := deg_to_rad(BRANCH_ANGLE)
	seed_tip.branch_dir = Vector3(0.0, cos(_ba_rad), sin(_ba_rad))
	var seed_seg := BranchSegment.new()
	seed_seg.parent = null
	seed_seg.dir = seed_tip.dir
	seed_seg.tip_count = 1
	seed_seg.radius = 1
	seed_tip.segment = seed_seg
	root_segment = seed_seg
	tips.append(seed_tip)

	# Spawn ROOT_INITIAL_TIPS root tips growing sideways from the seed.
	var rba_rad := deg_to_rad(ROOT_BRANCH_ANGLE)
	for ri in range(ROOT_INITIAL_TIPS):
		var angle := deg_to_rad(float(ri) * 360.0 / float(ROOT_INITIAL_TIPS))
		var rdx := cos(angle)
		var rdz := sin(angle)
		var root_dir := Vector3(rdx, -ROOT_INITIAL_DOWNWARD, rdz).normalized()
		# Perpendicular in the horizontal plane, 90° from root_dir.
		var perp := Vector3(-rdz, 0.0, rdx).normalized()
		var rt := GrowthTip.new()
		rt.float_pos = Vector3(0.5, 0.0, 0.5)
		rt.last_voxel = Vector3i(0, 0, 0)
		rt.dir = root_dir
		rt.is_root = true
		rt.grace = 5.0
		rt.branch_dir = (cos(rba_rad) * root_dir + sin(rba_rad) * perp).normalized()
		var rt_seg := BranchSegment.new()
		rt_seg.parent = root_segment
		rt_seg.dir = root_dir
		rt_seg.tip_count = 1
		rt_seg.radius = 1
		rt_seg.is_root = true
		rt_seg.voxel_type = 3
		rt.segment = rt_seg
		root_segment.children.append(rt_seg)
		_propagate_tip_count(root_segment, 1)
		tips.append(rt)

	var timer := Timer.new()
	timer.wait_time = 0.5  # 2 ticks/second — slow enough to observe growth and support leaves
	timer.autostart = false
	timer.timeout.connect(_grow)
	add_child(timer)
	timer.call_deferred("start")  # defer so terrain finishes initializing first


func _grow() -> void:
	if total_voxels >= MAX_VOXELS:
		return
	for tip in tips.duplicate():  # snapshot so newly-branched tips aren't stepped this tick
		_step_tip(tip)


func _propagate_tip_count(seg: BranchSegment, delta: int) -> void:
	var cursor: BranchSegment = seg
	while cursor != null:
		cursor.tip_count += delta
		_check_and_apply_thickening(cursor)
		var next := cursor.parent
		if cursor.is_root and next != null and not next.is_root:
			break  # root tip counts don't flow into shoot segments
		cursor = next


func _check_and_apply_thickening(seg: BranchSegment) -> void:
	var tpr   := ROOT_TIPS_PER_RADIUS if seg.is_root else TIPS_PER_RADIUS
	var max_r := ROOT_MAX_SEGMENT_RADIUS if seg.is_root else MAX_SEGMENT_RADIUS
	var new_radius := mini(ceili(float(seg.tip_count) / float(tpr)), max_r)
	new_radius = maxi(new_radius, 1)
	if new_radius <= seg.radius:
		return
	seg.radius = new_radius
	for v in seg.voxels:
		_paint_voxel_cross_section(v, seg.dir, new_radius, seg.voxel_type)


func _paint_voxel_cross_section(voxel_pos: Vector3i, dir: Vector3, radius: int, voxel_type: int = 1) -> void:
	if radius <= 1:
		return
	# Build two orthonormal vectors in the plane perpendicular to dir (Gram-Schmidt).
	var seed_axis := Vector3.RIGHT if abs(dir.dot(Vector3.RIGHT)) < 0.9 else Vector3.UP
	var u := (seed_axis - dir * dir.dot(seed_axis)).normalized()
	var w := dir.cross(u).normalized()
	var r := radius - 1  # extent of loop in each direction
	for du in range(-r, r + 1):
		for dw in range(-r, r + 1):
			if absi(du) + absi(dw) < radius:  # Manhattan disk → blocky plus shape
				var offset := Vector3i(
					roundi(float(du) * u.x + float(dw) * w.x),
					roundi(float(du) * u.y + float(dw) * w.y),
					roundi(float(du) * u.z + float(dw) * w.z)
				)
				if offset == Vector3i.ZERO:
					continue  # center already placed by the tip
				var target := voxel_pos + offset
				if voxel_type == 3 and target.y > ROOT_MAX_Y:
					continue  # don't paint root voxels above ground
				if voxel_tool.get_voxel(target) == 0:  # only paint air voxels
					voxel_tool.set_voxel(target, voxel_type)


func _step_tip(tip: GrowthTip) -> void:
	if tip.is_leaf:
		_step_leaf_tip(tip)
		return
	if tip.is_root and (tip.float_pos.y > ROOT_MAX_Y or tip.float_pos.y < ROOT_MIN_Y):
		_propagate_tip_count(tip.segment, -1)
		tips.erase(tip)
		return
	if total_voxels >= MAX_VOXELS:
		return

	# Gravitropism: roots drift down, shoots drift up.
	if tip.is_root:
		tip.dir = (tip.dir + Vector3(0.0, -ROOT_GRAVITROPISM, 0.0)).normalized()
	else:
		tip.dir = (tip.dir + Vector3(0.0, GRAVITROPISM, 0.0)).normalized()

	var eff_n  := ROOT_N if tip.is_root else N
	var eff_bd := ROOT_BRANCH_DISTANCE if tip.is_root else BRANCH_DISTANCE
	var vtype  := 3 if tip.is_root else 1

	tip.float_pos += tip.dir  # dir is unit vector → 1 euclidean unit/tick
	if tip.is_root and (tip.float_pos.y > ROOT_MAX_Y or tip.float_pos.y < ROOT_MIN_Y):
		_propagate_tip_count(tip.segment, -1)
		tips.erase(tip)
		return
	tip.dist += 1.0
	tip.grace = maxf(0.0, tip.grace - 1.0)
	# Mark branch junction the first time dist crosses eff_bd.
	# tip.last_voxel is always the last voxel added to segment.voxels, so branch_seg_idx is valid.
	if tip.branch_seg_idx == -1 and tip.dist >= eff_bd \
			and not tip.segment.voxels.is_empty():
		tip.branch_voxel = tip.last_voxel
		tip.branch_seg_idx = tip.segment.voxels.size() - 1
	var target := Vector3i(floori(tip.float_pos.x), floori(tip.float_pos.y), floori(tip.float_pos.z))
	if target == tip.last_voxel:
		if tip.dist >= eff_n:
			_branch(tip)
		return
	# Build a random shortest path from last_voxel to target (one axis step at a time).
	# Diagonal jumps (2-3 axes change) get a random intermediate voxel to keep the branch connected.
	var diff := target - tip.last_voxel
	var axes: Array[int] = []
	for i in range(3):
		if diff[i] != 0:
			axes.append(i)
	axes.shuffle()
	var current := tip.last_voxel
	for axis in axes:
		current[axis] += diff[axis]
		if total_voxels >= MAX_VOXELS:
			tip.float_pos -= tip.dir
			tip.dist -= 1.0
			return
		var existing := voxel_tool.get_voxel(current)
		var is_solid := (existing == 1) if not tip.is_root else (existing == 1 or existing == 3)
		if is_solid:
			if tip.grace > 0.0:
				continue  # skip this voxel during grace period
			print("COLLISION depth=%d branch#=%d pos=%v dir=%v dist=%.1f collided_at=%v" % [tip.depth, tip.branch_count, tip.float_pos, tip.dir, tip.dist, current])
			_propagate_tip_count(tip.segment, -1)
			tips.erase(tip)  # collided with existing branch/root, tip dies
			return
		voxel_tool.set_voxel(current, vtype)
		if voxel_tool.get_voxel(current) != vtype:
			tip.float_pos -= tip.dir  # undo, retry next tick
			tip.dist -= 1.0
			return
		tip.last_voxel = current
		total_voxels += 1
		tip.segment.voxels.append(current)
		if tip.segment.radius > 1:
			_paint_voxel_cross_section(current, tip.segment.dir, tip.segment.radius, tip.segment.voxel_type)
	# Leaf spawning: only on thin (radius-1) non-root branches
	if not tip.is_root and tip.segment.radius == 1:
		tip.leaf_dist += 1.0
		if tip.leaf_dist >= LEAF_RATE:
			tip.leaf_dist = 0.0
			_spawn_leaf(tip)

	if tip.dist >= eff_n:
		_branch(tip)


func _branch(tip: GrowthTip) -> void:
	tip.dist = 0.0
	tip.branch_count += 1
	var d := tip.dir

	# Select constants based on whether this is a root or shoot tip.
	var eff_ba          := ROOT_BRANCH_ANGLE if tip.is_root else BRANCH_ANGLE
	var eff_b           := ROOT_B if tip.is_root else B
	var eff_twist       := ROOT_TWIST if tip.is_root else TWIST
	var eff_branch_twist := ROOT_BRANCH_TWIST if tip.is_root else BRANCH_TWIST
	var ba_rad          := deg_to_rad(eff_ba)
	var vtype           := 3 if tip.is_root else 1

	if not tip.is_root:
		print("BRANCH depth=%d branch#=%d dir=%v branch_dir=%v" % [tip.depth, tip.branch_count, d, tip.branch_dir])
		assert(abs(tip.branch_dir.length() - 1.0) < 0.001, "branch_dir not unit at entry")
		assert(abs(d.length() - 1.0) < 0.001, "dir not unit at entry")
		var angle_bd := rad_to_deg(acos(clampf(d.dot(tip.branch_dir), -1.0, 1.0)))
		print("  angle(dir, branch_dir)=%.2f deg (should be %.2f)" % [angle_bd, eff_ba])

	# Fallback: if junction was never marked (only if BRANCH_DISTANCE >= N), treat tip as junction.
	if tip.branch_seg_idx == -1:
		tip.branch_seg_idx = tip.segment.voxels.size() - 1
		tip.branch_voxel = tip.last_voxel
	var branch_voxel := tip.branch_voxel  # save before reset below

	# Split the current segment at the branch junction.
	# Voxels [0..branch_seg_idx] stay in old_seg (the junction node).
	# Voxels [branch_seg_idx+1..end] move to ext_seg (trunk continuation above the junction).
	# The parent tip was already counted in old_seg's tip_count (and all its ancestors);
	# moving it into ext_seg keeps that count consistent — no propagation needed.
	var old_seg := tip.segment
	var ext_seg := BranchSegment.new()
	ext_seg.parent = old_seg
	ext_seg.dir = tip.dir
	ext_seg.tip_count = 1   # the continuing parent tip
	ext_seg.radius = 1
	ext_seg.is_root = tip.is_root
	ext_seg.voxel_type = vtype
	var split_at := tip.branch_seg_idx + 1
	ext_seg.voxels = old_seg.voxels.slice(split_at)
	old_seg.voxels = old_seg.voxels.slice(0, split_at)
	old_seg.children.append(ext_seg)
	tip.segment = ext_seg

	# Reset junction tracking for the next growth cycle.
	tip.branch_voxel = Vector3i.ZERO
	tip.branch_seg_idx = -1

	# Apply eff_branch_twist to the parent so that the branches alternate directions for B > 1.
	tip.dir = _twist_axis(tip.dir, d, eff_branch_twist)

	for k in range(eff_b):
		var b := tip.branch_dir  # invariant: angle(b, d) == eff_ba

		# Component of parent dir d in the plane perpendicular to b.
		var d_proj := d - b * b.dot(d)
		if not tip.is_root:
			print("  k=%d b=%v d_proj_len=%.4f" % [k, b, d_proj.length()])
		assert(d_proj.length() > 0.0001, "d is parallel to b — ortho undefined")
		var ortho := d_proj.normalized()

		var child := GrowthTip.new()
		child.float_pos = Vector3(branch_voxel) + Vector3(0.5, 0.5, 0.5)
		child.last_voxel = branch_voxel
		child.dir = b
		child.branch_dir = (cos(ba_rad) * b - sin(ba_rad) * ortho).normalized()
		child.depth = tip.depth + 1
		child.is_root = tip.is_root
		tips.append(child)

		# Twist the new branch immediately after spawning to alter its orientation.
		child.dir = _twist_axis(child.dir, child.dir, eff_branch_twist)
		child.branch_dir = _twist_axis(child.branch_dir, child.dir, eff_branch_twist)

		# Create a segment for this child; attach to old_seg (the pre-branch trunk segment).
		var child_seg := BranchSegment.new()
		child_seg.parent = old_seg
		child_seg.dir = child.dir
		child_seg.tip_count = 1  # this one new tip
		child_seg.radius = 1
		child_seg.is_root = tip.is_root
		child_seg.voxel_type = vtype
		old_seg.children.append(child_seg)
		child.segment = child_seg
		_propagate_tip_count(old_seg, 1)  # +1 up the trunk chain for each new tip

		var twisted := _twist_axis(b, d, eff_twist)
		if not tip.is_root:
			print("  twist: b=%v -> twisted=%v (dot=%.4f, should change)" % [b, twisted, b.dot(twisted)])
		assert(abs(twisted.length() - 1.0) < 0.001, "twisted not unit")

		# Twist parent's branch_dir by eff_twist around parent's growth direction.
		# For B > 1 this shifts the starting direction for the next child.
		tip.branch_dir = twisted

	if not tip.is_root:
		print("  parent branch_dir after=%v" % tip.branch_dir)
		print("  child.dir=%v child.branch_dir=%v" % [tips[-1].dir, tips[-1].branch_dir])


func _twist_axis(axis: Vector3, around: Vector3, angle_deg: float) -> Vector3:
	var a := deg_to_rad(angle_deg)
	return axis * cos(a) + around.cross(axis) * sin(a) + around * around.dot(axis) * (1.0 - cos(a))


func _spawn_leaf(parent: GrowthTip) -> void:
	# Build orthonormal basis perpendicular to parent's growth direction.
	var d := parent.dir
	var seed_ax := Vector3.RIGHT if abs(d.dot(Vector3.RIGHT)) < 0.9 else Vector3.UP
	var u := (seed_ax - d * d.dot(seed_ax)).normalized()
	var w := d.cross(u).normalized()

	# Golden-angle phyllotaxis: each leaf sprouts at a different angle around the branch.
	var angle := deg_to_rad(parent.leaf_index * LEAF_GOLDEN_ANGLE)
	var spine_dir := (cos(angle) * u + sin(angle) * w).normalized()
	parent.leaf_index += 1

	var leaf := GrowthTip.new()
	leaf.is_leaf = true
	leaf.float_pos = parent.float_pos
	leaf.last_voxel = parent.last_voxel
	leaf.dir = spine_dir
	leaf.spine_left = LEAF_SPINE_LENGTH
	leaf.segment = null  # leaf tips do not extend any BranchSegment
	tips.append(leaf)


func _step_leaf_tip(tip: GrowthTip) -> void:
	if total_voxels >= MAX_VOXELS:
		tips.erase(tip)
		return

	var d := tip.dir
	var u := d.cross(Vector3.UP).normalized() if abs(d.dot(Vector3.UP)) < 0.9 \
		else d.cross(Vector3.RIGHT).normalized()
	var side := Vector3i(roundi(u.x), roundi(u.y), roundi(u.z))

	# Expand leaf blade: at tick T, place voxels at width j from spine_voxels[T - j].
	# This creates a diagonal wave: each spine voxel expands one step outward per tick.
	if side != Vector3i.ZERO:
		for j in range(1, LEAF_VOXEL_THICKNESS + 1):
			var idx := tip.tick - j
			if idx >= 0 and idx < tip.spine_voxels.size():
				for s: Vector3i in [side * j, -side * j]:
					if total_voxels < MAX_VOXELS:
						var leaf_pos: Vector3i = tip.spine_voxels[idx] + s
						if voxel_tool.get_voxel(leaf_pos) == 0:
							voxel_tool.set_voxel(leaf_pos, 2)
							total_voxels += 1

	# End cap: grows forward from the last spine voxel, simultaneous with remaining blade expansion.
	if tip.spine_left == 0 and not tip.spine_voxels.is_empty():
		var forward := Vector3i(roundi(d.x), roundi(d.y), roundi(d.z))
		var cap_i := tip.tick - tip.spine_voxels.size() + 1
		if cap_i >= 1 and cap_i <= LEAF_VOXEL_THICKNESS and forward != Vector3i.ZERO:
			for j in range(-LEAF_VOXEL_THICKNESS, LEAF_VOXEL_THICKNESS + 1):
				if sqrt(float(cap_i * cap_i + j * j)) <= float(LEAF_VOXEL_THICKNESS):
					if total_voxels < MAX_VOXELS:
						var cap_pos: Vector3i = tip.spine_voxels[-1] + forward * cap_i + side * j
						if voxel_tool.get_voxel(cap_pos) == 0:
							voxel_tool.set_voxel(cap_pos, 2)
							total_voxels += 1

	# Advance spine one voxel (simultaneous with blade expansion above).
	if tip.spine_left > 0:
		tip.float_pos += tip.dir
		var pos := Vector3i(floori(tip.float_pos.x), floori(tip.float_pos.y), floori(tip.float_pos.z))
		if voxel_tool.get_voxel(pos) == 0:
			voxel_tool.set_voxel(pos, 1)
			total_voxels += 1
		tip.spine_voxels.append(pos)
		tip.last_voxel = pos
		tip.spine_left -= 1

	tip.tick += 1

	# Done when every spine voxel has been fully expanded to LEAF_VOXEL_THICKNESS.
	if tip.spine_left == 0 and tip.tick >= tip.spine_voxels.size() + LEAF_VOXEL_THICKNESS:
		tips.erase(tip)
