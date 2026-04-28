extends Control

@onready var texture_rect = $TextureRect
@onready var selection_outline = $SelectionOutline
@onready var name_label = $NameLabel
@onready var status_badge = $StatusBadge
@onready var status_label = $StatusBadge/StatusLabel
@onready var left_indicator = $LeftIndicator
@onready var right_indicator = $RightIndicator
@onready var charge_badge = $ChargeBadge
@onready var charge_label = $ChargeBadge/ChargeLabel
@onready var stack_badge = $StackBadge
@onready var stack_label = $StackBadge/StackLabel
@onready var dice_grid = $DiceGrid
@onready var button = $Button
@onready var activate_btn = $ActivateBtn

var card_id: String
var is_another: bool
var card_data: Dictionary
var inspect_btn: Button
var _status_text := ""
var _status_kind := "inactive"

const STATUS_STYLES := {
	"inactive": {
		"bg": Color(0.16, 0.20, 0.24, 0.92),
		"fg": Color(0.90, 0.93, 0.97, 1.0),
	},
	"left_active": {
		"bg": Color(0.12, 0.38, 0.42, 0.94),
		"fg": Color(0.91, 0.99, 1.0, 1.0),
	},
	"right_active": {
		"bg": Color(0.15, 0.28, 0.50, 0.94),
		"fg": Color(0.92, 0.96, 1.0, 1.0),
	},
	"used_this_turn": {
		"bg": Color(0.44, 0.33, 0.14, 0.94),
		"fg": Color(1.0, 0.95, 0.80, 1.0),
	},
	"ultimate_charging": {
		"bg": Color(0.10, 0.35, 0.45, 0.95),
		"fg": Color(0.88, 0.98, 1.0, 1.0),
	},
	"ultimate_ready": {
		"bg": Color(0.58, 0.42, 0.11, 0.96),
		"fg": Color(1.0, 0.95, 0.78, 1.0),
	},
	"ultimate_used": {
		"bg": Color(0.33, 0.15, 0.15, 0.95),
		"fg": Color(1.0, 0.86, 0.86, 1.0),
	},
}

signal card_clicked(card_node)
signal activate_clicked(card_node)
signal inspect_clicked(card_node)

func _ready():
	_ensure_inspect_button()
	button.pressed.connect(_on_button_pressed)
	if activate_btn != null:
		activate_btn.pressed.connect(_on_activate_pressed)

func setup(id: String, p_is_another: bool, data: Dictionary):
	card_id = id
	is_another = p_is_another
	card_data = data

	var c_name = data.get("Cname", "")
	if c_name == "":
		c_name = data.get("Aname", "")
	if c_name == "":
		c_name = data.get("name", "未知神器")
	name_label.text = c_name

	var prefix = "A" if is_another else ""
	var img_path = "res://Assets/Images/%s%s.jpg" % [prefix, card_id]
	if ResourceLoader.exists(img_path):
		texture_rect.texture = load(img_path)
	else:
		texture_rect.texture = null
		push_warning("ArtifactCard: 导出包中缺少图片资源 %s" % img_path)

	if is_another:
		selection_outline.color = Color(0.6, 0.6, 0.6, 1.0)
	else:
		selection_outline.color = Color(0.9, 0.9, 0.9, 1.0)

func set_selected(selected: bool):
	selection_outline.visible = selected

func set_status(status_text: String, status_kind: String = "inactive"):
	_status_text = status_text
	_status_kind = status_kind
	_refresh_status_badge()

func _refresh_status_badge():
	var visible := _status_text != ""
	status_badge.visible = visible
	status_label.visible = visible
	if not visible:
		return
	var style: Dictionary = STATUS_STYLES.get(_status_kind, STATUS_STYLES["inactive"])
	status_label.text = _status_text
	status_badge.color = style.get("bg", STATUS_STYLES["inactive"]["bg"])
	status_label.add_theme_color_override("font_color", style.get("fg", STATUS_STYLES["inactive"]["fg"]))

