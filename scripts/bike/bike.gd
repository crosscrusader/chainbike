class_name Bike
extends RigidBody3D
## The chainsaw bike.
##
## How it works:
## - The bike is a single RigidBody3D. Each tire is a real sphere collider at the
##   axle, plus a box for the chassis. The physics engine resolves every collision
##   with roads, ramps, curved wall bases and walls.
## - In _integrate_forces we read the actual contact points the engine reports.
##   For each tire contact we apply tire forces at that point, in the plane of the
##   surface it touches: engine drive, braking, sideways grip, and a speed-based
##   "tire bite" force that presses the tire into the surface. Because these
##   forces are built from whatever surface the tire is touching, the same code
##   drives on the road, up the curved wall bases, and along walls.
## - Hold the stick button (Shift / LB) and the bike sticks to any surface: gravity points
##   into it, so it can ride or even stop on walls and ceilings, it curls over roof edges
##   and building corners, and it gets pulled onto surfaces it flies close to. Without it,
##   the bike only stays on a wall while it is going fast, and rides straight off edges.
## - Surfaces that move (the big robot worms) report their velocity with
##   get_surface_velocity(point); tire forces work relative to that, so the bike rides along.
## - Steering and lean are an arcade layer on top: yaw rate follows the steering
##   input (limited by a max cornering acceleration, like a MotoGP bike), and the
##   bike leans into the turn by the angle physics would ask for (atan(a / g)).

signal damaged(amount: float)
signal wrecked

## How big the bike is compared to chainbike.glb as modelled. Every length below (wheels,
## axles, suspension, colliders, saws) is the model's size times this. The rider pose
## (theta_pose.gd) and the chase camera read it too.
const SIZE := 1.5
const WHEEL_RADIUS := 0.35 * SIZE
const FRONT := Vector3(0, 0, -1.114) * SIZE   # front axle in model space (from chainbike.glb)
const REAR := Vector3(0, 0, 0.717) * SIZE     # rear axle
const SUSP_MOUNT := 0.3 * SIZE                # wheel centre height at full compression
const SUSP_TRAVEL := 0.36 * SIZE              # suspension travel
const BUMP_LIFT := 0.12 * SIZE                # rigid tire collider sits this far above the axle
const BUMP_RADIUS := 0.32 * SIZE              # (it takes over if the suspension bottoms out or a wall is hit head on)

@export_group("Engine")
@export var max_accel := 11.0          # m/s^2, launch acceleration (0-100 km/h in ~2.6 s)
@export var engine_power := 70000.0    # W, power limit at speed
@export var boost_mult := 1.7
@export var drag_coeff := 0.75         # gives ~160 km/h top speed
@export var rolling_resist := 0.02     # m/s^2 per m/s
@export var reverse_speed := 5.0
@export var engine_brake := 5.0          # m/s^2, coasting on a moving surface (matches its speed)
@export_group("Suspension")
# Tuned at SIZE 1 (26000 / 600000 / 3000) and divided by SIZE, SIZE^3 and sqrt(SIZE)
# so the bigger bike sags and bottoms out at the same fraction of its (longer) travel.
@export var spring_k := 26000.0 / SIZE              # N/m per wheel
@export var spring_k3 := 600000.0 / pow(SIZE, 3.0)  # progressive (cubic) term
@export var damper := 3000.0 / sqrt(SIZE)           # N/(m/s) per wheel
@export_group("Brakes and tires")
@export var brake_decel := 13.0
@export var tire_mu := 1.25
@export var lateral_stiffness := 10.0
@export var max_lateral_accel := 28.0  # how hard it can corner (arcade)
@export var max_lean_deg := 55.0
@export_group("Wall riding")
@export var bite_max := 26.0           # m/s^2 of tire bite at full speed
@export var bite_min_speed := 6.0
@export var bite_full_speed := 22.0
@export_group("Sticking to buildings")
@export var stick_enabled := true
@export var stick_accel := 22.0        # m/s^2 pressing the tires into a wall, at any speed
@export var stick_reach := 5.0         # how close (m) a wall must be to pull an airborne bike in
@export var stick_lookahead := 0.35    # seconds of flight to look ahead for a wall to land on
@export var wrap_radius := 1.4 * SIZE  # how tightly the bike curls over roof edges and corners
@export_group("Saws")
@export var saw_dps := 12.0
@export var saw_reach := 0.75 * SIZE    # hit radius around each wheel saw (m)
@export var saw_spin_speed := 45.0     # rad/s at full spin

