class_name Kaiju
extends Node3D
## A giant segmented robot worm that crawls around the outside of a building,
## sometimes draping over the roof edge. Each segment can be sawn off. Cutting a
## segment severs everything behind it, which falls off as chunks. The worm dies
## when its head is cut or when fewer than MIN_SEGMENTS are still attached.

signal died(kaiju: Kaiju)
signal segment_cut(kaiju: Kaiju)

const MIN_SEGMENTS := 4
const SEGMENT_HP := 1.0

var target: Node3D   # the bike while riding, Theta on foot
var seg_count := 16
var spacing := 1.9
var radius := 1.5
var speed := 4.0
var dead := false

var _center := Vector3.ZERO
var _hx := 10.0
var _hz := 10.0
var _height := 40.0
var _off := 1.2
var _s := 0.0
var _dir := 1.0
var _amp := 10.0
var _freq := 0.08
var _base := 20.0
var _phase := 0.0
var _perim := 0.0
var _pieces: Array = []
var _time := 0.0
var _lunge := 0.0
var _bite_cd := 0.0

var segs: Array[Node3D] = []
var seg_r: Array[float] = []
var hp: Array[float] = []
var attached: Array[bool] = []
var areas: Array[Area3D] = []
var mats: Array[StandardMaterial3D] = []
var flash: Array[float] = []
var _normals: Array[Vector3] = []
# animation
var _jaws: Array[MeshInstance3D] = []
var _eyes: Array[MeshInstance3D] = []
var _mouth: MeshInstance3D
var _body_meshes: Array[MeshInstance3D] = []
var _chomp := 0.0            # 1 right after a bite, fades out
var _blink := 2.0
var _squash: Array[float] = []
var _light_mat: StandardMaterial3D


func setup(b: Dictionary, rng: RandomNumberGenerator) -> void:
	_center = b.center
	_hx = b.size.x * 0.5
	_hz = b.size.z * 0.5
	_height = b.size.y
	seg_count = rng.randi_range(13, 18)
	radius = rng.randf_range(1.3, 1.8)
	spacing = radius * 1.25
	_off = radius * 0.85
	_base = _height * rng.randf_range(0.45, 0.7)
	_amp = _height * rng.randf_range(0.3, 0.55)
	_freq = rng.randf_range(0.05, 0.11)
	_phase = rng.randf() * TAU
	speed = rng.randf_range(3.0, 5.5)
	_dir = 1.0 if rng.randf() < 0.5 else -1.0
	_build_path()
	_s = rng.randf() * _perim


const BASE_EMIT := Color(0.0, 0.0, 0.0)
const HURT_EMIT := Color(1.0, 0.25, 0.05)


static func _metal(color: Color, metallic := 0.55, rough := 0.4) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = rough
	return m


