class_name City
extends Node3D
## Builds the city procedurally: a grid of roads, blocks of box buildings of
## different sizes, and curved "fillet" ramps along the base of every wall so the
## bike's tires can physically roll from the street up onto the walls.

const BLOCKS := 5            # blocks per side
const BLOCK := 64.0          # block size (m)
const ROAD := 18.0           # road width (m)
const SIDEWALK := 5.0        # gap between road and buildings
const ALLEY := 10.0          # gap between buildings inside a block
const FILLET := 6.0          # radius of the curved wall base (quarter pipe)

const BUILDING_SHADER := """
shader_type spatial;
uniform vec3 base_color : source_color = vec3(0.35, 0.36, 0.4);
uniform vec3 window_color : source_color = vec3(1.0, 0.75, 0.45);
uniform float seed = 0.0;
varying vec3 wpos;
varying vec3 wnrm;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7)) + seed * 17.13) * 43758.5453);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 col = base_color;
	float win = 0.0;
	float lit = 0.0;
	if (abs(wnrm.y) < 0.5) {
		vec2 uv = vec2(abs(wnrm.x) > 0.5 ? wpos.z : wpos.x, wpos.y);
		vec2 cell = floor(uv / vec2(3.0, 4.0));
		vec2 f = fract(uv / vec2(3.0, 4.0));
		win = step(0.2, f.x) * step(f.x, 0.8) * step(0.3, f.y) * step(f.y, 0.85);
		if (wpos.y < 4.0) { win = 0.0; }
		lit = step(0.62, hash21(cell));
		col = mix(col, vec3(0.06, 0.08, 0.11), win);
	} else {
		col *= 0.75;
	}
	ALBEDO = col;
	ROUGHNESS = mix(0.85, 0.15, win);
	METALLIC = win * 0.3;
	EMISSION = window_color * win * lit * 1.6;
}
"""

var buildings: Array = []          # [{center, size, body}]
var road_points: Array[Vector3] = []
var spawn_point := Vector3.ZERO
var half_size := 0.0
var rng := RandomNumberGenerator.new()

var _building_shader: Shader
var _concrete: StandardMaterial3D
var _asphalt: StandardMaterial3D
var _sidewalk: StandardMaterial3D
var _paint: StandardMaterial3D


func build(seed_value: int) -> void:
	rng.seed = seed_value
	_building_shader = Shader.new()
	_building_shader.code = BUILDING_SHADER
	_concrete = _mat(Color(0.42, 0.42, 0.44), 0.9)
	_concrete.cull_mode = BaseMaterial3D.CULL_DISABLED
	_asphalt = _mat(Color(0.09, 0.09, 0.1), 0.95)
	_sidewalk = _mat(Color(0.32, 0.32, 0.34), 0.9)
	_paint = _mat(Color(0.95, 0.8, 0.2), 0.6)

	var total := BLOCKS * BLOCK + (BLOCKS + 1) * ROAD
	half_size = total * 0.5
	_make_ground(total + 240.0)

	# Roads (visual strips; the ground itself is the collider).
	var road_centers: Array[float] = []
	for i in BLOCKS + 1:
		road_centers.append(-half_size + ROAD * 0.5 + i * (BLOCK + ROAD))
	for c in road_centers:
		_strip(Vector3(c, 0.02, 0), Vector2(ROAD, total), _asphalt)
		_strip(Vector3(0, 0.025, c), Vector2(total, ROAD), _asphalt)
	_make_lane_dashes(road_centers, total)

	# Blocks
	for bx in BLOCKS:
		for bz in BLOCKS:
			var x0 := -half_size + ROAD + bx * (BLOCK + ROAD)
			var z0 := -half_size + ROAD + bz * (BLOCK + ROAD)
			_strip(Vector3(x0 + BLOCK * 0.5, 0.015, z0 + BLOCK * 0.5), Vector2(BLOCK, BLOCK), _sidewalk)
			_fill_block(x0, z0, bx, bz)

	# Boundary walls (long buildings you can ride on too).
	var edge := half_size + 12.0
	var thick := 16.0
	_make_building(Vector3(0, 0, -edge - thick * 0.5), Vector3(total + 2 * thick + 24.0, 70.0, thick), true)
	_make_building(Vector3(0, 0, edge + thick * 0.5), Vector3(total + 2 * thick + 24.0, 70.0, thick), true)
	_make_building(Vector3(-edge - thick * 0.5, 0, 0), Vector3(thick, 70.0, total + 24.0), true)
	_make_building(Vector3(edge + thick * 0.5, 0, 0), Vector3(thick, 70.0, total + 24.0), true)

	# Points on road centre lines, used for spawning blobs.
	for c in road_centers:
		var t := -half_size + 10.0
		while t < half_size - 10.0:
			road_points.append(Vector3(c, 0.0, t))
			road_points.append(Vector3(t, 0.0, c))
			t += 12.0

	# Spawn on a north-south road near the middle, facing -Z (north).
	spawn_point = Vector3(road_centers[2] - ROAD * 0.25, 0.0, road_centers[3] + BLOCK * 0.5)