var hp := 100.0
var max_hp := 100.0
var alive := true
var autopilot = null   # optional Dictionary {throttle, brake, steer, boost} used by tests

var throttle := 0.0
var brake := 0.0
var steer := 0.0
var boosting := false
var stick_held := false                # stick button held: cling to any surface
var boost_fuel := 1.0

var grounded := false
var wheel_contact := [false, false]
var ground_normal := Vector3.UP
var air_time := 0.0
var lean := 0.0
var speed := 0.0
var on_wall := false

var rider: Node3D = null               # nobody riding = parked: brakes on, then frozen in place
var surface_down := Vector3.DOWN       # direction gravity acts for the bike right now
var _air_stuck := false
var _left_normal := Vector3.UP         # normal of the surface it last drove on
var _wrap_time := 0.0
var _curling := false                  # going around the edge of _left_normal's surface
var _wrap_fwd := Vector3.FORWARD
var _wrap_velocity := Vector3.ZERO

var saw_areas: Array[Area3D] = []
var _saw_spinners: Array[Node3D] = []
var _front_wheels: Array[Node3D] = []
var _rear_wheels: Array[Node3D] = []
var _model: Node3D
var _flip_timer := 0.0
var _reset_requested := false
var _hurt_cooldown := 0.0
var _regen_delay := 0.0
var _saw_fx_cd := 0.0
var saw_spin := 0.0                    # 0..1, how fast the saws are spinning
var _prev_comp := [0.0, 0.0]
var wheel_offset := [0.0, 0.0]        # visual suspension offset per wheel


func _ready() -> void:
	add_to_group("bike")
	mass = 220.0
	gravity_scale = 0.0     # applied by hand so it can point into a wall
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	continuous_cd = false   # 120 Hz physics + thick colliders; CCD not needed
	contact_monitor = true
	max_contacts_reported = 16
	can_sleep = false
	collision_layer = 2
	collision_mask = 1
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, 0.15, -0.2) * SIZE
	angular_damp = 1.0
	var pm := PhysicsMaterial.new()
	pm.friction = 0.0   # all tire friction is computed in _integrate_forces
	pm.bounce = 0.0
	physics_material_override = pm

	_add_wheel_collider(FRONT + Vector3(0, BUMP_LIFT, 0))
	_add_wheel_collider(REAR + Vector3(0, BUMP_LIFT, 0))
	var chassis := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.45, 0.45, 1.3) * SIZE
	chassis.shape = box
	chassis.position = Vector3(0, 0.5, -0.2) * SIZE
	add_child(chassis)

	_load_model()
	_build_saws()


func _add_wheel_collider(pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var s := SphereShape3D.new()
	s.radius = BUMP_RADIUS
	cs.shape = s
	cs.position = pos
	add_child(cs)


func _load_model() -> void:
	var packed := load("res://assets/bike/chainbike.glb") as PackedScene
	if packed:
		_model = packed.instantiate()
		_model.scale = Vector3.ONE * SIZE
		add_child(_model)
		for pattern in ["*wheel_f*", "*tire_f*"]:
			for n in _model.find_children(pattern, "", true, false):
				_front_wheels.append(n)
		for pattern in ["*wheel_r*", "*tire_r*"]:
			for n in _model.find_children(pattern, "", true, false):
				_rear_wheels.append(n)
	else:
		# Fallback placeholder if the model is missing.
		_model = Node3D.new()
		_model.scale = Vector3.ONE * SIZE
		add_child(_model)
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.4, 0.6, 1.9)
		mi.mesh = bm
		mi.position = Vector3(0, 0.3, -0.2)
		_model.add_child(mi)


