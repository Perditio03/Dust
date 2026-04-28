extends Control

@onready var bg = $Background
@onready var label = $Label
@onready var button = $Button
@onready var outline = $Outline

var dice_id: int = -1
var value: int = 1
var dice_type: String = "defense"
var is_selected: bool = false

signal toggled(dice_node, selected)

func _ready():
	button.pressed.connect(_on_pressed)

func setup(p_id: int, p_val: int, p_type: String, animate: bool = false):
	dice_id = p_id
	value = p_val
	dice_type = p_type
	
	_update_colors()
	
	if animate:
		_roll_animation()
	else:
		label.text = str(value)

func _update_colors():
	# Black/White ink style colors to match UI
	match dice_type:
		"defense": bg.color = Color(0.4, 0.4, 0.4) # Medium Gray
		"attack": bg.color = Color(0.2, 0.2, 0.2) # Dark Gray
		"meditation": bg.color = Color(0.6, 0.6, 0.6) # Light Gray
	outline.visible = is_selected

func _roll_animation():
	label.text = str(randi() % 6 + 1)
	var tween = create_tween()
	tween.tween_property(self, "scale", Vector2(1.2, 1.2), 0.1)
	for i in range(8):
		tween.tween_callback(func(): label.text = str(randi() % 6 + 1)).set_delay(0.05)
	tween.tween_callback(func(): label.text = str(value)).set_delay(0.05)
	tween.tween_property(self, "scale", Vector2(1.0, 1.0), 0.1)

func _on_pressed():
	is_selected = !is_selected
	_update_colors()
	toggled.emit(self, is_selected)

func _get_drag_data(at_position):
	if not is_selected:
		_on_pressed()
	if not is_selected:
		return null
	var preview = ColorRect.new()
	preview.size = Vector2(60, 60)
	preview.color = bg.color
	var l = Label.new()
	l.text = str(value)
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	preview.add_child(l)
	set_drag_preview(preview)
	return {"type": "dice", "id": dice_id, "val": value, "source_type": dice_type}
