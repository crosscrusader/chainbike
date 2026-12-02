class_name HUD
extends CanvasLayer

var _speed: Label
var _score: Label
var _kaiju: Label
var _msg: Label
var _hp: ProgressBar
var _boost: ProgressBar
var _msg_time := 0.0
var _help: Label
var _prompt: Label

const HELP_BIKE := "W / RT  throttle      S / LT  brake / reverse\nA D / stick  steer + lean      SPACE / A  boost      SHIFT / LB  hold to stick to any surface\nMOUSE / RB  shoot      F / B  get off      R / Y  reset bike\nIn the air: W = nose down, S = nose up      C  cinematic camera      ENTER  restart"
const HELP_FOOT := "WASD  run      SPACE  jump      SHIFT  crouch / roll (SPACE jumps out of a roll)\nMOUSE / RB  shoot where the camera points\nF / B  ride the bike when you are next to it      R / Y  call the bike      ENTER  restart"


const FONT := preload("res://assets/fonts/BodoniXT.ttf")


func _ready() -> void:
	_speed = _label(32, Vector2(1, 1), Rect2(-360, -76, 330, 46))
	_speed.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_score = _label(22, Vector2(0, 0), Rect2(30, 20, 400, 30))
	_kaiju = _label(18, Vector2(0, 0), Rect2(30, 50, 400, 26))
	_hp = _bar(Vector2(30, 84), Color(0.9, 0.15, 0.1))
	_boost = _bar(Vector2(30, 110), Color(0.2, 0.7, 1.0))
	_msg = _label(34, Vector2(0.5, 0), Rect2(-500, 140, 1000, 120))
	_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	_prompt = _label(20, Vector2(0.5, 1), Rect2(-300, -200, 600, 30))
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_help = _label(13, Vector2(0, 1), Rect2(30, -100, 760, 84))
	_help.modulate = Color(1, 1, 1, 0.75)


## anchor: (0..1, 0..1) point of the screen; rect: offsets from that anchor.
func _label(font_size: int, anchor: Vector2, rect: Rect2) -> Label:
	var l := Label.new()
	l.anchor_left = anchor.x
	l.anchor_right = anchor.x
	l.anchor_top = anchor.y
	l.anchor_bottom = anchor.y
	l.offset_left = rect.position.x
	l.offset_top = rect.position.y
	l.offset_right = rect.position.x + rect.size.x
	l.offset_bottom = rect.position.y + rect.size.y
	l.add_theme_font_override("font", FONT)
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	add_child(l)
	return l


func _bar(pos: Vector2, color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.position = pos
	bar.size = Vector2(220, 16)
	bar.show_percentage = false
	bar.max_value = 1.0
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.5)
	bar.add_theme_stylebox_override("fill", fill)
	bar.add_theme_stylebox_override("background", bg)
	add_child(bar)
	return bar


func refresh(bike: Bike, score: int, kaiju_left: int, kaiju_total: int) -> void:
	_speed.text = "%d km/h" % int(bike.linear_velocity.length() * 3.6)
	_score.text = "SCORE %d" % score
	_kaiju.text = "KAIJU %d / %d" % [kaiju_left, kaiju_total]
	_hp.value = bike.hp / bike.max_hp
	_boost.value = bike.boost_fuel


func set_mode(riding: bool) -> void:
	_help.text = HELP_BIKE if riding else HELP_FOOT
	_speed.visible = riding
	_boost.visible = riding


func prompt(text: String) -> void:
	_prompt.text = text


func flash(text: String, duration := 2.5) -> void:
	_msg.text = text
	_msg.modulate.a = 1.0
	_msg_time = duration


func _process(delta: float) -> void:
	if _msg_time > 0.0:
		_msg_time -= delta
		if _msg_time < 0.5:
			_msg.modulate.a = maxf(_msg_time / 0.5, 0.0)
