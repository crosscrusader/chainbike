class_name GiantWorm
extends Node3D
## A huge, harmless robot worm that crawls round and round a city block along the roads.
## Its back is a flat armoured deck you can ride on: drive the bike (or run) up the ramp
## at its tail and it carries you along. Each segment is an AnimatableBody3D, so Theta
## stands on it like a moving platform; the bike asks get_surface_velocity() for its
## speed (see bike.gd).

const SEGMENTS := 22
const SPACING := 3.4
const WIDTH := 7.0
const HEAD_HEIGHT := 6.0
const TAIL_HEIGHT := 0.7
const CORNER := 10.0        # turn radius at the block corners

var speed := 5.0
var _rect := Rect2()        # loop centre line (x, z)
var _s := 0.0
var _perim := 0.0
var _time := 0.0
var _bodies: Array[SegmentBody] = []
var _heights: Array[float] = []
var _ramp: SegmentBody
var _ramp_len := 6.0
var _light_mat: StandardMaterial3D
var _visor: MeshInstance3D


## A piece of the worm that knows how fast it moves.
class SegmentBody extends AnimatableBody3D:
	var vel := Vector3.ZERO
	var _prev := Vector3.INF

	func move_to(xf: Transform3D, dt: float) -> void:
		if _prev != Vector3.INF and dt > 0.0:
			vel = (xf.origin - _prev) / dt
		_prev = xf.origin
		global_transform = xf

	func get_surface_velocity(_point: Vector3) -> Vector3:
		return vel


## rect: the loop's centre line on the roads; start: how far round the loop it begins (0..1).
func setup(rect: Rect2, start: float, move_speed := 5.0) -> void:
	_rect = rect
	speed = move_speed
	var w := rect.size.x - 2.0 * CORNER
	var h := rect.size.y - 2.0 * CORNER
	_perim = 2.0 * (w + h) + TAU * CORNER
	_s = start * _perim


func _ready() -> void:
	var deck_mat := Kaiju._metal(Color(0.55, 0.57, 0.63))
	var deck_mat2 := Kaiju._metal(Color(0.42, 0.44, 0.5))
	var tread_mat := Kaiju._metal(Color(0.55, 0.56, 0.6), 0.9, 0.6)
	var joint_mat := Kaiju._metal(Color(0.07, 0.07, 0.08), 0.9, 0.5)
	var fin_mat := Kaiju._metal(Color(0.9, 0.42, 0.08), 0.6, 0.4)
	_light_mat = Kaiju._glow(Color(0.2, 0.9, 1.0), 2.5)
	var vent_mat := Kaiju._glow(Color(1.0, 0.45, 0.1), 1.5)
	for i in SEGMENTS:
		var f := float(i) / float(SEGMENTS - 1)
		var ht := lerpf(HEAD_HEIGHT, TAIL_HEIGHT, smoothstep(0.35, 1.0, f))
		_heights.append(ht)
		var wd := WIDTH * lerpf(1.0, 0.75, smoothstep(0.5, 1.0, f))
		var body := _segment(Vector3(wd, ht, SPACING * 1.2), deck_mat if i % 2 == 0 else deck_mat2)
		# Deck tread down the middle and glowing edge strips (just paint: no colliders).
		Kaiju._box(body, Vector3(wd * 0.45, 0.04, SPACING * 1.1), Vector3(0, ht * 0.5 + 0.01, 0), tread_mat)
		for sx in [-1.0, 1.0]:
			Kaiju._box(body, Vector3(0.18, 0.06, SPACING * 1.1), Vector3(sx * (wd * 0.5 - 0.15), ht * 0.5 + 0.02, 0), _light_mat)
			Kaiju._box(body, Vector3(0.08, minf(ht * 0.15, 0.5), SPACING * 0.8), Vector3(sx * wd * 0.5, -ht * 0.1, 0), vent_mat)
		var joint := MeshInstance3D.new()
		var jc := CylinderMesh.new()
		jc.top_radius = minf(wd, ht) * 0.42
		jc.bottom_radius = jc.top_radius
		jc.height = SPACING * 0.4
		jc.radial_segments = 8
		joint.mesh = jc
		joint.rotation.x = PI * 0.5
		joint.position = Vector3(0, -ht * 0.1, SPACING * 0.6)
		joint.material_override = joint_mat
		body.add_child(joint)
		if i == 0:
			# Head: red visor, pincer jaws and a crest (in front of the deck, so it doesn't block riding).
			_visor = Kaiju._box(body, Vector3(wd * 0.8, 0.6, 0.15), Vector3(0, ht * 0.15, -SPACING * 0.6 - 0.05), Kaiju._glow(Color(1.0, 0.1, 0.05), 4.0))
			for sx in [-1.0, 1.0]:
				var jaw := Kaiju._box(body, Vector3(0.7, 0.7, 3.0), Vector3(sx * wd * 0.3, -ht * 0.3, -SPACING * 0.6 - 1.3), Kaiju._metal(Color(0.75, 0.76, 0.8), 0.95, 0.25))
				jaw.rotation.y = sx * 0.25
			Kaiju._box(body, Vector3(0.4, 2.0, 2.4), Vector3(0, ht * 0.5 + 1.0, -SPACING * 0.3), fin_mat)
		_bodies.append(body)
	# Ramp behind the tail, so you can drive up onto it.
	_ramp = SegmentBody.new()
	_ramp.sync_to_physics = true
	_ramp.add_to_group("drivable")
	var cs := CollisionShape3D.new()
	var cp := ConvexPolygonShape3D.new()
	var wr := WIDTH * 0.75
	var th := TAIL_HEIGHT
	var pts := PackedVector3Array()
	for sx in [-0.5, 0.5]:
		pts.append(Vector3(sx * wr, 0.0, _ramp_len))
		pts.append(Vector3(sx * wr, th, 0.0))
		pts.append(Vector3(sx * wr, 0.0, 0.0))
	cp.points = pts
	cs.shape = cp
	_ramp.add_child(cs)
	var rm := MeshInstance3D.new()
	var am := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(-wr * 0.5, 0.0, _ramp_len)
	var b := Vector3(wr * 0.5, 0.0, _ramp_len)
	var c := Vector3(wr * 0.5, th, 0.0)
	var d := Vector3(-wr * 0.5, th, 0.0)
	for v in [a, c, b, a, d, c]:
		st.add_vertex(v)
	st.generate_normals()
	st.commit(am)
	rm.mesh = am
	var ramp_mat := tread_mat.duplicate() as StandardMaterial3D
	ramp_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	rm.material_override = ramp_mat
	_ramp.add_child(rm)
	add_child(_ramp)
	_update(0.0)


