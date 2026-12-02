extends SkeletonModifier3D
## Poses layered on top of THETA's AnimationTree:
##   - aiming: the right arm points exactly at the aim target, in any pose
##   - riding: seated on the bike, hands on the grips and feet on the pegs (IK), leaning with it
## Created by theta_animator.gd. Everything here is in skeleton space (facing +Z, +X = her left).

## Set by theta_animator.gd every frame.
var aim_weight := 0.0
var aim_point := Vector3.ZERO        # world
var ride_weight := 0.0               # 0 = normal animation, 1 = on the bike

## Set by the player while riding.
var lean := 0.0                      # -1 right .. 1 left
var tuck := 0.0                      # 0 relaxed .. 1 flat behind the tank (speed / boost)
var sit_up := 0.0                    # braking
var stand := 0.0                     # airborne: up on the pegs
var shake := 0.0                     # engine / road vibration

# Contact points, measured on chainbike.glb at Bike.SIZE 2 (skeleton space = bike space
# turned 180 degrees) and scaled if the bike size changes. On the big bike she sits in the
# dip at the front of the seat, against the tank, so she can reach the bars.
const _K := Bike.SIZE / 2.0
const SEAT := Vector3(0, 0.97, 0.24) * _K           # hips, up against the tank (seat surface is ~0.8 here)
const GRIP := Vector3(0.65, 0.95, 1.13) * _K        # left bar end (bar is at y 0.91-0.97); mirrored for the right
const BAR_INNER := 0.4 * _K                         # hands slide in along the bar to here if the ends are out of reach
const PEG := Vector3(0.44, 0.3, -0.56) * _K         # left ankle: ball of the foot on the rear-set footpeg (plate at 0.45, 0.15, -0.52)
const SPINE := ["DEF-spine.001", "DEF-spine.002", "DEF-spine.003"]
const NECK := ["DEF-spine.004", "DEF-spine.005"]

var _t := 0.0
var _ids := {}
var _fingers := []


func _process_modification_with_delta(delta: float) -> void:
	_t += delta
	var sk := get_skeleton()
	if sk == null:
		return
	if ride_weight > 0.001:
		_ride(sk)
	if aim_weight > 0.001:
		_aim(sk)


func _id(sk: Skeleton3D, bone: String) -> int:
	if not _ids.has(bone):
		_ids[bone] = sk.find_bone(bone)
	return _ids[bone]


# ---------------------------------------------------------------- aiming

func _aim(sk: Skeleton3D) -> void:
	var upper := _id(sk, "DEF-upper_arm.R")
	var hand := _id(sk, "DEF-hand.R")
	if upper < 0 or hand < 0:
		return
	var inv := sk.global_transform.affine_inverse()
	var shoulder := sk.get_bone_global_pose(upper).origin
	var dir := (inv * aim_point - shoulder).normalized()
	var before := _save(sk, ["DEF-upper_arm.R", "DEF-upper_arm.R.001", "DEF-forearm.R", "DEF-forearm.R.001", "DEF-hand.R"])
	_point(sk, upper, _id(sk, "DEF-forearm.R"), dir)
	_point(sk, _id(sk, "DEF-forearm.R"), hand, dir)
	var g := sk.get_bone_global_pose(hand)
	_set_global_basis(sk, hand, Basis(Quaternion(g.basis.y.normalized(), dir)) * g.basis)
	_blend_back(sk, before, aim_weight)


# ---------------------------------------------------------------- riding