## The two sawblades are part of chainbike.glb (the "Cube" discs, one on each
## wheel). Here we find them so they can spin, and give each a hit area.
func _build_saws() -> void:
	if _model:
		for n in _model.find_children("Cube*", "MeshInstance3D", true, false):
			_saw_spinners.append(n)
	for axle in [FRONT, REAR]:
		var area := Area3D.new()
		area.position = axle
		area.collision_layer = 0
		area.collision_mask = 8 | 4   # kaiju segments + blobs
		area.monitoring = true
		area.monitorable = false
		var acs := CollisionShape3D.new()
		var sph := SphereShape3D.new()
		sph.radius = saw_reach
		acs.shape = sph
		area.add_child(acs)
		add_child(area)
		saw_areas.append(area)


# --------------------------------------------------------------------------
# Per-frame: input, visuals, saws
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_read_input(delta)
	if rider == null and autopilot == null and not freeze and grounded \
			and linear_velocity.length() < 0.4 and angular_velocity.length() < 0.6:
		set_deferred("freeze", true)
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO

	# Wheel and saw visuals
	var v_fwd := linear_velocity.dot(-global_transform.basis.z)
	var wheel_rate := -v_fwd / WHEEL_RADIUS * delta
	for w in _front_wheels:
		w.rotate(Vector3.RIGHT, wheel_rate)
	for w in _rear_wheels:
		w.rotate(Vector3.RIGHT, wheel_rate)
	# The saws spin up whenever you are driving (throttle held or rolling)
	# and wind down when the bike is stopped.
	var driving := alive and (throttle > 0.05 or brake > 0.05 or linear_velocity.length() > 1.0)
	saw_spin = move_toward(saw_spin, 1.0 if driving else 0.0, delta * (3.0 if driving else 1.2))
	for s in _saw_spinners:
		s.rotate(Vector3.RIGHT, -saw_spin_speed * saw_spin * delta)

	# Saws cut whatever they touch
	_saw_fx_cd -= delta
	if alive and saw_spin > 0.2:
		for area in saw_areas:
			for a in area.get_overlapping_areas():
				if a.is_in_group("kaiju_segment") and a.has_meta("kaiju"):
					var k = a.get_meta("kaiju")
					if is_instance_valid(k):
						k.saw_hit(int(a.get_meta("index")), saw_dps * saw_spin * delta, area.global_position)
			for b in area.get_overlapping_bodies():
				if b is Blob:
					b.splat(false)

	# Health regen and damage cooldown
	_hurt_cooldown = maxf(_hurt_cooldown - delta, 0.0)
	_regen_delay -= delta
	if alive and _regen_delay <= 0.0:
		hp = minf(hp + 3.0 * delta, max_hp)

	# Boost fuel
	if boosting:
		boost_fuel = maxf(boost_fuel - 0.3 * delta, 0.0)
	else:
		boost_fuel = minf(boost_fuel + 0.12 * delta, 1.0)


func _read_input(delta: float) -> void:
	if not alive or (rider == null and autopilot == null):
		throttle = 0.0
		brake = 0.0
		steer = 0.0
		boosting = false
		stick_held = rider == null and autopilot == null   # parked bikes stay put, even on a wall
		return
	var s_in := 0.0
	if autopilot is Dictionary:
		throttle = autopilot.get("throttle", 0.0)
		brake = autopilot.get("brake", 0.0)
		s_in = autopilot.get("steer", 0.0)
		boosting = autopilot.get("boost", false) and boost_fuel > 0.0
		stick_held = autopilot.get("stick", false)
	else:
		throttle = Input.get_action_strength("throttle")
		brake = Input.get_action_strength("brake")
		s_in = Input.get_action_strength("steer_left") - Input.get_action_strength("steer_right")
		boosting = Input.is_action_pressed("boost") and boost_fuel > 0.0
		stick_held = Input.is_action_pressed("stick")
		if Input.is_action_just_pressed("reset"):
			_reset_requested = true
	steer = move_toward(steer, s_in, delta * 5.0)