func _segment(size: Vector3, mat: Material) -> SegmentBody:
	var body := SegmentBody.new()
	body.sync_to_physics = true
	body.add_to_group("drivable")
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	body.add_child(cs)
	Kaiju._box(body, size, Vector3.ZERO, mat)
	add_child(body)
	return body


func _physics_process(delta: float) -> void:
	_time += delta
	_s = fposmod(_s + speed * delta, _perim)
	_update(delta)
	var pulse := 0.5 + 0.5 * sin(_time * 3.0)
	_light_mat.emission_energy_multiplier = 1.5 + pulse * 2.0


func _update(dt: float) -> void:
	var tops: Array[Vector3] = []
	for i in SEGMENTS:
		var p := _path(_s - i * SPACING)
		p.y = _heights[i] + sin(_time * 1.6 - i * 0.5) * 0.12 * float(i > 0)   # gentle heave
		tops.append(p)
	for i in SEGMENTS:
		var fwd: Vector3 = (tops[0] - tops[1]) if i == 0 else (tops[i - 1] - tops[i])
		var bs := Basis.looking_at(fwd.normalized(), Vector3.UP)
		var center: Vector3 = tops[i] - bs.y * _heights[i] * 0.5
		_bodies[i].move_to(Transform3D(bs, center), dt)
	# Ramp: from the tail end down to the road.
	var tail := _path(_s - (SEGMENTS - 1) * SPACING - SPACING * 0.6)
	var tail_fwd := _path(_s - (SEGMENTS - 1) * SPACING) - tail
	var rb := Basis.looking_at(Vector3(tail_fwd.x, 0, tail_fwd.z).normalized(), Vector3.UP)
	_ramp.move_to(Transform3D(rb, Vector3(tail.x, 0.0, tail.z)), dt)


## Point on the rounded-rectangle loop at distance s (y = 0).
func _path(s: float) -> Vector3:
	s = fposmod(s, _perim)
	var x0 := _rect.position.x + CORNER
	var x1 := _rect.end.x - CORNER
	var z0 := _rect.position.y + CORNER
	var z1 := _rect.end.y - CORNER
	var arc := PI * 0.5 * CORNER
	# Four straights, each followed by a quarter turn (clockwise seen from above).
	var legs := [
		[Vector3(x0, 0, _rect.position.y), Vector3(x1, 0, _rect.position.y), Vector3(x1, 0, z0), -PI * 0.5],
		[Vector3(_rect.end.x, 0, z0), Vector3(_rect.end.x, 0, z1), Vector3(x1, 0, z1), 0.0],
		[Vector3(x1, 0, _rect.end.y), Vector3(x0, 0, _rect.end.y), Vector3(x0, 0, z1), PI * 0.5],
		[Vector3(_rect.position.x, 0, z1), Vector3(_rect.position.x, 0, z0), Vector3(x0, 0, z0), PI],
	]
	for leg in legs:
		var a: Vector3 = leg[0]
		var b: Vector3 = leg[1]
		var len := a.distance_to(b)
		if s <= len:
			return a.lerp(b, s / len)
		s -= len
		if s <= arc:
			var ang: float = leg[3] + (s / CORNER)
			return leg[2] + Vector3(cos(ang), 0, sin(ang)) * CORNER
		s -= arc
	return legs[0][0]
