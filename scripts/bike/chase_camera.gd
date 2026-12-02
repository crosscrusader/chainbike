class_name ChaseCamera
extends Camera3D
## Smooth chase camera. Every value it uses (position, look point, up vector,
## heading, FOV) is eased toward its target with frame-rate independent linear
## interpolation: value = lerp(value, target, 1 - exp(-rate * dt)).
##
## Cinematic mode (toggle with C) adds Ninja Gaiden style framing: when a Kaiju
## is near, the camera drops low and swings wide to frame both the bike and the
## beast; when airborne it swings to a side "hero" angle.

var target: Bike
var kaijus: Array = []
var cinematic := true

@export var follow_rate := 6.0
@export var look_rate := 10.0
@export var up_rate := 3.0
@export var heading_rate := 4.0

var _up := Vector3.UP
var _look := Vector3.ZERO
var _heading := Vector3.FORWARD
var _cine_w := 0.0
var _air_w := 0.0
var _shake := 0.0
var _side := 1.0


func _ready() -> void:
	fov = 70.0
	near = 0.1
	far = 1500.0


func snap() -> void:
	if target == null:
		return
	_heading = -target.global_transform.basis.z
	_up = Vector3.UP
	_look = target.global_position
	var k := _size()
	global_position = target.global_position - _heading * 7.0 * k + Vector3.UP * 2.5 * k
	look_at(_look, Vector3.UP)


## Start easing from wherever the camera is now (used when getting on the bike).
func begin_from_here() -> void:
	_heading = -target.global_transform.basis.z
	_up = Vector3.UP
	_look = global_position - global_basis.z * 4.0


## Distances below were tuned for the bike at SIZE 1; they grow with it, a bit less than
## proportionally so the bike still reads big on screen.
func _size() -> float:
	return 1.0 + (Bike.SIZE - 1.0) * 0.75


func shake(amount: float) -> void:
	_shake = maxf(_shake, amount)


static func _ease(rate: float, dt: float) -> float:
	return 1.0 - exp(-rate * dt)


func _physics_process(dt: float) -> void:
	if not current or target == null or not is_instance_valid(target):
		return
	var sk := _size()
	var b := target.global_transform.basis
	var bpos := target.global_position + b.y * 0.6 * Bike.SIZE

	# Up vector: lean partway toward the surface the bike rides on (walls!).
	var surf_up := target.ground_normal if target.air_time < 0.6 else Vector3.UP
	var want_up := Vector3.UP.lerp(surf_up, 0.7).normalized()
	_up = _up.lerp(want_up, _ease(up_rate, dt)).normalized()

	# Heading: follow velocity when moving, else the bike's nose.
	var v := target.linear_velocity
	var v_flat := v - _up * v.dot(_up)
	var nose := -b.z
	nose = nose - _up * nose.dot(_up)
	var want_heading := v_flat if v_flat.length() > 4.0 else nose
	if want_heading.length() > 0.01:
		_heading = _heading.lerp(want_heading.normalized(), _ease(heading_rate, dt))
		_heading = (_heading - _up * _heading.dot(_up))
		if _heading.length() < 0.01:
			_heading = nose
		_heading = _heading.normalized()

	var spd := v.length()
	var dist := 6.5 * sk + spd * 0.06
	var height := 2.0 * sk + spd * 0.015
	var desired := bpos - _heading * dist + _up * height
	var look := bpos + _heading * (3.0 * sk + spd * 0.08) + _up * 1.3 * sk   # keeps the crosshair above her head
	var side_vec := _heading.cross(_up).normalized()

	# ---- Cinematic framing ----
	var kaiju_pos := Vector3.ZERO
	var kaiju_w := 0.0
	if cinematic:
		var best := 55.0
		for kj in kaijus:
			if is_instance_valid(kj) and not kj.dead:
				var hp: Vector3 = kj.head_position()
				var d := hp.distance_to(bpos)
				if d < best:
					best = d
					kaiju_pos = hp
		if best < 55.0:
			kaiju_w = smoothstep(55.0, 25.0, best)
	_cine_w = lerpf(_cine_w, kaiju_w, _ease(1.5, dt))
	if _cine_w > 0.01 and kaiju_pos != Vector3.ZERO:
		# Put the camera on the side away from the Kaiju, low, looking up at it.
		var want_side := -signf(side_vec.dot(kaiju_pos - bpos))
		if want_side == 0.0:
			want_side = 1.0
		_side = lerpf(_side, want_side, _ease(1.0, dt))
		var c_pos := bpos - _heading * dist * 0.7 + side_vec * _side * 7.0 * sk + _up * 0.8 * sk
		var c_look := bpos.lerp(kaiju_pos, 0.45)
		desired = desired.lerp(c_pos, _cine_w)
		look = look.lerp(c_look, _cine_w)

	var air := 1.0 if (cinematic and target.air_time > 0.35 and spd > 10.0) else 0.0
	_air_w = lerpf(_air_w, air, _ease(2.0, dt))
	if _air_w > 0.01:
		var a_pos := bpos + side_vec * 8.0 * sk - _heading * 2.0 * sk - _up * 0.5 * sk
		desired = desired.lerp(a_pos, _air_w * 0.8)
		look = look.lerp(bpos, _air_w * 0.6)

	# ---- Smooth (lerp) toward the targets ----
	var new_pos := global_position.lerp(desired, _ease(follow_rate, dt))
	_look = _look.lerp(look, _ease(look_rate, dt))

	# Keep the camera out of buildings.
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(bpos, new_pos, 1)
	var hit := space.intersect_ray(q)
	if hit:
		new_pos = hit.position + hit.normal * 0.4
	global_position = new_pos

	var dir := _look - global_position
	if dir.length() > 0.05:
		var up_for_look := _up
		if absf(dir.normalized().dot(up_for_look)) > 0.98:
			up_for_look = -_heading
		look_at(_look, up_for_look)

	# Dutch tilt with the bike's lean in cinematic mode
	if cinematic:
		rotate_object_local(Vector3.BACK, -target.lean * 0.25)

	# Shake
	if _shake > 0.0:
		h_offset = randf_range(-1.0, 1.0) * _shake * 0.3
		v_offset = randf_range(-1.0, 1.0) * _shake * 0.3
		_shake = maxf(_shake - dt * 2.0, 0.0)
	else:
		h_offset = 0.0
		v_offset = 0.0

	var want_fov := 68.0 + spd * 0.4 + (8.0 if target.boosting else 0.0)
	fov = lerpf(fov, clampf(want_fov, 60.0, 105.0), _ease(3.0, dt))