func take_damage(amount: float, knock := Vector3.ZERO) -> void:
	if not alive or _hurt_cooldown > 0.0:
		return
	_hurt_cooldown = 0.4
	hp -= amount
	_regen_delay = 3.0
	if knock != Vector3.ZERO:
		apply_central_impulse(knock * mass)
	damaged.emit(amount)
	if hp <= 0.0:
		hp = 0.0
		alive = false
		FX.burst(get_parent(), global_position + Vector3.UP, Color(1.0, 0.5, 0.1), 60, 14.0, 0.25, 1.2)
		FX.chunks(get_parent(), global_position + Vector3.UP, Color(0.2, 0.2, 0.25), 10, 0.35, 10.0)
		wrecked.emit()


# --------------------------------------------------------------------------
# Physics: tire forces from real contacts
# --------------------------------------------------------------------------

func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var dt := state.step
	var xf := state.transform
	var b := xf.basis.orthonormalized()
	var fwd := -b.z
	var right := b.x
	var up := b.y
	var v := state.linear_velocity
	var w := state.angular_velocity
	_air_stuck = false
	_wrap_velocity = Vector3.ZERO
	speed = v.length()

	if _reset_requested:
		_reset_requested = false
		_do_reset(state)
		return

	# ---- Tire contacts, part 1: suspension ----
	# Each tire's suspension is probed with a ray along the suspension axis.
	# Where it touches, a spring-damper pushes back along the surface normal. This is what lets the bike roll smoothly up the curved wall bases.
	var space := state.get_space_state()
	var contacts := [[], []]   # per wheel: Array of [patch_point, normal, load_N]
	var axles := [FRONT, REAR]
	for wi in 2:
		var mount: Vector3 = xf * (axles[wi] + Vector3(0, SUSP_MOUNT, 0))
		var ray_len := SUSP_TRAVEL + WHEEL_RADIUS
		var rq := PhysicsRayQueryParameters3D.create(mount, mount - up * ray_len, 1, [get_rid()])
		var hit := space.intersect_ray(rq)
		var comp := 0.0
		if hit:
			var n: Vector3 = hit.normal
			if n.dot(up) < 0.0:
				n = -n
			comp = ray_len - mount.distance_to(hit.position)
			var comp_rate: float = 0.0
			if _prev_comp[wi] > 0.0:
				comp_rate = clampf((comp - _prev_comp[wi]) / dt, -4.0 * SIZE, 4.0 * SIZE)
			# Progressive spring: soft for bumps, very stiff near the end of
			# travel so hard landings and quarter-pipe compressions don't
			# bottom out onto the rigid tire collider.
			var spring := maxf(spring_k * comp + spring_k3 * comp * comp * comp + damper * comp_rate, 0.0)
			var patch: Vector3 = hit.position
			state.apply_force(n * spring * clampf(n.dot(up) * 1.5, 0.0, 1.0), patch - xf.origin)
			contacts[wi].append([patch, n, spring, _surface_velocity(hit.collider, patch)])
		_prev_comp[wi] = comp
		wheel_offset[wi] = comp

	# ---- Tire contacts, part 2: rigid tire colliders ----
	# Contacts the physics engine reports on the tire spheres (hitting a wall
	# head on, bottoming out). These get the same tire forces.
	var bump_centers := [xf * (FRONT + Vector3(0, BUMP_LIFT, 0)), xf * (REAR + Vector3(0, BUMP_LIFT, 0))]
	var body_scraping := false
	for i in state.get_contact_count():
		var col := state.get_contact_collider_object(i)
		if col == null or not (col is Node and (col as Node).is_in_group("drivable")):
			continue
		var p := state.get_contact_local_position(i)
		var best := -1
		var best_d := BUMP_RADIUS + 0.2 * SIZE
		for wi in 2:
			var d: float = (bump_centers[wi] - p).length()
			if d < best_d:
				best_d = d
				best = wi
		if best == -1:
			body_scraping = true
			continue
		# The reported point is from before this step, so use the solver's
		# normal and put the patch on the tire along it.
		var n: Vector3 = state.get_contact_local_normal(i).normalized()
		if n.dot(bump_centers[best] - p) < 0.0:
			n = -n
		var patch: Vector3 = bump_centers[best] - n * BUMP_RADIUS
		contacts[best].append([patch, n, -1.0, _surface_velocity(col, patch)])

	wheel_contact[0] = contacts[0].size() > 0
	wheel_contact[1] = contacts[1].size() > 0
	var wheels_down := int(wheel_contact[0]) + int(wheel_contact[1])
	grounded = wheels_down > 0

	# ---- Reference "up": average tire normal, or a ray when airborne ----
	var ref_up := Vector3.ZERO
	for wi in 2:
		for c in contacts[wi]:
			ref_up += c[1]
	if ref_up.length() > 0.01:
		ref_up = ref_up.normalized()
		ground_normal = _blend_dir(ground_normal, ref_up, clampf(dt * 20.0, 0.0, 1.0))
		air_time = 0.0
		_left_normal = ground_normal
		_wrap_time = 0.0
		_curling = false
	else:
		air_time += dt
		ground_normal = _air_reference(space, xf.origin, up, v, dt)
		if _wrap_velocity != Vector3.ZERO:
			v = _wrap_velocity
			state.linear_velocity = v
	on_wall = grounded and ground_normal.y < 0.5

	# ---- Gravity: into the wall while stuck to one, straight down otherwise ----
	# Without the stick button a wall only holds the bike while it is going fast.
	var near_wall := stick_enabled and ((on_wall and (stick_held or speed > bite_full_speed * 0.6)) or _air_stuck)
	var want_down := -ground_normal if near_wall else Vector3.DOWN
	surface_down = want_down if grounded else _blend_dir(surface_down, want_down, clampf(dt * 10.0, 0.0, 1.0))
	if _wrap_time <= 0.0:
		state.apply_central_force(surface_down * (stick_accel * 2.0 if _air_stuck else 9.8) * mass)

	# ---- Engine / brake targets ----
	var v_fwd := v.dot(fwd)
	var drive_accel := 0.0
	if throttle > 0.0:
		var power := engine_power * (boost_mult if boosting else 1.0)
		var cap := max_accel * (1.4 if boosting else 1.0)
		drive_accel = minf(cap, power / mass / maxf(absf(v_fwd), 1.0)) * throttle
	var brake_accel := 0.0
	var reverse := false
	if rider == null and autopilot == null:
		brake_accel = brake_decel      # parked
	elif brake > 0.0:
		if v_fwd > 1.0:
			brake_accel = brake_decel * brake
		elif v_fwd > -reverse_speed:
			reverse = true

	# Speed-based tire bite (presses tires into whatever surface they ride on)
	var bite := bite_max * clampf((speed - bite_min_speed) / (bite_full_speed - bite_min_speed), 0.0, 1.0)

	if near_wall and stick_held:
		bite = maxf(bite, stick_accel)

	# Rear-wheel drive. When the front tire is pressed against a rising surface
	# (ramp face, wall base) it also pulls, so the bike can climb onto walls.
	var front_climbing := false
	for c in contacts[0]:
		if c[1].dot(fwd) < -0.3:
			front_climbing = true
	var drive_split := [0.0, 0.0]
	if wheel_contact[1]:
		drive_split = [0.5, 0.5] if front_climbing else [0.0, 1.0]
	elif front_climbing:
		drive_split = [1.0, 0.0]

	# ---- Tire forces at each contact ----
	for wi in 2:
		var cs: Array = contacts[wi]
		if cs.is_empty():
			continue
		var share := 1.0 / float(wheels_down) / float(cs.size())
		for c in cs:
			var p: Vector3 = c[0]
			var n: Vector3 = c[1]
			var drive_dir := n.cross(right)   # tire rolling direction on this surface
			if drive_dir.length() < 0.3:
				continue   # bike lying on its side; no traction
			drive_dir = drive_dir.normalized()
			var lat_dir := drive_dir.cross(n).normalized()
			var r := p - xf.origin
			var vc: Vector3 = v + w.cross(r) - c[3]   # relative to the surface (it may be moving)
			var v_long := vc.dot(drive_dir)
			var v_lat := vc.dot(lat_dir)

			# Load on this tire: the suspension force if we have it, otherwise
			# an estimate from gravity + bite.
			var load_n: float = c[2]
			if load_n < 0.0:
				var load_acc := maxf(0.0, 9.8 * n.dot(-surface_down)) + bite
				# A tire being pushed into a wall by the bike still bites a little.
				if n.dot(fwd) < -0.4:
					load_acc = maxf(load_acc, 6.0)
				load_n = load_acc * mass * share
			var grip := tire_mu * maxf(load_n, 0.25 * 9.8 * mass * share)

			var f_long := 0.0
			# Rear-wheel drive; front also pulls when it's climbing a wall/ramp face.
			var ds: float = drive_split[wi]
			if drive_accel > 0.0 and ds > 0.0:
				f_long += drive_accel * mass * ds / float(cs.size())
			if brake_accel > 0.0:
				f_long -= signf(v_long) * minf(brake_accel, absf(v_long) / dt) * mass * share
			if reverse:
				f_long -= 4.0 * mass * share
			f_long -= v_long * rolling_resist * mass * share
			# On a moving surface (a giant worm) coasting means riding along with it:
			# engine braking pulls the bike to the surface's speed.
			var surf_v: Vector3 = c[3]
			if surf_v.length_squared() > 0.25 and throttle < 0.05 and brake < 0.05:
				f_long -= signf(v_long) * minf(engine_brake, absf(v_long) / dt) * mass * share

			var f_lat := -v_lat * lateral_stiffness * mass * share
			var f_l := drive_dir * f_long
			var f_s := lat_dir * f_lat
			var total := f_l + f_s
			if total.length() > grip:
				var k := grip / total.length()
				f_l *= k
				f_s *= k
			# Drive/brake act at the contact patch (so the bike pitches naturally:
			# wheelies, stoppies, climbing). Side grip acts through the centre of
			# mass so lean is handled by the lean controller.
			state.apply_force(f_l, r)
			state.apply_central_force(f_s)
			# Tire bite pushes into the surface; the collision solver pushes back.
			state.apply_force(-n * bite * mass * share, r)

	# Aerodynamic drag
	state.apply_central_force(-v * speed * drag_coeff)

	# ---- Steering, lean and attitude (arcade layer) ----
	var nrm := ground_normal
	var fwd_p := (fwd - nrm * fwd.dot(nrm))
	if fwd_p.length() < 0.05:
		fwd_p = fwd
	fwd_p = fwd_p.normalized()

	var spd := absf(v_fwd)
	var turn_rate := 0.0
	if spd > 0.3:
		turn_rate = minf(2.6, max_lateral_accel / maxf(spd, 1.0)) * clampf(spd / 3.0, 0.0, 1.0)
	var yaw_target := steer * turn_rate * (1.0 if v_fwd >= 0.0 else -1.0)
	var target_lean := 0.0
	if grounded:
		target_lean = clampf(atan2(spd * yaw_target, 9.8), -deg_to_rad(max_lean_deg), deg_to_rad(max_lean_deg))
	lean = lerpf(lean, target_lean, clampf(dt * 8.0, 0.0, 1.0))

	if grounded:
		# Yaw around the surface normal
		var cur_yaw := w.dot(nrm)
		w += nrm * (yaw_target - cur_yaw) * clampf(dt * 10.0, 0.0, 1.0)
		# Roll toward the lean angle
		var target_up := nrm.rotated(fwd_p, -lean)
		var err := up.cross(target_up)
		var roll_err := err.dot(fwd_p)
		var roll_rate := w.dot(fwd_p)
		w += fwd_p * (roll_err * 12.0 - roll_rate) * clampf(dt * 20.0, 0.0, 1.0)
		# Rider weight shift: pitch the chassis to follow the surface under the
		# tires (stops the bike over-rotating when it hits a curved wall base
		# at speed). Weaker with one wheel down so wheelies/stoppies still happen.
		var pitch_err := up.cross(nrm).dot(right)
		var pitch_gain := 8.0 if wheels_down == 2 else 3.0
		w += right * (pitch_err * pitch_gain - w.dot(right)) * clampf(dt * (12.0 if wheels_down == 2 else 4.0), 0.0, 1.0)
	elif _air_stuck:
		# Curling over an edge, or about to land on a wall: turn the wheels toward it.
		var turn_axis := up.cross(nrm)
		var ang := up.angle_to(nrm)
		if turn_axis.length() < 0.01:
			turn_axis = right
		var rate := clampf(ang * 9.0, 0.0, maxf(speed / wrap_radius, 7.0))
		w = w.lerp(turn_axis.normalized() * rate, clampf(dt * 20.0, 0.0, 1.0))
	else:
		# Air control: throttle = nose down, brake = nose up, steer = yaw.
		var pitch_in := brake - throttle
		if absf(pitch_in) > 0.05:
			w += right * (pitch_in * 3.5 - w.dot(right)) * clampf(dt * 6.0, 0.0, 1.0)
		if absf(steer) > 0.05:
			w += up * (steer * 2.5 - w.dot(up)) * clampf(dt * 6.0, 0.0, 1.0)
		# Gently roll level with whatever is below / world up
		var err_air := up.cross(ground_normal)
		var roll_air := err_air.dot(fwd)
		w += fwd * (roll_air * 4.0 - w.dot(fwd)) * clampf(dt * 4.0, 0.0, 1.0)

	state.angular_velocity = w

	# ---- Auto-recover if stuck upside down or on its side ----
	var bad := (body_scraping and not grounded) or up.dot(ground_normal) < 0.3
	if bad and speed < 4.0:
		_flip_timer += dt
	else:
		_flip_timer = 0.0
	if _flip_timer > 1.5 and alive:
		_flip_timer = 0.0
		_do_reset(state)


