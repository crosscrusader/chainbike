class_name FX
extends RefCounted
## Small helpers for particle bursts and flying chunks (no external assets).


static func burst(parent: Node, pos: Vector3, color: Color, amount := 24, speed := 8.0, size := 0.2, lifetime := 0.9) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = amount
	p.lifetime = lifetime
	p.explosiveness = 1.0
	p.direction = Vector3.UP
	p.spread = 180.0
	p.initial_velocity_min = speed * 0.4
	p.initial_velocity_max = speed
	p.gravity = Vector3(0, -16, 0)
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.2
	var m := SphereMesh.new()
	m.radius = size
	m.height = size * 2.0
	m.radial_segments = 6
	m.rings = 3
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 0.6
	m.material = mat
	p.mesh = m
	parent.add_child(p)
	p.global_position = pos
	p.emitting = true
	p.get_tree().create_timer(lifetime + 1.0).timeout.connect(p.queue_free)


## Spawns physics chunks that tumble away and disappear after a while.
static func chunks(parent: Node, pos: Vector3, color: Color, count := 6, size := 0.4, impulse := 8.0, life := 6.0) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.4
	for i in count:
		var s := size * randf_range(0.6, 1.4)
		var mesh := BoxMesh.new()
		mesh.size = Vector3(s, s * randf_range(0.5, 1.0), s * randf_range(0.7, 1.3))
		var dir := Vector3(randf_range(-1, 1), randf_range(0.3, 1.2), randf_range(-1, 1)).normalized()
		piece(parent, Transform3D(Basis(), pos + dir * 0.3), mesh, mat, dir * impulse * randf_range(0.5, 1.0), life)


## A generic falling rigid piece with a mesh; collides with the world only.
static func piece(parent: Node, xform: Transform3D, mesh: Mesh, mat: Material, velocity: Vector3, life := 8.0, radius := -1.0) -> RigidBody3D:
	var rb := RigidBody3D.new()
	rb.collision_layer = 16
	rb.collision_mask = 1
	rb.mass = 2.0
	var cs := CollisionShape3D.new()
	if radius > 0.0:
		var sph := SphereShape3D.new()
		sph.radius = radius
		cs.shape = sph
	else:
		var aabb := mesh.get_aabb()
		var box := BoxShape3D.new()
		box.size = aabb.size
		cs.shape = box
	rb.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	rb.add_child(mi)
	parent.add_child(rb)
	rb.global_transform = xform
	rb.linear_velocity = velocity
	rb.angular_velocity = Vector3(randf_range(-6, 6), randf_range(-6, 6), randf_range(-6, 6))
	rb.get_tree().create_timer(life).timeout.connect(rb.queue_free)
	return rb
