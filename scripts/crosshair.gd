extends Control
## Dot + ring in the middle of the screen: where Theta shoots.


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


func _draw() -> void:
	var c := size * 0.5
	draw_arc(c, 11.0, 0.0, TAU, 32, Color(0, 0, 0, 0.5), 4.0, true)
	draw_arc(c, 11.0, 0.0, TAU, 32, Color(1, 1, 1, 0.85), 2.0, true)
	draw_circle(c, 2.5, Color(1, 1, 1, 0.95))
