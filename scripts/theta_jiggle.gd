extends SkeletonModifier3D
## Soft-body jiggle for Theta's butt.
##
## The rig has no butt bones, so setup() adds one per cheek (children of the
## hips bone) and moves part of the hips' skin weight on the nearby body
## vertices onto them, with a smooth falloff. Each frame the cheek bones
## follow a spring-damper that lags behind the hips' world motion, so steps,
## landings and bumps make them bounce and settle.

const HIPS := "DEF-spine"
## Bones whose weight may move onto a cheek bone (thigh weight stays put so
## the lower curve still bends with the legs).
const SOURCES := ["DEF-spine", "DEF-pelvis.L", "DEF-pelvis.R"]
## Cheek centres in skeleton rest space (+X is her left, -Z is behind her).
const CENTRES := {"L": Vector3(0.085, 1.10, -0.10), "R": Vector3(-0.085, 1.10, -0.10)}
## Falloff radius of the soft region, and how much of it moves fully.
const RADIUS := 0.15
const CORE := 0.35
## Response along the hips' side, up and forward axes.
const AXIS_RESPONSE := Vector3(0.3, 1.0, 0.6)

@export var stiffness := 260.0
@export var damping := 9.0
## How strongly the hips' acceleration throws the cheeks around.
@export var response := 1.0
## Largest offset in metres.
@export var max_offset := 0.035

var _bones := {}
var _hips := -1
var _state := {}


## Adds the cheek bones and reweights the body mesh. Call before animating.
func setup(sk: Skeleton3D) -> void:
	_hips = sk.find_bone(HIPS)
	if _hips < 0:
		return
	var hips_rest := sk.get_bone_global_rest(_hips)
	for side in CENTRES:
		var bone_name: String = "JIG-butt." + side
		var b := sk.find_bone(bone_name)
		if b < 0:
			b = sk.add_bone(bone_name)
			sk.set_bone_parent(b, _hips)
			var local := hips_rest.affine_inverse() * Transform3D(hips_rest.basis, CENTRES[side])
			sk.set_bone_rest(b, local)
			sk.reset_bone_pose(b)
		_bones[side] = b
		# Spring frequencies differ a touch per side so they don't move in lockstep.
		_state[side] = {"o": Vector3.ZERO, "v": Vector3.ZERO, "k": 1.0 if side == "L" else 1.08}
	for mi in sk.get_children():
		if mi is MeshInstance3D and mi.skin and mi.mesh is ArrayMesh:
			_reweight(sk, mi)


func _reweight(sk: Skeleton3D, mi: MeshInstance3D) -> void:
	var skin: Skin = mi.skin.duplicate()
	var src := {}
	for i in skin.get_bind_count():
		if skin.get_bind_name(i) in SOURCES:
			src[i] = true
	if src.is_empty():
		return
	var slot := {}
	for side in _bones:
		slot[side] = skin.get_bind_count()
		skin.add_named_bind("JIG-butt." + side, sk.get_bone_global_rest(_bones[side]).affine_inverse())
	var old: ArrayMesh = mi.mesh
	var mesh := ArrayMesh.new()
	var touched := 0
	for s in old.get_surface_count():
		var arr := old.surface_get_arrays(s)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES]
		var w: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
		if bones.size() == v.size() * 4:
			for i in v.size():
				var p := v[i]
				var side := "L" if p.x >= 0.0 else "R"
				var d := p.distance_to(CENTRES[side])
				# Only the back of the body: fade out towards the hip bones' sides.
				var f := 1.0 - smoothstep(RADIUS * CORE, RADIUS, d)
				f *= smoothstep(-0.02, -0.08, p.z)
				if f <= 0.001:
					continue
				var moved := 0.0
				for j in 4:
					if src.has(bones[i * 4 + j]):
						var m := w[i * 4 + j] * f
						w[i * 4 + j] -= m
						moved += m
				if moved <= 0.001:
					continue
				var free := -1
				for j in 4:
					if w[i * 4 + j] <= 0.0001:
						free = j
						break
				if free < 0:
					# All four slots used: fold the lightest into the heaviest.
					var lo := 0
					var hi := 0
					for j in 4:
						if w[i * 4 + j] < w[i * 4 + lo]: lo = j
						if w[i * 4 + j] > w[i * 4 + hi]: hi = j
					w[i * 4 + hi] += w[i * 4 + lo]
					free = lo
				bones[i * 4 + free] = slot[side]
				w[i * 4 + free] = moved
				touched += 1
			arr[Mesh.ARRAY_BONES] = bones
			arr[Mesh.ARRAY_WEIGHTS] = w
		mesh.add_surface_from_arrays(old.surface_get_primitive_type(s), arr)
		mesh.surface_set_material(mesh.get_surface_count() - 1, old.surface_get_material(s))
		mesh.surface_set_name(mesh.get_surface_count() - 1, old.surface_get_name(s))
	if touched == 0:
		return
	mi.mesh = mesh
	mi.skin = skin


func _process_modification_with_delta(delta: float) -> void:
	var sk := get_skeleton()
	if sk == null or _hips < 0 or _bones.is_empty() or delta <= 0.0:
		return
	var to_world := sk.global_transform
	var hips := sk.get_bone_global_pose(_hips)
	var hips_world := (to_world * hips).basis
	var hips_rot := hips_world.orthonormalized()
	for side in _bones:
		var b: int = _bones[side]
		var st: Dictionary = _state[side]
		var anchor: Vector3 = to_world * (hips * sk.get_bone_rest(b).origin)
		if not st.has("p1"):
			st["p1"] = anchor
			st["p2"] = anchor
		var acc: Vector3 = (anchor - 2.0 * st["p1"] + st["p2"]) / (delta * delta)
		st["p2"] = st["p1"]
		st["p1"] = anchor
		# Teleports (respawn, mounting) shouldn't fling anything.
		if acc.length() > 400.0:
			acc = Vector3.ZERO
		# Mostly up/down bounce; sway and fore/aft are softer so steady
		# cornering doesn't just shove the cheeks to one side.
		acc = hips_rot * (hips_rot.inverse() * acc * AXIS_RESPONSE)
		var k: float = stiffness * st["k"]
		var o: Vector3 = st["o"]
		var v: Vector3 = st["v"]
		var steps := maxi(1, ceili(delta / 0.004))
		var h := delta / steps
		for i in steps:
			v += (-k * o - damping * v - acc * response) * h
			o += v * h
		if o.length() > max_offset:
			o = o.normalized() * max_offset
			v *= 0.5
		st["o"] = o
		st["v"] = v
		# Offset is in world space; move it into the hips' frame for the bone.
		var local := hips_world.inverse() * o
		var rest := sk.get_bone_rest(b)
		sk.set_bone_pose_position(b, rest.origin + local)