func _ride(sk: Skeleton3D) -> void:
	var bones: Array = ["DEF-spine"] + SPINE + NECK
	for s in [".L", ".R"]:
		for b in ["DEF-shoulder", "DEF-upper_arm", "DEF-forearm", "DEF-hand", "DEF-thigh", "DEF-shin", "DEF-foot", "DEF-toe"]:
			bones.append(b + s)
		for b in ["DEF-upper_arm", "DEF-forearm", "DEF-thigh", "DEF-shin"]:
			bones.append(b + s + ".001")
	var before := _save(sk, bones)
	for f in _finger_bones(sk):
		before[f] = sk.get_bone_pose_rotation(f)
	var hips := _id(sk, "DEF-spine")
	var hips_before := sk.get_bone_pose_position(hips)
	for b in bones:
		var i := _id(sk, b)
		if i >= 0:
			sk.set_bone_pose_rotation(i, sk.get_bone_rest(i).basis.get_rotation_quaternion())

	# Hips: on the seat, sliding to the inside of the turn; off the seat in the air.
	var buzz := sin(_t * 47.0) * 0.004 * shake
	var hip_pos := SEAT + Vector3(lean * 0.13, stand * 0.16 + buzz - absf(lean) * 0.02, tuck * -0.04 + stand * 0.05)
	var pitch := 0.64 + tuck * 0.16 - sit_up * 0.18 + stand * 0.06   # forward bend; ~0.64 puts her shoulders within reach of the bars
	var hip_rot := Basis(Vector3.UP, lean * 0.22) * Basis(Vector3.BACK, -lean * 0.16) * Basis(Vector3.RIGHT, pitch * 0.55)
	var parent := sk.get_bone_parent(hips)
	var pg := sk.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
	sk.set_bone_pose_position(hips, pg.affine_inverse() * hip_pos)
	_set_global_basis(sk, hips, hip_rot * sk.get_bone_global_rest(hips).basis)

	# Spine: bends over the tank and into the turn.
	for b in SPINE:
		var i := _id(sk, b)
		var rot := Basis(Vector3.BACK, -lean * 0.11) * Basis(Vector3.UP, lean * 0.05) * Basis(Vector3.RIGHT, pitch * 0.42)
		_set_global_basis(sk, i, rot * sk.get_bone_global_pose(i).basis)
	# Head: looks up the road, stays level with the horizon and turns into the corner.
	for b in NECK:
		var i := _id(sk, b)
		var rot := Basis(Vector3.UP, lean * 0.2) * Basis(Vector3.BACK, lean * 0.3) * Basis(Vector3.RIGHT, -pitch * 0.8)
		_set_global_basis(sk, i, rot * sk.get_bone_global_pose(i).basis)

	# Fingers wrapped around the grips.
	for bone in _finger_bones(sk):
		var curl := 0.35 if sk.get_bone_name(bone).contains("thumb") else 0.95
		sk.set_bone_pose_rotation(bone, sk.get_bone_rest(bone).basis.get_rotation_quaternion() * Quaternion(Vector3.RIGHT, curl))

	for side in [1.0, -1.0]:
		var s := ".L" if side > 0.0 else ".R"
		# Leg: the inside knee drops out toward the ground, the outside one grips the tank.
		var inside := clampf(lean * side, 0.0, 1.0)
		var peg := Vector3(PEG.x * side, PEG.y, PEG.z)
		var knee_pole := Vector3(side * (0.4 + inside * 1.3), 0.3 - inside * 0.3, 1.0)
		_two_bone(sk, "DEF-thigh" + s, "DEF-shin" + s, "DEF-foot" + s, peg, knee_pole)
		var foot := _id(sk, "DEF-foot" + s)
		_set_global_basis(sk, foot, Basis(Vector3.UP, side * (0.1 + inside * 0.3)) * Basis(Vector3.RIGHT, 0.35) * sk.get_bone_global_rest(foot).basis)
		# Arm: hand on the grip, elbow out and down.
		var hand := _id(sk, "DEF-hand" + s)
		var wrist := _bar_wrist(sk, s, side)
		_two_bone(sk, "DEF-upper_arm" + s, "DEF-forearm" + s, "DEF-hand" + s, wrist, Vector3(side * 1.0, -0.15, -0.3))   # elbows out, clear of the tank
		var g := sk.get_bone_global_pose(hand)
		var fingers := Vector3(-side * 0.1, -0.35, 1.0).normalized()
		_set_global_basis(sk, hand, Basis(Quaternion(g.basis.y.normalized(), fingers)) * g.basis)

	if ride_weight < 0.999:
		_blend_back(sk, before, ride_weight)
		sk.set_bone_pose_position(hips, hips_before.lerp(sk.get_bone_pose_position(hips), ride_weight))


