extends RigidBody3D
## Damages whatever it hits (anything with a hit() method) and disappears.
## Also damages Kaiju segments, which are Area3Ds on layer 4.

@export var damage := 1
## How much of a Kaiju segment one bullet removes (a segment has 1, a head 2).
@export var kaiju_damage := 0.34

var _last_pos := Vector3.INF


func _ready() -> void:
	contact_monitor = true
	max_contacts_reported = 2
	continuous_cd = true
	collision_mask |= 4   # blobs
	body_entered.connect(_on_body_entered)


func _physics_process(_delta: float) -> void:
	if _last_pos != Vector3.INF and not _last_pos.is_equal_approx(global_position):
		var q := PhysicsRayQueryParameters3D.create(_last_pos, global_position, 8)
		q.collide_with_areas = true
		q.collide_with_bodies = false
		q.hit_from_inside = true
		var found := get_world_3d().direct_space_state.intersect_ray(q)
		if found and found.collider.has_meta("kaiju"):
			var k = found.collider.get_meta("kaiju")
			if is_instance_valid(k):
				k.saw_hit(int(found.collider.get_meta("index")), kaiju_damage, found.position)
			queue_free()
	_last_pos = global_position


func _on_body_entered(body: Node) -> void:
	if body.has_method("hit"):
		body.hit(damage, linear_velocity.normalized())
	queue_free()