func _fill_block(x0: float, z0: float, bx: int, bz: int) -> void:
	var inner := BLOCK - 2.0 * SIDEWALK
	var ix := x0 + SIDEWALK
	var iz := z0 + SIDEWALK
	var kind := rng.randi() % 10
	if bx == 2 and bz == 2:
		kind = 9  # central plaza with ramps
	if kind == 9 or kind == 8 and rng.randf() < 0.5:
		_make_plaza(x0, z0)
		return
	var lots: Array = []
	if kind <= 2:
		lots.append(Rect2(ix, iz, inner, inner))
	elif kind <= 5:
		var split := rng.randf_range(0.35, 0.65) * (inner - ALLEY)
		if rng.randf() < 0.5:
			lots.append(Rect2(ix, iz, split, inner))
			lots.append(Rect2(ix + split + ALLEY, iz, inner - split - ALLEY, inner))
		else:
			lots.append(Rect2(ix, iz, inner, split))
			lots.append(Rect2(ix, iz + split + ALLEY, inner, inner - split - ALLEY))
	else:
		var h := (inner - ALLEY) * 0.5
		for a in 2:
			for b in 2:
				lots.append(Rect2(ix + a * (h + ALLEY), iz + b * (h + ALLEY), h, h))
	for lot in lots:
		var r: Rect2 = lot
		var shrink_x := rng.randf_range(0.0, r.size.x * 0.2)
		var shrink_z := rng.randf_range(0.0, r.size.y * 0.2)
		var sx := maxf(r.size.x - shrink_x, 10.0)
		var sz := maxf(r.size.y - shrink_z, 10.0)
		var cx := r.position.x + r.size.x * 0.5 + rng.randf_range(-shrink_x, shrink_x) * 0.5
		var cz := r.position.y + r.size.y * 0.5 + rng.randf_range(-shrink_z, shrink_z) * 0.5
		var height := rng.randf_range(12.0, 40.0)
		if rng.randf() < 0.3:
			height = rng.randf_range(50.0, 90.0)
		_make_building(Vector3(cx, 0, cz), Vector3(sx, height, sz))


func _make_plaza(x0: float, z0: float) -> void:
	var c := Vector3(x0 + BLOCK * 0.5, 0, z0 + BLOCK * 0.5)
	# A few kicker ramps pointing in different directions.
	_make_ramp(c + Vector3(-14, 0, 0), 0.0, Vector3(7, 3.0, 12))
	_make_ramp(c + Vector3(14, 0, 0), PI, Vector3(7, 3.0, 12))
	_make_ramp(c + Vector3(0, 0, 16), PI * 0.5, Vector3(7, 4.5, 14))
	# A low block in the middle to ride up onto.
	_make_building(c + Vector3(0, 0, -10), Vector3(12, 4, 12))


func _make_ground(size: float) -> void:
	var body := StaticBody3D.new()
	body.name = "Ground"
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group("drivable")
	add_child(body)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(size, 2.0, size)
	cs.shape = box
	cs.position = Vector3(0, -1.0, 0)
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(size, size)
	mi.mesh = pm
	mi.material_override = _mat(Color(0.2, 0.21, 0.22), 1.0)
	body.add_child(mi)


func _strip(center: Vector3, size: Vector2, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = size
	mi.mesh = pm
	mi.material_override = mat
	mi.position = center
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _make_lane_dashes(road_centers: Array[float], total: float) -> void:
	var transforms: Array[Transform3D] = []
	for c in road_centers:
		var t := -half_size
		while t < half_size:
			var inside_intersection := false
			for c2 in road_centers:
				if absf(t - c2) < ROAD * 0.5 + 1.5:
					inside_intersection = true
					break
			if not inside_intersection:
				transforms.append(Transform3D(Basis(), Vector3(c, 0.04, t)))
				transforms.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(t, 0.04, c)))
			t += 6.0
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var dash := PlaneMesh.new()
	dash.size = Vector2(0.3, 3.0)
	mm.mesh = dash
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = _paint
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _make_building(center: Vector3, size: Vector3, boundary := false) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group("drivable")
	body.add_to_group("building")
	body.position = center + Vector3(0, size.y * 0.5, 0)
	add_child(body)

	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	body.add_child(cs)

	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var mat := ShaderMaterial.new()
	mat.shader = _building_shader
	var g := rng.randf_range(0.22, 0.48)
	var tint := Color(g, g * rng.randf_range(0.95, 1.05), g * rng.randf_range(1.0, 1.15))
	mat.set_shader_parameter("base_color", tint)
	mat.set_shader_parameter("seed", rng.randf() * 100.0)
	mi.material_override = mat
	body.add_child(mi)

	_make_fillet(body, size)
	buildings.append({"center": center, "size": size, "body": body, "boundary": boundary})