## Which way is "up" for the airborne bike. Sets _air_stuck when a building is close enough
## to stick to, and _wrap_velocity when the bike should curl around an edge.
func _air_reference(space: PhysicsDirectSpaceState3D, pos: Vector3, up: Vector3, v: Vector3, dt: float) -> Vector3:
	var dir := v.normalized()
	if stick_enabled and stick_held and alive:
		# 1. Just left a surface: is there another face around the edge?
		if air_time < 0.9 and speed > 1.0:
			var edge := _find_wrap(space, pos, dir)
			if edge != Vector3.ZERO:
				_air_stuck = true
				# Straight over the edge, keeping whatever sideways drift it had.
				var sideways := v - _wrap_fwd * v.dot(_wrap_fwd) - _left_normal * v.dot(_left_normal)
				edge = edge.normalized()
				var over := (-_left_normal).normalized().slide(edge).normalized()
				var along := (over * (v - sideways).length() + sideways).normalized()
				var axis := dir.cross(along)
				_wrap_time = 0.0
				if v.dot(edge) > 0.3 and axis.length() > 0.001:   # still heading away from the new face
					_wrap_time = dt          # mid-curl: the turn itself replaces gravity
					var step := minf(speed / wrap_radius * dt, dir.angle_to(along))
					_wrap_velocity = v.rotated(axis.normalized(), step)
				return _blend_dir(ground_normal, edge, clampf(dt * 14.0, 0.0, 1.0))
		# 2. A wall close by, or about to be hit: land on it.
		var best := INF
		var best_n := Vector3.ZERO
		var rays := [-up * stick_reach, dir * maxf(stick_reach, speed * stick_lookahead)]
		var side := up.cross(dir)
		if side.length() > 0.1:
			rays.append(side.normalized() * stick_reach)
			rays.append(-side.normalized() * stick_reach)
		for r in rays:
			var q_wall := PhysicsRayQueryParameters3D.create(pos, pos + r, 1, [get_rid()])
			var hit := space.intersect_ray(q_wall)
			if hit and hit.collider is Node and (hit.collider as Node).is_in_group("drivable") and hit.normal.dot(-surface_down) < 0.8:
				var d: float = pos.distance_to(hit.position)
				if d < best and v.dot(hit.normal) < 6.0:
					best = d
					best_n = hit.normal
		if best_n != Vector3.ZERO:
			_wrap_time = 0.0
			_air_stuck = true
			return _blend_dir(ground_normal, best_n, clampf(dt * 12.0, 0.0, 1.0))
	_wrap_time = 0.0
	# 3. Free flight.
	var q := PhysicsRayQueryParameters3D.create(pos, pos - up * 2.5 * SIZE, 1, [get_rid()])
	var below := space.intersect_ray(q)
	if below:
		return _blend_dir(ground_normal, below.normal, clampf(dt * 6.0, 0.0, 1.0))
	return _blend_dir(ground_normal, Vector3.UP, clampf(dt * 1.5, 0.0, 1.0))


