extends Control

@onready var vbox_container = $VBoxContainer
@onready var title_label = $VBoxContainer/TitleLabel
@onready var col1_container = $VBoxContainer/HBoxContainer/ScrollContainer/Col1Container
@onready var col2_container = $VBoxContainer/HBoxContainer/ScrollContainer2/Col2Container
@onready var col3_container = $VBoxContainer/HBoxContainer/ScrollContainer3/Col3Container
@onready var ready_btn = $VBoxContainer/ReadyButton
@onready var leave_btn = $VBoxContainer/LeaveRoomButton
@onready var status_label = $StatusLabel

const ArtifactCard = preload("res://Scenes/Prefabs/ArtifactCard.tscn")

var selected_col1: String = ""
var selected_col2: String = ""
var selected_col3: String = ""
var card_nodes_by_column := {
	1: [],
	2: [],
	3: [],
}

var mode_bar: HBoxContainer
var demo_mode_btn: Button
var experimental_mode_btn: Button
var draft_mode_btn: Button
var draft_another_btn: Button
var swap_btn: Button
var mode_hint_label: Label
var preview_overlay: Button
var preview_title_label: Label
var preview_texture_rect: TextureRect
var preview_hint_label: Label

func _ready():
	_ensure_mode_bar()
	_ensure_preview_overlay()
	_populate_grid(CardDatabase.get_all_column_1_artifacts(), col1_container, 1)
	_populate_grid(CardDatabase.get_all_column_2_artifacts(), col2_container, 2)
	_populate_grid(CardDatabase.get_all_column_3_artifacts(), col3_container, 3)

	ready_btn.pressed.connect(_on_ready_pressed)
	leave_btn.pressed.connect(_on_leave_pressed)
	GameManager.deck_building_complete.connect(_on_deck_building_complete)
	GameManager.hotseat_turn_changed.connect(_on_hotseat_turn_changed)
	GameManager.draft_state_changed.connect(_on_draft_state_changed)
	NetworkManager.player_disconnected.connect(_on_opponent_disconnected)

	if GameManager.is_local_hotseat():
		_apply_hotseat_turn(GameManager.local_hotseat_selection_player)
	else:
		_apply_mode_state()

func _ensure_mode_bar():
	mode_bar = HBoxContainer.new()
	mode_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	mode_bar.add_theme_constant_override("separation", 8)

	demo_mode_btn = Button.new()
	demo_mode_btn.text = "演示预设"
	demo_mode_btn.pressed.connect(_on_demo_mode_pressed)
	mode_bar.add_child(demo_mode_btn)

	experimental_mode_btn = Button.new()
	experimental_mode_btn.text = "实验全卡池"
	experimental_mode_btn.pressed.connect(_on_experimental_mode_pressed)
	mode_bar.add_child(experimental_mode_btn)

	draft_mode_btn = Button.new()
	draft_mode_btn.text = "标准轮选"
	draft_mode_btn.pressed.connect(_on_draft_mode_pressed)
	mode_bar.add_child(draft_mode_btn)

	draft_another_btn = Button.new()
	draft_another_btn.pressed.connect(_on_draft_another_pressed)
	mode_bar.add_child(draft_another_btn)

	swap_btn = Button.new()
	swap_btn.text = "交换预设"
	swap_btn.pressed.connect(_on_swap_demo_pressed)
	mode_bar.add_child(swap_btn)

	mode_hint_label = Label.new()
	mode_hint_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	mode_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mode_bar.add_child(mode_hint_label)

	vbox_container.add_child(mode_bar)
	vbox_container.move_child(mode_bar, 1)

