extends CharacterBody3D
## Basic cube enemy: drifts toward the player, flashes when shot, pops after a few hits.

@export var max_health := 3
@export var move_speed := 3.0
@export var chase_range := 25.0
@export var stop_distance := 2.5
@export var gravity := 20.0
@export var knockback := 6.0

@onready var mesh: MeshInstance3D = $"MeshInstance3D"

var health: int
var _flash := 0.0
var _push := Vector3.ZERO
var _dying := false
var _mat: StandardMaterial3D
var _base_color: Color

# animation
var _anim_t := 0.0
var _hit_t := 0.0            # 1 right after a hit
var _hit_dir := Vector3.ZERO # local direction the hit came along
var _walk := 0.0             # 0 idle .. 1 hopping along
const HALF_HEIGHT := 0.95


func _ready() -> void:
	add_to_group("enemies")
	health = max_health
	# own copy of the material so each cube flashes on its own
	_mat = (mesh.get_active_material(0) as StandardMaterial3D).duplicate()
	mesh.material_override = _mat
	_base_color = _mat.albedo_color
	_anim_t = randf() * 10.0
	_make_eyes()


func hit(amount: int, from_dir: Vector3 = Vector3.ZERO) -> void:
	if _dying:
		return
	health -= amount
	_hit_t = 1.0
	_hit_dir = global_basis.inverse() * Vector3(from_dir.x, 0, from_dir.z)
	_flash = 0.12
	_push = Vector3(from_dir.x, 0, from_dir.z) * knockback
	if health <= 0:
		_die()


func _die() -> void:
	_dying = true
	$CollisionShape3D.set_deferred("disabled", true)
	var tw := create_tween()
	# Swell, then spin and shrink away.
	tw.tween_property(mesh, "scale", Vector3(1.5, 0.6, 1.5), 0.1)
	tw.tween_property(mesh, "scale", Vector3.ONE * 0.01, 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(mesh, "rotation:y", TAU, 0.3)
	tw.parallel().tween_property(mesh, "position:y", 2.2, 0.3)
	tw.tween_callback(queue_free)


func _physics_process(delta: float) -> void:
	_flash = maxf(_flash - delta, 0.0)
	_mat.albedo_color = Color.WHITE if _flash > 0.0 else _base_color
	_mat.emission_enabled = _flash > 0.0
	_mat.emission = Color.WHITE
	if _dying:
		return

	var move := Vector3.ZERO
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player:
		var to := player.global_position - global_position
		to.y = 0
		var d := to.length()
		if d < chase_range and d > stop_distance:
			move = to / d * move_speed
			look_at(global_position + to, Vector3.UP)

	_push = _push.move_toward(Vector3.ZERO, 20.0 * delta)
	velocity.x = move.x + _push.x
	velocity.z = move.z + _push.z
	velocity.y = 0.0 if is_on_floor() else velocity.y - gravity * delta
	move_and_slide()
	_animate(delta, move.length() > 0.1)


## Idle: slow breathing. Chasing: hops along, squashing on each landing and leaning into it.
## Hit: rocks away from the bullet and wobbles.
func _animate(delta: float, moving: bool) -> void:
	_walk = move_toward(_walk, 1.0 if moving else 0.0, delta * 4.0)
	_hit_t = move_toward(_hit_t, 0.0, delta * 3.0)
	_anim_t += delta * lerpf(2.0, 9.0, _walk)
	var hop := absf(sin(_anim_t * 0.5))                     # 0 on the ground, 1 at the top
	var squash := lerpf(sin(_anim_t) * 0.03, (hop - 0.45) * 0.28, _walk)
	squash -= sin(_hit_t * 14.0) * 0.18 * _hit_t
	var y := 1.0 + squash
	var xz := 1.0 / sqrt(maxf(y, 0.2))
	var tilt := Vector3(-0.16 * _walk, 0, sin(_anim_t * 0.5) * 0.1 * _walk)
	tilt.x += _hit_dir.z * 0.5 * _hit_t
	tilt.z -= _hit_dir.x * 0.5 * _hit_t
	var b := Basis.from_euler(tilt) * Basis.from_scale(Vector3(xz, y, xz))
	mesh.transform = Transform3D(b, b * Vector3(0, HALF_HEIGHT, 0) + Vector3(0, hop * 0.35 * _walk, 0))


## Two eyes on the front (-Z) so you can see which way it is going.
func _make_eyes() -> void:
	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(1.0, 0.95, 0.5)
	eye_mat.emission_enabled = true
	eye_mat.emission = Color(1.0, 0.8, 0.2)
	for x in [-0.28, 0.28]:
		var eye := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.22, 0.14, 0.06)
		eye.mesh = box
		eye.material_override = eye_mat
		eye.position = Vector3(x, 0.45, -0.6)
		mesh.add_child(eye)