## Looks around the edge it just drove off: from a point inside the line of the old surface,
## back against the direction of travel. Returns the next face's normal, or zero.
func _find_wrap(space: PhysicsDirectSpaceState3D, pos: Vector3, dir: Vector3) -> Vector3:
	var fwd_dir := _wrap_fwd
	if not _curling:
		if absf(dir.dot(_left_normal)) > 0.7:
			return Vector3.ZERO
		fwd_dir = dir.slide(_left_normal).normalized()
	for depth in [1.0 * SIZE, 2.0 * SIZE, 3.2 * SIZE]:
		var from: Vector3 = pos - _left_normal * depth + fwd_dir * 0.5 * SIZE
		var q := PhysicsRayQueryParameters3D.create(from, from - fwd_dir * 7.0 * SIZE, 1, [get_rid()])
		var hit := space.intersect_ray(q)
		if hit and hit.collider is Node and (hit.collider as Node).is_in_group("drivable") and hit.normal.dot(fwd_dir) > 0.6:
			_wrap_fwd = fwd_dir
			_curling = true
			return hit.normal
	_curling = false
	return Vector3.ZERO


## Velocity of a surface point (zero unless the surface moves, like a robot worm).
static func _surface_velocity(col: Object, point: Vector3) -> Vector3:
	if col and col.has_method("get_surface_velocity"):
		return col.get_surface_velocity(point)
	return Vector3.ZERO