## Curved quarter-pipe along the bottom of each wall (mitred at the corners).
## It is a real collider: the tires roll over it and are carried up the wall.
func _make_fillet(body: StaticBody3D, size: Vector3) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base_y := -size.y * 0.5 - 0.04   # tuck the lip just under the road so tires do not catch its edge
	var hx := size.x * 0.5
	var hz := size.z * 0.5
	var sides := [
		[Vector3(1, 0, 0), Vector3(0, 0, 1), hz, hx],
		[Vector3(-1, 0, 0), Vector3(0, 0, -1), hz, hx],
		[Vector3(0, 0, 1), Vector3(-1, 0, 0), hx, hz],
		[Vector3(0, 0, -1), Vector3(1, 0, 0), hx, hz],
	]
	var steps := 16
	var r := FILLET
	for side in sides:
		var n: Vector3 = side[0]
		var t: Vector3 = side[1]
		var half_len: float = side[2]
		var dist: float = side[3]
		var origin := n * dist + Vector3(0, base_y, 0)
		var a_pts: Array[Vector3] = []
		var b_pts: Array[Vector3] = []
		var normals: Array[Vector3] = []
		for j in steps + 1:
			var th := -PI * 0.5 - (PI * 0.5) * float(j) / steps
			var u := r + r * cos(th)
			var y := r + r * sin(th)
			a_pts.append(origin + n * u - t * (half_len + u) + Vector3(0, y, 0))
			b_pts.append(origin + n * u + t * (half_len + u) + Vector3(0, y, 0))
			normals.append((n * -cos(th) + Vector3.UP * -sin(th)).normalized())
		# Split along the wall into short pieces: long skinny triangles make
		# the physics engine's contacts unreliable at speed.
		var pieces := maxi(1, ceili((half_len * 2.0 + 2.0 * r) / 3.0))
		for k in pieces:
			var f0 := float(k) / pieces
			var f1 := float(k + 1) / pieces
			for j in steps:
				var p00 := a_pts[j].lerp(b_pts[j], f0)
				var p01 := a_pts[j].lerp(b_pts[j], f1)
				var p10 := a_pts[j + 1].lerp(b_pts[j + 1], f0)
				var p11 := a_pts[j + 1].lerp(b_pts[j + 1], f1)
				_tri(st, p00, p01, p11, normals[j], normals[j], normals[j + 1])
				_tri(st, p00, p11, p10, normals[j], normals[j + 1], normals[j + 1])
	var mesh := st.commit()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _concrete
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(mesh.get_faces())
	shape.backface_collision = true
	cs.shape = shape
	body.add_child(cs)


func _make_ramp(center: Vector3, yaw: float, size: Vector3) -> void:
	# Wedge: low edge at -Z (local), high edge at +Z.
	var w := size.x * 0.5
	var h := size.y
	var l := size.z * 0.5
	var p := [
		Vector3(-w, 0, -l), Vector3(w, 0, -l),
		Vector3(-w, 0, l), Vector3(w, 0, l),
		Vector3(-w, h, l), Vector3(w, h, l),
	]
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group("drivable")
	body.position = center
	body.rotation.y = yaw
	add_child(body)
	var cs := CollisionShape3D.new()
	var shape := ConvexPolygonShape3D.new()
	shape.points = PackedVector3Array(p)
	cs.shape = shape
	body.add_child(cs)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := [
		[0, 1, 5], [0, 5, 4],      # slope
		[2, 4, 5], [2, 5, 3],      # back
		[0, 4, 2], [1, 3, 5],      # sides
		[0, 2, 3], [0, 3, 1],      # bottom
	]
	var centroid := Vector3(0, h * 0.3, l * 0.3)
	for f in faces:
		var a: Vector3 = p[f[0]]
		var b: Vector3 = p[f[1]]
		var c: Vector3 = p[f[2]]
		var nrm := (b - a).cross(c - a).normalized()
		if nrm.dot((a + b + c) / 3.0 - centroid) < 0.0:
			nrm = -nrm
		_tri(st, a, b, c, nrm, nrm, nrm)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var mat := _mat(Color(0.75, 0.35, 0.1), 0.7)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	body.add_child(mi)


func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3) -> void:
	st.set_normal(na)
	st.add_vertex(a)
	st.set_normal(nb)
	st.add_vertex(b)
	st.set_normal(nc)
	st.add_vertex(c)


func _mat(color: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	return m