## Where the wrist goes: on the bar as far out toward the grip as her arm reaches.
func _bar_wrist(sk: Skeleton3D, s: String, side: float) -> Vector3:
	var shoulder := sk.get_bone_global_pose(_id(sk, "DEF-upper_arm" + s)).origin
	var elbow := sk.get_bone_global_pose(_id(sk, "DEF-forearm" + s)).origin
	var hand := sk.get_bone_global_pose(_id(sk, "DEF-hand" + s)).origin
	var reach := (shoulder.distance_to(elbow) + elbow.distance_to(hand)) * 0.96
	var wrist := Vector3.ZERO
	for i in 9:
		var x := lerpf(GRIP.x, BAR_INNER, i / 8.0)
		wrist = Vector3(x * side + side * 0.01, GRIP.y + 0.05, GRIP.z - 0.09)
		if shoulder.distance_to(wrist) <= reach:
			break
	return wrist


# ---------------------------------------------------------------- helpers

func _finger_bones(sk: Skeleton3D) -> Array:
	if _fingers.is_empty():
		for i in sk.get_bone_count():
			var n := sk.get_bone_name(i)
			if n.begins_with("DEF-f_") or n.begins_with("DEF-thumb"):
				_fingers.append(i)
	return _fingers


func _save(sk: Skeleton3D, bones: Array) -> Dictionary:
	var out := {}
	for b in bones:
		var i := _id(sk, b)
		if i >= 0:
			out[i] = sk.get_bone_pose_rotation(i)
	return out


func _blend_back(sk: Skeleton3D, before: Dictionary, weight: float) -> void:
	if weight >= 0.999:
		return
	for i in before:
		sk.set_bone_pose_rotation(i, (before[i] as Quaternion).slerp(sk.get_bone_pose_rotation(i), weight))


func _set_global_basis(sk: Skeleton3D, bone: int, b: Basis) -> void:
	var parent := sk.get_bone_parent(bone)
	var pb := sk.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY
	sk.set_bone_pose_rotation(bone, (pb.inverse() * b.orthonormalized()).get_rotation_quaternion())


## Swings a bone so that `tip` (a descendant) lies along dir.
func _point(sk: Skeleton3D, bone: int, tip: int, dir: Vector3) -> void:
	var g := sk.get_bone_global_pose(bone)
	var cur := (sk.get_bone_global_pose(tip).origin - g.origin).normalized()
	if cur.length_squared() < 0.5 or dir.length_squared() < 0.5:
		return
	_set_global_basis(sk, bone, Basis(Quaternion(cur, dir)) * g.basis)


func _two_bone(sk: Skeleton3D, a_name: String, b_name: String, c_name: String, target: Vector3, pole: Vector3) -> void:
	var a := _id(sk, a_name)
	var b := _id(sk, b_name)
	var c := _id(sk, c_name)
	var pa := sk.get_bone_global_pose(a).origin
	var pb := sk.get_bone_global_pose(b).origin
	var pc := sk.get_bone_global_pose(c).origin
	var l1 := pa.distance_to(pb)
	var l2 := pb.distance_to(pc)
	var to := target - pa
	var d := clampf(to.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.005)
	var dir := to.normalized()
	var bend := pole.slide(dir).normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var joint := pa + dir * l1 * cos_a + bend * l1 * sqrt(1.0 - cos_a * cos_a)
	_point(sk, a, b, (joint - pa).normalized())
	_point(sk, b, c, (pa + dir * d - sk.get_bone_global_pose(b).origin).normalized())