func _ensure_preview_overlay():
	if preview_overlay != null:
		return
	preview_overlay = Button.new()
	preview_overlay.visible = false
	preview_overlay.flat = true
	preview_overlay.focus_mode = Control.FOCUS_NONE
	preview_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	preview_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	var transparent_style := StyleBoxFlat.new()
	transparent_style.bg_color = Color(0, 0, 0, 0)
	preview_overlay.add_theme_stylebox_override("normal", transparent_style)
	preview_overlay.add_theme_stylebox_override("hover", transparent_style)
	preview_overlay.add_theme_stylebox_override("pressed", transparent_style)
	preview_overlay.add_theme_stylebox_override("focus", transparent_style)
	preview_overlay.pressed.connect(_hide_artifact_preview)
	add_child(preview_overlay)

	var backdrop := ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0, 0, 0, 0.86)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_overlay.add_child(backdrop)

	preview_title_label = Label.new()
	preview_title_label.set_anchors_preset(Control.PRESET_TOP_WIDE)
	preview_title_label.offset_top = 20
	preview_title_label.offset_bottom = 68
	preview_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	preview_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	preview_title_label.add_theme_font_size_override("font_size", 28)
	preview_title_label.add_theme_color_override("font_color", Color(1, 1, 1, 1))
	preview_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_overlay.add_child(preview_title_label)

	preview_texture_rect = TextureRect.new()
	preview_texture_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	preview_texture_rect.offset_left = 120
	preview_texture_rect.offset_top = 80
	preview_texture_rect.offset_right = -120
	preview_texture_rect.offset_bottom = -90
	preview_texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview_texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview_texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_overlay.add_child(preview_texture_rect)

	preview_hint_label = Label.new()
	preview_hint_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	preview_hint_label.offset_top = -56
	preview_hint_label.offset_bottom = -18
	preview_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	preview_hint_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	preview_hint_label.text = "点击大图关闭"
	preview_hint_label.add_theme_font_size_override("font_size", 20)
	preview_hint_label.add_theme_color_override("font_color", Color(0.92, 0.92, 0.92, 1))
	preview_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_overlay.add_child(preview_hint_label)

func _show_artifact_preview(card: Control):
	if preview_overlay == null:
		return
	if card == null or not card.has_method("get_preview_texture"):
		return
	var texture: Texture2D = card.get_preview_texture()
	if texture == null:
		return
	preview_texture_rect.texture = texture
	preview_title_label.text = card.get_display_name() if card.has_method("get_display_name") else ""
	preview_overlay.visible = true

func _hide_artifact_preview():
	if preview_overlay == null:
		return
	preview_overlay.visible = false

func _populate_grid(artifacts: Array, container: GridContainer, col_idx: int):
	for artifact in artifacts:
		var card = ArtifactCard.instantiate()
		container.add_child(card)
		card.setup(artifact.id, artifact.get("is_another", false), artifact)
		card.card_clicked.connect(_on_card_clicked.bind(col_idx))
		card_nodes_by_column[col_idx].append(card)

func _on_leave_pressed():
	NetworkManager.leave_game()
	GameManager.disable_local_hotseat()
	get_tree().change_scene_to_file("res://Scenes/MainLobby.tscn")

func _on_opponent_disconnected(_id):
	NetworkManager.leave_game()
	get_tree().change_scene_to_file("res://Scenes/MainLobby.tscn")

func _on_deck_building_complete():
	get_tree().change_scene_to_file("res://Scenes/BattleScene.tscn")

func _on_card_clicked(card: Control, col_idx: int):
	if GameManager.is_demo_preset_mode():
		_show_artifact_preview(card)
		return
	if GameManager.is_standard_draft_mode():
		if _try_handle_draft_card_click(card, col_idx):
			return
		_show_artifact_preview(card)
		return

	var container = card.get_parent()
	for child in container.get_children():
		child.set_selected(false)

	card.set_selected(true)
	var real_id := _card_real_id(card)
	_set_selected_id(col_idx, real_id)
	_refresh_title_and_status()
	_update_ready_btn()
	_show_artifact_preview(card)

func _on_ready_pressed():
	ready_btn.disabled = true
	if GameManager.is_standard_draft_mode():
		status_label.text = "正在生成轮选牌池..."
		_send_draft_action("start", {"another_enabled": GameManager.is_standard_draft_another_enabled()})
		return
	if GameManager.is_local_hotseat():
		status_label.text = "已锁定当前套牌，请交给下一位玩家。"
		GameManager.submit_loadout(selected_col1, selected_col2, selected_col3)
		return
	status_label.text = "已锁定套牌，等待另一位玩家。"
	if multiplayer.is_server():
		GameManager.submit_loadout(selected_col1, selected_col2, selected_col3)
	else:
		GameManager.submit_loadout.rpc_id(1, selected_col1, selected_col2, selected_col3)

func _on_hotseat_turn_changed(player_id):
	_apply_hotseat_turn(int(player_id))

func _on_draft_state_changed(_state):
	_apply_mode_state()

func _apply_hotseat_turn(_player_id: int):
	if not GameManager.is_demo_preset_mode() and not GameManager.is_standard_draft_mode():
		selected_col1 = ""
		selected_col2 = ""
		selected_col3 = ""
	_update_selection_visuals()
	_apply_mode_state()

