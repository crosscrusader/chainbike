class_name Blob
extends CharacterBody3D
## Small green sphere enemy. Hops toward the bike and nibbles it.
## Run it over fast enough (KILL_SPEED) and it splats; too slow and it hurts you.

signal killed(blob: Blob, by_speed: bool)

const KILL_SPEED := 11.0   # m/s (~40 km/h)
const RADIUS := 0.6

var target: Node3D   # the bike while riding, Theta on foot
var _hop := 1.0
var _time := 0.0
var _mesh: MeshInstance3D
var _dead := false
# animation
var _eyes: Array[MeshInstance3D] = []
var _stretch := 0.0        # >0 tall and thin, <0 flat
var _stretch_vel := 0.0
var _was_on_floor := true
var _hurt := 0.0
var _blink := 1.0


func _ready() -> void:
	add_to_group("blob")
	collision_layer = 4
	collision_mask = 1
	var cs := CollisionShape3D.new()
	var sh := SphereShape3D.new()
	sh.radius = RADIUS
	cs.shape = sh
	add_child(cs)

	_mesh = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = RADIUS
	sm.height = RADIUS * 2.0
	_mesh.mesh = sm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.3, 1.0, 0.25)
	mat.emission_enabled = true
	mat.emission = Color(0.1, 0.8, 0.1)
	mat.emission_energy_multiplier = 0.7
	mat.roughness = 0.2
	_mesh.material_override = mat
	add_child(_mesh)
	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(0.02, 0.02, 0.02)
	for sx in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var em := SphereMesh.new()
		em.radius = 0.1
		em.height = 0.2
		eye.mesh = em
		eye.material_override = eye_mat
		eye.position = Vector3(sx * 0.22, 0.2, -0.52)
		_mesh.add_child(eye)
		_eyes.append(eye)

	var area := Area3D.new()
	area.collision_layer = 0
	area.collision_mask = 32 | 2  # Theta, bike
	var acs := CollisionShape3D.new()
	var ash := SphereShape3D.new()
	ash.radius = RADIUS + 0.45
	acs.shape = ash
	area.add_child(acs)
	add_child(area)
	area.body_entered.connect(_on_body_entered)
	_hop = randf_range(0.3, 2.0)
	_time = randf() * 10.0


func _physics_process(delta: float) -> void:
	if _dead:
		return
	_time += delta
	velocity.y -= 20.0 * delta
	if is_on_floor():
		var desired := Vector3.ZERO
		if target and is_instance_valid(target) and target.alive:
			var to := target.global_position - global_position
			to.y = 0.0
			if to.length() < 40.0 and to.length() > 0.5:
				desired = to.normalized() * 4.5
				look_at(global_position + to, Vector3.UP)
		velocity.x = move_toward(velocity.x, desired.x, 20.0 * delta)
		velocity.z = move_toward(velocity.z, desired.z, 20.0 * delta)
		_hop -= delta
		if _hop <= 0.0:
			velocity.y = randf_range(4.0, 7.0)
			_hop = randf_range(0.8, 2.2)
	move_and_slide()
	_animate(delta)
	if global_position.y < -30.0:
		splat(false)


## Crouches before a hop, stretches in the air, splats and jiggles on landing, blinks.
func _animate(delta: float) -> void:
	_hurt = maxf(_hurt - delta * 3.0, 0.0)
	var goal := 0.05 * sin(_time * 5.0)                    # idle breathing
	if not is_on_floor():
		goal = clampf(absf(velocity.y) * 0.05, 0.0, 0.35)   # stretch along the jump
	elif _hop < 0.25:
		goal = -0.35 * (1.0 - _hop / 0.25)                  # anticipation
	if is_on_floor() and not _was_on_floor:
		_stretch = -0.4
		_stretch_vel = 0.0
	_was_on_floor = is_on_floor()
	_stretch_vel += ((goal - _stretch) * 160.0 - _stretch_vel * 10.0) * delta
	_stretch = clampf(_stretch + _stretch_vel * delta, -0.55, 0.6)
	var y := 1.0 + _stretch
	var xz := 1.0 / sqrt(y)
	var wobble := sin(_time * 40.0) * 0.2 * _hurt
	_mesh.scale = Vector3(xz + wobble, y, xz - wobble)
	_mesh.position.y = (y - 1.0) * RADIUS                   # bottom stays on the floor
	_mesh.rotation.x = clampf(-velocity.y * 0.04, -0.4, 0.4) if not is_on_floor() else 0.0
	_blink -= delta
	if _blink <= 0.0:
		_blink = randf_range(1.0, 3.5)
	for e in _eyes:
		e.scale.y = 0.15 if _blink < 0.1 else 1.0


## Shot by Theta.
func hit(_amount: int, _from_dir := Vector3.ZERO) -> void:
	splat(false)


func _on_body_entered(body: Node3D) -> void:
	if _dead or body != target:
		return
	if body.is_in_group("player"):
		var off := global_position - body.global_position
		off.y = 0.0
		body.take_damage(8.0, -off.normalized() * 8.0)
		velocity = off.normalized() * 9.0 + Vector3.UP * 6.0
		_hurt = 1.0
		return
	if not body is Bike:
		return
	var bike := body as Bike
	if bike.linear_velocity.length() >= KILL_SPEED:
		splat(true)
	else:
		var away := global_position - bike.global_position
		away.y = 0.0
		_hurt = 1.0
		bike.take_damage(8.0, -away.normalized() * 2.0)
		velocity = away.normalized() * 9.0 + Vector3.UP * 6.0


func splat(by_speed: bool) -> void:
	if _dead:
		return
	_dead = true
	FX.burst(get_parent(), global_position, Color(0.3, 1.0, 0.25), 30, 9.0, 0.16, 0.9)
	killed.emit(self, by_speed)
	queue_free()
