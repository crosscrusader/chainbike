extends Node3D
## Bike city: the Chainsawbike game with Theta in it. Two modes:
##   on foot - the normal player controller and orbit camera
##   riding  - the bike and its chase camera
## F (gamepad B) next to the bike gets on, F again gets off.
## Builds the city, HUD and enemies in code; Player, Bike and cameras are in the scene.

const KAIJU_COUNT := 5
const BLOB_COUNT := 16
const CITY_SEED := 1337

## How close Theta has to be to get on the bike.
@export var mount_distance := 2.0 + 1.5 * Bike.SIZE

@onready var player: CharacterBody3D = $Player
@onready var bike: Bike = $Bike
@onready var foot_cam: Camera3D = $Camera3D
@onready var cam: ChaseCamera = $ChaseCamera

var riding := false
var _old_ticks := 60
var _old_steps := 8
var hud: HUD
var city: City
var kaijus: Array = []
var giant_worms: Array = []
var kaiju_total := 0
var score := 0
var game_over := false
var rng := RandomNumberGenerator.new()


func _ready() -> void:
	Engine.time_scale = 1.0
	rng.seed = CITY_SEED + 7
	_setup_input()
	_setup_environment()

	city = City.new()
	city.name = "City"
	add_child(city)
	city.build(CITY_SEED)

	bike.place_at(city.spawn_point, Vector3.FORWARD)
	player.global_position = city.spawn_point + Vector3(1.8, 0.1, 2.2)
	player.collision_mask |= 2      # can not walk through the bike
	player.collision_layer = 32     # and her body never shoves it off a wall
	player.set_facing(Vector3.FORWARD)
	player.hurt.connect(_on_player_hurt)
	bike.wrecked.connect(_on_bike_wrecked)
	bike.damaged.connect(_on_bike_damaged)

	cam.target = bike
	cam.snap()
	foot_cam.snap_to(Vector3.FORWARD)
	foot_cam.make_current()

	hud = HUD.new()
	add_child(hud)

	_spawn_kaijus()
	_spawn_giant_worms()
	for i in BLOB_COUNT:
		_spawn_blob(false)
	hud.flash("CHAINSAWBIKE\nSaw the Kaiju into pieces!", 4.0)
	_set_mode(false)


func _enter_tree() -> void:
	# The bike was tuned at 120 physics steps per second; put it back when leaving the scene.
	_old_ticks = Engine.physics_ticks_per_second
	_old_steps = Engine.max_physics_steps_per_frame
	Engine.physics_ticks_per_second = 120
	Engine.max_physics_steps_per_frame = 12


func _exit_tree() -> void:
	Engine.physics_ticks_per_second = _old_ticks
	Engine.max_physics_steps_per_frame = _old_steps
	Engine.time_scale = 1.0


# ---------------------------------------------------------------- on foot / riding

func can_mount() -> bool:
	return not riding and bike.alive and player.global_position.distance_to(bike.global_position) < mount_distance


func _physics_process(_delta: float) -> void:
	if game_over:
		return
	if Input.is_action_just_pressed("interact"):
		if riding:
			player.dismount()
			_set_mode(false)
		elif can_mount():
			player.mount(bike)
			_set_mode(true)
	elif not riding and Input.is_action_just_pressed("reset"):
		_call_bike()


func _set_mode(now_riding: bool) -> void:
	riding = now_riding
	if riding:
		cam.global_transform = foot_cam.global_transform
		cam.begin_from_here()
		cam.make_current()
	else:
		foot_cam.snap_to(player.get_aim_facing())
		foot_cam.make_current()
	hud.set_mode(riding)
	var hero: Node3D = bike if riding else player
	for k in kaijus:
		if is_instance_valid(k):
			k.target = hero
	for b in get_tree().get_nodes_in_group("blob"):
		b.target = hero