func _on_demo_mode_pressed():
	if not _can_change_mode():
		return
	GameManager.use_demo_preset_mode()
	_apply_mode_state()

func _on_experimental_mode_pressed():
	if not _can_change_mode():
		return
	GameManager.use_experimental_mode()
	_apply_mode_state()

func _on_draft_mode_pressed():
	if not _can_change_mode():
		return
	GameManager.use_standard_draft_mode()
	_apply_mode_state()

func _on_draft_another_pressed():
	if not GameManager.is_standard_draft_mode() or GameManager.is_standard_draft_started():
		return
	var next_enabled := not GameManager.is_standard_draft_another_enabled()
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server() and not GameManager.is_local_hotseat():
		GameManager.request_standard_draft_action.rpc_id(1, "set_another_enabled", {"enabled": next_enabled})
	else:
		GameManager.request_standard_draft_action("set_another_enabled", {"enabled": next_enabled})

func _on_swap_demo_pressed():
	if not _can_change_mode():
		return
	GameManager.toggle_demo_preset_swap()
	_apply_mode_state()

func _can_change_mode() -> bool:
	if GameManager.is_standard_draft_started():
		return false
	if GameManager.is_local_hotseat() and not GameManager.player_loadouts.is_empty():
		return false
	return true

func _controlled_player_id() -> int:
	if GameManager.is_local_hotseat():
		return int(GameManager.local_hotseat_selection_player)
	if multiplayer.has_multiplayer_peer():
		return 1 if multiplayer.is_server() else int(multiplayer.get_unique_id())
	return 1

func _current_slot_index() -> int:
	if GameManager.is_standard_draft_mode() and GameManager.is_standard_draft_started():
		var actor_id := GameManager.get_standard_draft_actor_id()
		if actor_id != 0:
			return actor_id
	if GameManager.is_local_hotseat():
		return int(GameManager.local_hotseat_selection_player)
	if multiplayer.has_multiplayer_peer():
		return 1 if multiplayer.is_server() else 2
	return 1

func _card_real_id(card: Control) -> String:
	return ("A" if card.is_another else "") + card.card_id

func _selected_id_for_column(col_idx: int) -> String:
	match col_idx:
		1:
			return selected_col1
		2:
			return selected_col2
		3:
			return selected_col3
	return ""

func _set_selected_id(col_idx: int, card_id: String):
	match col_idx:
		1:
			selected_col1 = card_id
		2:
			selected_col2 = card_id
		3:
			selected_col3 = card_id

func _apply_mode_state():
	_refresh_mode_controls()
	if GameManager.is_demo_preset_mode():
		_apply_demo_preset_selection()
	elif GameManager.is_standard_draft_mode():
		_apply_standard_draft_selection()
	else:
		_apply_experimental_selection()
	_refresh_title_and_status()
	_update_ready_btn()

func _refresh_mode_controls():
	if demo_mode_btn == null:
		return
	demo_mode_btn.disabled = GameManager.is_demo_preset_mode() or not _can_change_mode()
	experimental_mode_btn.disabled = GameManager.is_experimental_deck_mode() or not _can_change_mode()
	draft_mode_btn.disabled = GameManager.is_standard_draft_mode() or not _can_change_mode()
	swap_btn.visible = GameManager.is_demo_preset_mode()
	swap_btn.disabled = not _can_change_mode()
	draft_another_btn.visible = GameManager.is_standard_draft_mode()
	draft_another_btn.disabled = GameManager.is_standard_draft_started()
	draft_another_btn.text = "异相：开" if GameManager.is_standard_draft_another_enabled() else "异相：关"

func _apply_demo_preset_selection():
	var loadout := GameManager.get_demo_preset_loadout(_current_slot_index())
	for i in range(min(loadout.size(), 3)):
		_set_selected_id(i + 1, str(loadout[i]))
	for col_idx in [1, 2, 3]:
		var selected_id := _selected_id_for_column(col_idx)
		for card in card_nodes_by_column[col_idx]:
			var is_selected := _card_real_id(card) == selected_id
			card.visible = is_selected
			card.button.disabled = false
			card.set_selected(is_selected)
			card.set_status("", "inactive")

func _apply_experimental_selection():
	for col_idx in [1, 2, 3]:
		for card in card_nodes_by_column[col_idx]:
			card.visible = true
			card.button.disabled = false
			card.set_status("", "inactive")
	_update_selection_visuals()