func update_counters(charge: int, max_charge: int, stacks: int, max_stacks: int = -1):
	if max_charge > 0:
		charge_badge.visible = true
		charge_label.text = "充 %d/%d" % [charge, max_charge]
		if charge >= max_charge:
			charge_badge.color = Color(0.41, 0.29, 0.06, 0.95)
			charge_label.add_theme_color_override("font_color", Color(1, 0.8, 0))
		else:
			charge_badge.color = Color(0.06, 0.14, 0.22, 0.92) if charge > 0 else Color(0.06, 0.06, 0.06, 0.9)
			charge_label.add_theme_color_override("font_color", Color(0.8, 0.8, 0.8))
	else:
		charge_badge.visible = false

	if stacks > 0 or max_stacks > 0:
		stack_badge.visible = true
		stack_badge.color = Color(0.08, 0.17, 0.22, 0.92) if stacks > 0 else Color(0.06, 0.06, 0.06, 0.9)
		stack_label.add_theme_color_override("font_color", Color(0.3, 0.8, 1, 1) if stacks > 0 else Color(0.72, 0.78, 0.82, 1))
		if max_stacks > 0:
			stack_label.text = "层 %d/%d" % [stacks, max_stacks]
		else:
			stack_label.text = "层 %d" % stacks
	else:
		stack_badge.visible = false

func render_dice_on_artifact(dice_arr: Array, dice_prefab: PackedScene):
	for child in dice_grid.get_children():
		child.queue_free()

	for d in dice_arr:
		var d_node = dice_prefab.instantiate()
		dice_grid.add_child(d_node)
		d_node.setup(d.id, d.val, d.type, false)
		d_node.scale = Vector2(0.5, 0.5)
		d_node.mouse_filter = Control.MOUSE_FILTER_IGNORE

func set_activation_side(side: String):
	left_indicator.visible = side == "left"
	right_indicator.visible = side == "right"

func set_charge_info(charge: int, max_charge: int, is_ready: bool):
	pass

func _ensure_inspect_button():
	if inspect_btn != null and is_instance_valid(inspect_btn):
		return
	inspect_btn = Button.new()
	inspect_btn.name = "InspectBtn"
	inspect_btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	inspect_btn.offset_left = -60.0
	inspect_btn.offset_top = 70.0
	inspect_btn.offset_right = -8.0
	inspect_btn.offset_bottom = 98.0
	inspect_btn.focus_mode = Control.FOCUS_NONE
	inspect_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	inspect_btn.text = "\u67e5\u770b"
	inspect_btn.add_theme_font_size_override("font_size", 14)
	var normal_style := StyleBoxFlat.new()
	normal_style.bg_color = Color(0.08, 0.12, 0.16, 0.92)
	normal_style.corner_radius_top_left = 8
	normal_style.corner_radius_top_right = 8
	normal_style.corner_radius_bottom_right = 8
	normal_style.corner_radius_bottom_left = 8
	normal_style.border_width_left = 1
	normal_style.border_width_top = 1
	normal_style.border_width_right = 1
	normal_style.border_width_bottom = 1
	normal_style.border_color = Color(0.42, 0.58, 0.68, 0.95)
	var hover_style := normal_style.duplicate()
	hover_style.bg_color = Color(0.14, 0.20, 0.26, 0.96)
	inspect_btn.add_theme_stylebox_override("normal", normal_style)
	inspect_btn.add_theme_stylebox_override("hover", hover_style)
	inspect_btn.add_theme_stylebox_override("pressed", hover_style)
	inspect_btn.add_theme_stylebox_override("focus", hover_style)
	inspect_btn.pressed.connect(_on_inspect_pressed)
	add_child(inspect_btn)

func _on_button_pressed():
	card_clicked.emit(self)

func _on_activate_pressed():
	activate_clicked.emit(self)

func _on_inspect_pressed():
	inspect_clicked.emit(self)

func show_activate_btn(show: bool, btn_text: String = "发动"):
	if activate_btn != null:
		activate_btn.visible = show
		activate_btn.text = btn_text

func get_preview_texture() -> Texture2D:
	return texture_rect.texture

func get_display_name() -> String:
	return str(name_label.text)

func get_preview_card_id() -> String:
	return ("A" if is_another else "") + card_id

func get_preview_card_data() -> Dictionary:
	return card_data.duplicate(true)