## Puts the bike down next to Theta (in case it is parked somewhere out of reach).
func _call_bike() -> void:
	var fwd: Vector3 = player.facing_dir
	var pos: Vector3 = player.global_position + fwd.cross(Vector3.UP) * 2.0 * Bike.SIZE
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 3.0, pos + Vector3.DOWN * 200.0, 1, [player.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit and hit.normal.y > 0.8:
		bike.place_at(hit.position, fwd)


func _on_player_hurt(amount: float) -> void:
	bike.take_damage(amount)       # bike and rider share one health bar


func _process(_delta: float) -> void:
	var left := 0
	for k in kaijus:
		if is_instance_valid(k) and not k.dead:
			left += 1
	hud.refresh(bike, score, left, kaiju_total)
	hud.prompt("F  ride" if can_mount() and not game_over else "")
	if riding and Input.is_action_just_pressed("camera"):
		cam.cinematic = not cam.cinematic
		hud.flash("Cinematic camera " + ("ON" if cam.cinematic else "OFF"), 1.5)
	if Input.is_action_just_pressed("restart"):
		Engine.time_scale = 1.0
		get_tree().reload_current_scene()


# ---------------------------------------------------------------------------

func _spawn_kaijus() -> void:
	var candidates: Array = []
	for b in city.buildings:
		if not b.boundary and b.size.y >= 28.0 and b.size.x >= 12.0 and b.size.z >= 12.0:
			candidates.append(b)
	# The first Kaiju goes on the tall building nearest the start (like the sketch).
	candidates.sort_custom(func(a, b): return a.center.distance_to(city.spawn_point) < b.center.distance_to(city.spawn_point))
	var chosen: Array = []
	for b in candidates:
		if chosen.size() >= KAIJU_COUNT:
			break
		var ok := true
		for c in chosen:
			if c.center.distance_to(b.center) < 90.0:
				ok = false
				break
		if ok:
			chosen.append(b)
	for b in chosen:
		var k := Kaiju.new()
		k.setup(b, rng)
		k.target = player
		add_child(k)
		k.died.connect(_on_kaiju_died)
		k.segment_cut.connect(_on_segment_cut)
		kaijus.append(k)
	kaiju_total = kaijus.size()
	cam.kaijus = kaijus


## Big rideable robot worms, each looping round a city block on the roads.
func _spawn_giant_worms() -> void:
	var step := City.BLOCK + City.ROAD
	var first := -city.half_size + City.ROAD * 0.5
	# [block x, block z, start (0..1 round the loop), speed]
	for w in [[0, 3, 0.1, 5.0], [3, 1, 0.6, 6.0], [3, 4, 0.35, 4.5]]:
		var x0: float = first + w[0] * step
		var z0: float = first + w[1] * step
		var worm := GiantWorm.new()
		worm.name = "GiantWorm%d" % giant_worms.size()
		worm.setup(Rect2(x0, z0, step, step), w[2], w[3])
		add_child(worm)
		giant_worms.append(worm)


func _spawn_blob(far_from_bike: bool) -> void:
	if city.road_points.is_empty():
		return
	var p: Vector3 = city.road_points[rng.randi() % city.road_points.size()]
	for attempt in 10:
		var d := p.distance_to(player.global_position)
		if d > (60.0 if far_from_bike else 25.0) and d < 220.0:
			break
		p = city.road_points[rng.randi() % city.road_points.size()]
	var blob := Blob.new()
	blob.target = bike if riding else player
	add_child(blob)
	blob.global_position = p + Vector3(rng.randf_range(-5, 5), 1.0, rng.randf_range(-5, 5))
	blob.killed.connect(_on_blob_killed)


func _on_blob_killed(_blob: Blob, by_speed: bool) -> void:
	var pts := 100 + (int(bike.linear_velocity.length() * 3.6) if by_speed else 0)
	score += pts
	cam.shake(0.25)
	get_tree().create_timer(3.0).timeout.connect(_spawn_blob.bind(true))


func _on_segment_cut(_k: Kaiju) -> void:
	score += 150
	cam.shake(0.5)


func _on_kaiju_died(_k: Kaiju) -> void:
	score += 1000
	cam.shake(1.0)
	hud.flash("KAIJU SLAIN!", 2.0)
	_slow_mo(0.3, 0.9)
	var left := 0
	for k in kaijus:
		if is_instance_valid(k) and not k.dead:
			left += 1
	if left == 0 and not game_over:
		game_over = true
		hud.flash("CITY SAVED!\nScore %d\nPress ENTER to play again" % score, 999.0)


func _on_bike_damaged(_amount: float) -> void:
	cam.shake(0.35)


func _on_bike_wrecked() -> void:
	if game_over:
		return
	game_over = true
	player.alive = false
	_slow_mo(0.25, 1.2)
	hud.flash("WRECKED\nScore %d\nPress ENTER to try again" % score, 999.0)


func _slow_mo(scale: float, real_seconds: float) -> void:
	Engine.time_scale = scale
	get_tree().create_timer(real_seconds, true, false, true).timeout.connect(func(): Engine.time_scale = 1.0)


# ---------------------------------------------------------------------------

func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var psm := ProceduralSkyMaterial.new()
	psm.sky_top_color = Color(0.08, 0.1, 0.25)
	psm.sky_horizon_color = Color(0.95, 0.45, 0.3)
	psm.ground_horizon_color = Color(0.4, 0.25, 0.25)
	psm.ground_bottom_color = Color(0.05, 0.05, 0.07)
	sky.sky_material = psm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.fog_enabled = true
	env.fog_light_color = Color(0.55, 0.38, 0.4)
	env.fog_density = 0.003
	env.ssao_enabled = true
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-32, 35, 0)
	sun.light_color = Color(1.0, 0.82, 0.65)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 180.0
	add_child(sun)


func _setup_input() -> void:
	_action("throttle", [_key(KEY_W), _key(KEY_UP), _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)])
	_action("brake", [_key(KEY_S), _key(KEY_DOWN), _axis(JOY_AXIS_TRIGGER_LEFT, 1.0)])
	_action("steer_left", [_key(KEY_A), _key(KEY_LEFT), _axis(JOY_AXIS_LEFT_X, -1.0)])
	_action("steer_right", [_key(KEY_D), _key(KEY_RIGHT), _axis(JOY_AXIS_LEFT_X, 1.0)])
	_action("boost", [_key(KEY_SPACE), _button(JOY_BUTTON_A)])
	_action("stick", [_key(KEY_SHIFT), _button(JOY_BUTTON_LEFT_SHOULDER)])
	_action("reset", [_key(KEY_R), _button(JOY_BUTTON_Y)])
	_action("camera", [_key(KEY_C), _button(JOY_BUTTON_BACK)])
	_action("restart", [_key(KEY_ENTER), _button(JOY_BUTTON_START)])


func _action(action_name: String, events: Array) -> void:
	if InputMap.has_action(action_name):
		return
	InputMap.add_action(action_name, 0.15)
	for e in events:
		InputMap.action_add_event(action_name, e)


func _key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	return e


func _axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = value
	return e


func _button(button: JoyButton) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	return e