func _draft_pool_contains(real_id: String, state: Dictionary) -> bool:
	if real_id.begins_with("A"):
		return false
	var pool: Dictionary = state.get("pool", {})
	for column in [1, 2, 3]:
		if pool.get(str(column), []).has(real_id):
			return true
	return false

func _draft_missing_columns(state: Dictionary, player_id: int) -> Array:
	var assignments: Dictionary = state.get("assignments", {})
	var loadout: Array = assignments.get(str(player_id), ["", "", ""]).duplicate()
	var missing: Array = []
	for column in [1, 2, 3]:
		if str(loadout[column - 1]) == "":
			missing.append(column)
	return missing

func _is_draft_card_actionable(real_id: String, col_idx: int, state: Dictionary) -> bool:
	if not bool(state.get("started", false)):
		return false
	if _controlled_player_id() != GameManager.get_standard_draft_actor_id():
		return false
	var phase := str(state.get("phase", ""))
	var current_column := int(state.get("current_column", 0))
	match phase:
		"ban":
			return _draft_pool_contains(real_id, state)
		"pick_same_column":
			return not real_id.begins_with("A") and col_idx == current_column and _draft_pool_contains(real_id, state)
		"open_pick":
			return _draft_pool_contains(real_id, state)
		"double_pick":
			if real_id.begins_with("A") or not _draft_pool_contains(real_id, state):
				return false
			return state.get("double_pick_columns", []).has(col_idx) and not state.get("double_picked_columns", []).has(col_idx)
		"final_pick":
			if real_id.begins_with("A") or not _draft_pool_contains(real_id, state):
				return false
			var first_player_id := int(state.get("first_player_id", 0))
			var missing_columns := _draft_missing_columns(state, first_player_id)
			return missing_columns.size() == 1 and int(missing_columns[0]) == col_idx
		"variant_choice":
			var pending_variant: Dictionary = state.get("pending_variant", {})
			if pending_variant.is_empty():
				return false
			var base_card_id := str(pending_variant.get("base_card_id", ""))
			var allowed_cards: Array = [base_card_id]
			var another_card_id := CardCatalog.get_another_card_id(base_card_id)
			if another_card_id != "":
				allowed_cards.append(another_card_id)
			return allowed_cards.has(real_id)
	return false

func _apply_standard_draft_selection():
	var state := GameManager.get_standard_draft_state()
	for col_idx in [1, 2, 3]:
		for card in card_nodes_by_column[col_idx]:
			var real_id := _card_real_id(card)
			card.set_selected(false)
			card.set_status("", "inactive")
			if not bool(state.get("started", false)):
				card.visible = not card.is_another
				card.button.disabled = false
				continue
			if str(state.get("phase", "")) == "variant_choice":
				var pending_variant: Dictionary = state.get("pending_variant", {})
				var base_card_id := str(pending_variant.get("base_card_id", ""))
				var allowed_cards: Array = [base_card_id]
				var another_card_id := CardCatalog.get_another_card_id(base_card_id)
				if another_card_id != "":
					allowed_cards.append(another_card_id)
				card.visible = allowed_cards.has(real_id)
				card.button.disabled = not _is_draft_card_actionable(real_id, col_idx, state)
				if card.visible and not card.button.disabled:
					card.set_status("可选", "ultimate_charging")
				continue
			card.visible = _draft_pool_contains(real_id, state)
			card.button.disabled = not _is_draft_card_actionable(real_id, col_idx, state)
			if card.visible and not card.button.disabled:
				card.set_status("可选", "left_active")

func _update_selection_visuals():
	for col_idx in [1, 2, 3]:
		var selected_id := _selected_id_for_column(col_idx)
		for card in card_nodes_by_column[col_idx]:
			card.set_selected(_card_real_id(card) == selected_id)

func _draft_phase_text(state: Dictionary) -> String:
	match str(state.get("phase", "")):
		"await_start":
			return "等待开始"
		"ban":
			return "先手移除 1 张神器"
		"pick_same_column":
			return "后手从同列拿取 1 张"
		"open_pick":
			return "先手从剩余牌池拿取 1 张"
		"double_pick":
			return "后手分别从两列各拿取 1 张"
		"final_pick":
			return "先手从缺失列中拿取最后 1 张"
		"variant_choice":
			return "选择原版或异相"
		"completed":
			return "轮选完成"
	return "标准轮选"

func _draft_assignment_text(state: Dictionary, player_id: int) -> String:
	var loadout: Array = state.get("assignments", {}).get(str(player_id), ["", "", ""]).duplicate()
	for i in range(loadout.size()):
		if str(loadout[i]) == "":
			loadout[i] = "未定"
	return " / ".join(loadout)