static func _blend_dir(a: Vector3, b: Vector3, t: float) -> Vector3:
	var r := a.lerp(b, t)
	return r.normalized() if r.length() > 0.001 else b


func _do_reset(state: PhysicsDirectBodyState3D) -> void:
	var xf := state.transform
	var fwd := -xf.basis.z
	fwd.y = 0.0
	if fwd.length() < 0.1:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()
	var origin := xf.origin
	# Find the ground below (or the road if we're on a roof/wall)
	var space := state.get_space_state()
	var q := PhysicsRayQueryParameters3D.create(origin + Vector3.UP * 2.0, origin + Vector3.DOWN * 200.0, 1)
	var hit := space.intersect_ray(q)
	if hit:
		origin = hit.position
	var bs := Basis.looking_at(fwd, Vector3.UP)
	state.transform = Transform3D(bs, origin + Vector3.UP * 0.8 * SIZE)
	state.linear_velocity = Vector3.ZERO
	state.angular_velocity = Vector3.ZERO
	ground_normal = Vector3.UP
	lean = 0.0


## Someone gets on (or off, with null). A parked bike brakes to a stop and freezes where it
## is, even on a wall.
func set_rider(new_rider: Node3D) -> void:
	rider = new_rider
	if rider:
		freeze = false
		sleeping = false


## Puts the bike upright at a spot (used by "call the bike").
func place_at(pos: Vector3, facing: Vector3) -> void:
	freeze = false
	grounded = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	ground_normal = Vector3.UP
	surface_down = Vector3.DOWN
	lean = 0.0
	var xf := Transform3D(Basis.looking_at(facing, Vector3.UP), pos + Vector3.UP * 0.6 * SIZE)
	global_transform = xf
	PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