static func _glow(color: Color, energy := 3.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m


static func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi


## A robot worm: armoured box segments joined by dark couplings, a glowing spine strip,
## orange fins, and a head with a red visor and pincer jaws.
func _ready() -> void:
	var joint_mat := _metal(Color(0.07, 0.07, 0.08), 0.9, 0.5)
	var fin_mat := _metal(Color(0.9, 0.42, 0.08), 0.6, 0.4)
	var vent_mat := _glow(Color(1.0, 0.45, 0.1), 1.5)
	_light_mat = _glow(Color(0.2, 0.9, 1.0), 2.5)
	var visor_mat := _glow(Color(1.0, 0.1, 0.05), 4.0)
	var mouth_mat := _glow(Color(1.0, 0.35, 0.05), 2.0)
	var jaw_mat := _metal(Color(0.75, 0.76, 0.8), 0.95, 0.25)

	for i in seg_count:
		var f := float(i) / float(max(seg_count - 1, 1))
		var r := radius * lerpf(1.15, 0.55, f)
		if i == 0:
			r = radius * 1.3
		var seg := Node3D.new()
		add_child(seg)
		# Armoured body (child 0: also used for the falling pieces).
		var mat := _metal(Color(0.55, 0.57, 0.63) if i % 2 == 0 else Color(0.4, 0.42, 0.48))
		mat.emission_enabled = true
		mat.emission = BASE_EMIT
		var mi := _box(seg, Vector3(r * 1.7, r * 1.35, r * 1.45), Vector3.ZERO, mat)
		_body_meshes.append(mi)
		_squash.append(0.0)
		# Coupling to the next segment
		var joint := MeshInstance3D.new()
		var jc := CylinderMesh.new()
		jc.top_radius = r * 0.62
		jc.bottom_radius = r * 0.62
		jc.height = r * 0.7
		jc.radial_segments = 8
		joint.mesh = jc
		joint.rotation.x = PI * 0.5
		joint.position = Vector3(0, 0, r * 0.75)
		joint.material_override = joint_mat
		seg.add_child(joint)
		# Spine light, fin, side vents
		_box(seg, Vector3(r * 0.22, r * 0.08, r * 1.15), Vector3(0, r * 0.7, 0), _light_mat)
		_box(seg, Vector3(r * 0.12, r * 0.75, r * 0.7), Vector3(0, r * 1.0, r * 0.15), fin_mat)
		for sx in [-1.0, 1.0]:
			_box(seg, Vector3(r * 0.05, r * 0.5, r * 0.9), Vector3(sx * r * 0.86, 0, 0), vent_mat)

		if i == 0:
			var visor := _box(seg, Vector3(r * 1.3, r * 0.22, r * 0.1), Vector3(0, r * 0.28, -r * 0.74), visor_mat)
			_eyes.append(visor)
			for sx in [-1.0, 1.0]:
				_jaws.append(_box(seg, Vector3(r * 0.2, r * 0.2, r * 1.1), Vector3(sx * r * 0.5, -r * 0.35, -r * 1.05), jaw_mat))
			_mouth = _box(seg, Vector3(r * 0.7, r * 0.35, r * 0.1), Vector3(0, -r * 0.3, -r * 0.74), mouth_mat)

		var area := Area3D.new()
		area.collision_layer = 8
		area.collision_mask = 0
		area.monitoring = false
		area.monitorable = true
		var cs := CollisionShape3D.new()
		var sh := SphereShape3D.new()
		sh.radius = r * 1.05
		cs.shape = sh
		area.add_child(cs)
		seg.add_child(area)
		area.add_to_group("kaiju_segment")
		area.set_meta("kaiju", self)
		area.set_meta("index", i)

		segs.append(seg)
		seg_r.append(r)
		hp.append(SEGMENT_HP * (2.0 if i == 0 else 1.0))
		attached.append(true)
		areas.append(area)
		mats.append(mat)
		flash.append(0.0)
		_normals.append(Vector3.UP)
	_update_body(0.0)


# ---- Path around the building (rounded rectangle, offset from the walls) ----

func _build_path() -> void:
	_pieces.clear()
	var r := _off
	var hx := _hx
	var hz := _hz
	_add_side(Vector3(-hx, 0, hz + r), Vector3(hx, 0, hz + r), Vector3(0, 0, 1))
	_add_corner(Vector3(hx, 0, hz), PI * 0.5, 0.0)
	_add_side(Vector3(hx + r, 0, hz), Vector3(hx + r, 0, -hz), Vector3(1, 0, 0))
	_add_corner(Vector3(hx, 0, -hz), 0.0, -PI * 0.5)
	_add_side(Vector3(hx, 0, -hz - r), Vector3(-hx, 0, -hz - r), Vector3(0, 0, -1))
	_add_corner(Vector3(-hx, 0, -hz), -PI * 0.5, -PI)
	_add_side(Vector3(-hx - r, 0, -hz), Vector3(-hx - r, 0, hz), Vector3(-1, 0, 0))
	_add_corner(Vector3(-hx, 0, hz), -PI, -PI * 1.5)
	_perim = 0.0
	for pc in _pieces:
		_perim += pc.plen


func _add_side(a: Vector3, b: Vector3, n: Vector3) -> void:
	_pieces.append({"corner": false, "a": a, "b": b, "n": n, "plen": a.distance_to(b)})


func _add_corner(c: Vector3, a0: float, a1: float) -> void:
	_pieces.append({"corner": true, "c": c, "a0": a0, "a1": a1, "plen": absf(a1 - a0) * _off})


## Returns [point_on_offset_path, outward_normal, point_on_building_edge]
func _sample(s: float) -> Array:
	s = fposmod(s, _perim)
	for idx in _pieces.size():
		var pc: Dictionary = _pieces[idx]
		if s <= pc.plen or idx == _pieces.size() - 1:
			var f := clampf(s / maxf(pc.plen, 0.001), 0.0, 1.0)
			if pc.corner:
				var a := lerpf(pc.a0, pc.a1, f)
				var n := Vector3(cos(a), 0, sin(a))
				return [pc.c + n * _off, n, pc.c]
			var p: Vector3 = pc.a.lerp(pc.b, f)
			return [p, pc.n, p - pc.n * _off]
		s -= pc.plen
	return [Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO]


## World position + surface normal of the body at path distance s.
func _surface(s: float) -> Array:
	var smp := _sample(s)
	var yr := _base + _amp * sin(s * _freq + _phase) + 0.35 * _amp * sin(s * _freq * 2.3 + _phase * 1.7)
	yr = maxf(yr, _off + 0.4)
	if yr <= _height:
		return [_center + smp[0] + Vector3(0, yr, 0), smp[1]]
	# Drape over the roof edge
	var inward := minf(yr - _height, minf(_hx, _hz) * 0.85)
	return [_center + smp[2] - smp[1] * inward + Vector3(0, _height + _off, 0), Vector3.UP]


# ---- Update ----

func _physics_process(delta: float) -> void:
	if dead:
		return
	_time += delta
	_s += _dir * speed * delta
	_bite_cd = maxf(_bite_cd - delta, 0.0)

	# Lunge at the bike when it comes close
	var head := segs[0].global_position
	var bike_ok: bool = target != null and is_instance_valid(target) and target.alive
	if bike_ok and head.distance_to(target.global_position) < 16.0:
		_lunge = move_toward(_lunge, 1.0, delta * 1.2)
	else:
		_lunge = move_toward(_lunge, 0.0, delta * 0.8)
	_update_body(delta)
	_animate(delta)

	# Bite
	if bike_ok and _bite_cd <= 0.0 and segs[0].global_position.distance_to(target.global_position) < seg_r[0] + 1.6:
		_bite_cd = 1.2
		_chomp = 1.0
		var knock: Vector3 = (target.global_position - segs[0].global_position).normalized() * 6.0
		target.take_damage(22.0, knock)


func _update_body(delta: float) -> void:
	var positions: Array[Vector3] = []
	for i in seg_count:
		var sp := _surface(_s - _dir * i * spacing)
		var pos: Vector3 = sp[0]
		var n: Vector3 = sp[1]
		pos += n * sin(_time * 3.0 - i * 0.7) * 0.35
		if _lunge > 0.0 and i <= 2 and target and is_instance_valid(target):
			var pull: float = [0.4, 0.2, 0.08][i] * _lunge
			pos = pos.lerp(target.global_position + Vector3.UP * 0.8, pull)
		positions.append(pos)
		_normals[i] = n
	for i in seg_count:
		if not attached[i]:
			continue
		var fwd: Vector3
		if i == 0:
			fwd = positions[0] - positions[1]
		else:
			fwd = positions[i - 1] - positions[i]
		segs[i].transform = Transform3D(_basis_from(fwd, _normals[i]), positions[i])
		if flash[i] > 0.0:
			flash[i] = maxf(flash[i] - delta * 4.0, 0.0)
			mats[i].emission = BASE_EMIT.lerp(HURT_EMIT, flash[i])
			mats[i].emission_energy_multiplier = flash[i] * 2.5


## Breathing that ripples down the body, jaws that open while lunging and snap on a bite,
## blinking eyes, and a wobble on segments that get hurt.
func _animate(delta: float) -> void:
	_chomp = move_toward(_chomp, 0.0, delta * 2.5)
	for i in seg_count:
		if not attached[i]:
			continue
		_squash[i] = move_toward(_squash[i], 0.0, delta * 3.0)
		var pump := sin(_time * 4.0 - i * 0.8) * 0.03          # pistons pumping down the body
		var hurt := sin(_time * 45.0) * 0.12 * _squash[i]
		_body_meshes[i].scale = Vector3(1.0 + hurt, 1.0 - hurt, 1.0 + pump)
	var open := _lunge * (0.45 + 0.25 * sin(_time * 14.0)) + 0.08 * sin(_time * 2.2)
	if _chomp > 0.0:
		open = lerpf(open, -0.25 if _chomp > 0.6 else 0.7, _chomp)
	for j in _jaws.size():
		var side := -1.0 if j == 0 else 1.0
		_jaws[j].rotation = Vector3(0, side * (0.3 + open), 0)
	if _mouth:
		_mouth.scale = Vector3(1.0 + open * 0.6, 1.0 + open * 1.4, 1.0)
	_blink -= delta
	if _blink <= 0.0:
		_blink = randf_range(1.5, 4.0)
	var lid := 0.1 if _blink < 0.12 else 1.0 + _lunge * 0.25
	for e in _eyes:
		e.scale.y = lid
	# Spine lights go from cyan to red when it attacks.
	if _light_mat:
		var c := Color(0.2, 0.9, 1.0).lerp(Color(1.0, 0.1, 0.05), _lunge)
		_light_mat.albedo_color = c
		_light_mat.emission = c


func _basis_from(fwd: Vector3, up: Vector3) -> Basis:
	if fwd.length() < 0.001:
		fwd = Vector3.FORWARD
	var z := -fwd.normalized()
	var x := up.cross(z)
	if x.length() < 0.001:
		x = Vector3.RIGHT
	x = x.normalized()
	var y := z.cross(x).normalized()
	return Basis(x, y, z)


func head_position() -> Vector3:
	return segs[0].global_position if not segs.is_empty() else global_position


# ---- Damage ----

func saw_hit(i: int, dmg: float, at: Vector3) -> void:
	if dead or i < 0 or i >= seg_count or not attached[i]:
		return
	hp[i] -= dmg
	flash[i] = 1.0
	_squash[i] = 1.0
	if randf() < 0.35:
		FX.burst(get_parent(), at.lerp(segs[i].global_position, 0.5), Color(1.0, 0.7, 0.2), 6, 9.0, 0.08, 0.4)   # sparks
	if hp[i] <= 0.0:
		_cut(i)


func _cut(i: int) -> void:
	attached[i] = false
	var pos := segs[i].global_position
	FX.burst(get_parent(), pos, Color(1.0, 0.6, 0.15), 40, 14.0, 0.15, 0.9)
	FX.chunks(get_parent(), pos, Color(0.3, 0.32, 0.36), 5, seg_r[i] * 0.5, 10.0)
	segs[i].visible = false
	areas[i].set_deferred("monitorable", false)
	for j in range(i + 1, seg_count):
		if attached[j]:
			_detach(j)
	segment_cut.emit(self)
	if i == 0 or attached.count(true) < MIN_SEGMENTS:
		_die()


func _detach(j: int) -> void:
	attached[j] = false
	var mesh_inst := segs[j].get_child(0) as MeshInstance3D
	var vel := _normals[j] * randf_range(3.0, 7.0) + Vector3(randf_range(-2, 2), 2.0, randf_range(-2, 2))
	var rb := FX.piece(get_parent(), segs[j].global_transform, mesh_inst.mesh, mats[j], vel, 10.0, seg_r[j] * 0.9)
	rb.mass = 40.0
	segs[j].visible = false
	areas[j].set_deferred("monitorable", false)


func _die() -> void:
	if dead:
		return
	dead = true
	for j in seg_count:
		if attached[j]:
			_detach(j)
	FX.burst(get_parent(), segs[0].global_position, Color(1.0, 0.55, 0.1), 80, 18.0, 0.3, 1.5)
	died.emit(self)
	get_tree().create_timer(12.0).timeout.connect(queue_free)