func _remaining_pool_text(state: Dictionary) -> String:
	var parts: Array = []
	var pool: Dictionary = state.get("pool", {})
	for column in [1, 2, 3]:
		var cards: Array = pool.get(str(column), [])
		if cards.is_empty():
			continue
		parts.append("第 %d 列：%s" % [column, " / ".join(cards)])
	return "    ".join(parts)

func _refresh_title_and_status():
	var slot_index := _current_slot_index()
	if GameManager.is_demo_preset_mode():
		var p1_loadout := " / ".join(GameManager.get_demo_preset_loadout(1))
		var p2_loadout := " / ".join(GameManager.get_demo_preset_loadout(2))
		title_label.text = "演示预设对局"
		mode_hint_label.text = "玩家 1：%s    对阵    玩家 2：%s" % [p1_loadout, p2_loadout]
		status_label.text = "玩家 %d 将使用：%s" % [slot_index, " / ".join(GameManager.get_demo_preset_loadout(slot_index))]
		return

	if GameManager.is_standard_draft_mode():
		var state := GameManager.get_standard_draft_state()
		title_label.text = "标准轮选"
		if not bool(state.get("started", false)):
			mode_hint_label.text = "每列随机抽取 3 张标准神器组成 9 张牌池，再按规则完成轮选。"
			status_label.text = "异相：%s。点击“开始标准轮选”生成牌池。" % ("开启" if GameManager.is_standard_draft_another_enabled() else "关闭")
			return
		var first_player_id := int(state.get("first_player_id", 0))
		var second_player_id := int(state.get("second_player_id", 0))
		var actor_id := GameManager.get_standard_draft_actor_id()
		mode_hint_label.text = "先手：玩家 %d    后手：玩家 %d    当前步骤：%s" % [
			first_player_id,
			second_player_id,
			_draft_phase_text(state),
		]
		var lines: Array = []
		if actor_id != 0:
			lines.append("当前操作：玩家 %d" % actor_id)
		lines.append("玩家 %d：%s" % [first_player_id, _draft_assignment_text(state, first_player_id)])
		lines.append("玩家 %d：%s" % [second_player_id, _draft_assignment_text(state, second_player_id)])
		var remaining_pool := _remaining_pool_text(state)
		if remaining_pool != "":
			lines.append("剩余牌池：%s" % remaining_pool)
		var history: Array = state.get("history", [])
		if not history.is_empty():
			lines.append("最近记录：%s" % str(history[history.size() - 1]))
		status_label.text = "\n".join(lines)
		return

	mode_hint_label.text = "实验模式：每列任选 1 张 C/A 神器。"
	if GameManager.is_local_hotseat():
		title_label.text = "玩家 %d 选牌" % slot_index
		status_label.text = "请为三列各选择 1 张神器。"
	else:
		title_label.text = "选择你的套牌"
		status_label.text = "当前为实验全卡池模式。"

func _update_ready_btn():
	if GameManager.is_standard_draft_mode():
		if GameManager.is_standard_draft_started():
			ready_btn.disabled = true
			ready_btn.text = "轮选进行中"
		else:
			ready_btn.disabled = false
			ready_btn.text = "开始标准轮选"
		return
	if selected_col1 != "" and selected_col2 != "" and selected_col3 != "":
		ready_btn.disabled = false
		ready_btn.text = "锁定演示套牌" if GameManager.is_demo_preset_mode() else "锁定当前套牌"
	else:
		ready_btn.disabled = true
		ready_btn.text = "请为三列各选择 1 张神器"

func _try_handle_draft_card_click(card: Control, col_idx: int) -> bool:
	var state := GameManager.get_standard_draft_state()
	if not bool(state.get("started", false)):
		return false
	var real_id := _card_real_id(card)
	if not _is_draft_card_actionable(real_id, col_idx, state):
		return false
	if str(state.get("phase", "")) == "variant_choice":
		status_label.text = "已提交异相选择，等待同步..."
		_send_draft_action("choose_variant", {"card_id": real_id})
	else:
		status_label.text = "已提交轮选操作，等待同步..."
		_send_draft_action("pick_card", {"card_id": real_id})
	return true

func _send_draft_action(action_type: String, payload: Dictionary = {}):
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server() and not GameManager.is_local_hotseat():
		GameManager.request_standard_draft_action.rpc_id(1, action_type, payload)
	else:
		GameManager.request_standard_draft_action(action_type, payload)
