extends Node2D

@onready var phase_label = $CanvasLayer/UI/PhaseLabel
@onready var self_life_label = $CanvasLayer/UI/LifeSummaryPanel/Margin/VBox/SelfLifeLabel
@onready var opponent_life_label = $CanvasLayer/UI/LifeSummaryPanel/Margin/VBox/OpponentLifeLabel
@onready var opponent_dust_mark_panel = $CanvasLayer/UI/OpponentDustMarkPanel
@onready var opponent_dust_mark_hint = $CanvasLayer/UI/OpponentDustMarkPanel/Margin/VBox/Hint
@onready var player_dust_mark_panel = $CanvasLayer/UI/PlayerDustMarkPanel
@onready var player_dust_mark_hint = $CanvasLayer/UI/PlayerDustMarkPanel/Margin/VBox/Hint
@onready var state_label = $CanvasLayer/UI/StateLabel
@onready var dust_fall_label = $CanvasLayer/UI/DustFallLabel
@onready var next_phase_btn = $CanvasLayer/UI/NextPhaseButton
@onready var attack_btn = $CanvasLayer/UI/AttackButton
@onready var reroll_btn = $CanvasLayer/UI/RerollButton
@onready var end_reroll_btn = $CanvasLayer/UI/EndRerollButton
@onready var activation_panel = $CanvasLayer/UI/ActivationChoicePanel
@onready var btn_act_left = $CanvasLayer/UI/ActivationChoicePanel/BtnLeft
@onready var btn_act_right = $CanvasLayer/UI/ActivationChoicePanel/BtnRight
@onready var btn_act_cancel = $CanvasLayer/UI/ActivationChoicePanel/BtnCancel
@onready var trigger_panel = $CanvasLayer/UI/TriggerChoicePanel
@onready var trigger_label = $CanvasLayer/UI/TriggerChoicePanel/Label
@onready var btn_trg_def = $CanvasLayer/UI/TriggerChoicePanel/BtnToDefense
@onready var btn_trg_med = $CanvasLayer/UI/TriggerChoicePanel/BtnToMeditation
@onready var btn_trg_skip = $CanvasLayer/UI/TriggerChoicePanel/BtnSkip

@onready var dust_mark_btn = $CanvasLayer/UI/DustMarkBtn

var pending_activation_col = -1
var exit_room_btn: Button

@onready var player_slots = [
	$CanvasLayer/UI/PlayerArea/Slot1,
	$CanvasLayer/UI/PlayerArea/Slot2,
	$CanvasLayer/UI/PlayerArea/Slot3
]

@onready var opponent_slots = [
	$CanvasLayer/UI/OpponentArea/Slot1,
	$CanvasLayer/UI/OpponentArea/Slot2,
	$CanvasLayer/UI/OpponentArea/Slot3
]

const ArtifactCard = preload("res://Scenes/Prefabs/ArtifactCard.tscn")
const DicePrefab = preload("res://Scenes/Prefabs/Dice.tscn")

var dice_nodes = {} # dict of dice_id -> dice_node
var selected_dice_ids = []
var current_prompt_options: Array = []
var dynamic_prompt_buttons: Array = []
var hotseat_overlay: ColorRect
var hotseat_label: Label
var hotseat_button: Button
var artifact_preview_overlay: Control
var artifact_preview_title_label: Label
var artifact_preview_texture_rect: TextureRect
var artifact_preview_rules_label: RichTextLabel
var transient_notice_text := ""
var transient_notice_token := 0
var _last_hotseat_player := -1

func _local_player_id() -> int:
	return GameManager.get_view_player_id()

func _invoke_manager(method_name: String, args: Array = []):
	if GameManager.is_local_hotseat() or not multiplayer.has_multiplayer_peer():
		Callable(GameManager, method_name).callv(args)
		return
	match method_name:
		"request_full_sync":
			GameManager.request_full_sync.rpc_id(1)
		"request_reroll":
			GameManager.request_reroll.rpc_id(1, args[0] if args.size() > 0 else [])
		"request_advance_phase":
			GameManager.request_advance_phase.rpc_id(1)
		"respond_to_attack":
			GameManager.respond_to_attack.rpc_id(1, args[0] if args.size() > 0 else -1)
		"request_attack":
			GameManager.request_attack.rpc_id(1, args[0] if args.size() > 0 else [])
		"request_use_skill":
			GameManager.request_use_skill.rpc_id(1, args[0] if args.size() > 0 else 0, args[1] if args.size() > 1 else [])
		"request_dust_rise_action":
			GameManager.request_dust_rise_action.rpc_id(1, args[0] if args.size() > 0 else 0, args[1] if args.size() > 1 else "", args[2] if args.size() > 2 else [])
		"request_use_dust_mark":
			GameManager.request_use_dust_mark.rpc_id(1)
		"request_skip_dust_rise":
			GameManager.request_skip_dust_rise.rpc_id(1)
		"request_trigger_response":
			GameManager.request_trigger_response.rpc_id(1, args[0] if args.size() > 0 else "skip")

func _player_key(pid: int):
	if GameManager.game_state.players.has(pid):
		return pid
	var sp = str(pid)
	if GameManager.game_state.players.has(sp):
		return sp
	return null

func _current_prompt() -> Dictionary:
	if GameManager.game_state.has("pending_trigger"):
		return GameManager.game_state.pending_trigger
	if GameManager.game_state.has("prompts") and not GameManager.game_state.prompts.is_empty():
		return GameManager.game_state.prompts[0]
	return {}

func _has_pending_prompt() -> bool:
	return not _current_prompt().is_empty()

func _current_attack() -> Dictionary:
	if not GameManager.game_state.has("pending_attacks"):
		return {}
	if GameManager.game_state.pending_attacks.is_empty():
		return {}
	return GameManager.game_state.pending_attacks[0]

func _find_other_player_id(p_id: int) -> int:
	for pid in GameManager.game_state.players.keys():
		if int(pid) != p_id:
			return int(pid)
	return 0

func _set_phase_label_color(color: Color):
	phase_label.add_theme_color_override("font_color", color)

func _safe_player_state(player_id: int) -> Dictionary:
	var p_key = _player_key(player_id)
	if p_key == null:
		return {}
	return Dictionary(GameManager.game_state.players[p_key])

func _format_effective_stat(label: String, effective_value: int, base_value: int) -> String:
	if effective_value == base_value:
		return "%s %d" % [label, effective_value]
	return "%s %d（基础 %d）" % [label, effective_value, base_value]

func _timing_point_label(point: String) -> String:
	var labels := {
		"turn_start": "回合开始",
		"supply_before": "补充前",
		"supply_after": "补充后",
		"reroll_start": "重掷开始",
		"reroll_after_single": "单次重掷后",
		"reroll_end": "重掷结束",
		"dust_rise_activate": "尘起发动",
		"dust_rise_charge": "尘起充能",
		"dust_rise_skip": "尘起跳过",
		"main_start": "主要阶段开始",
		"main_end": "主要阶段结束",
		"skill_declare_before": "技能宣言前",
		"skill_cost_after": "技能消耗后",
		"attack_declared": "攻击宣言",
		"attack_created": "攻击创建",
		"defense_check": "防御判定",
		"attack_blocked": "抵挡后",
		"damage_before": "伤害前",
		"damage_after": "伤害后",
		"true_damage_before": "真实伤害前",
		"heal_after": "治疗后",
		"turn_end": "回合结束",
	}
	return str(labels.get(point, point))

func _attack_summary(current_attack: Dictionary, view_player_id: int) -> String:
	if current_attack.is_empty():
		return ""
	var attacker := int(current_attack.get("attacker", 0))
	var defender := int(current_attack.get("defender", 0))
	var attacker_text := "你" if attacker == view_player_id else "对手"
	var defender_text := "你" if defender == view_player_id else "对手"
	var damage := int(current_attack.get("damage", 0))
	var flags: Array = []
	if bool(current_attack.get("unblockable", false)):
		flags.append("不可抵挡")
	if bool(current_attack.get("virtual", false)):
		flags.append("技能发起")
	var suffix := ""
	if not flags.is_empty():
		suffix = "（%s）" % " / ".join(flags)
	return "攻击链: %s -> %s，当前伤害 %d%s" % [attacker_text, defender_text, damage, suffix]

func _build_view_context() -> Dictionary:
	var player_id := _local_player_id()
	var player_state := _safe_player_state(player_id)
	if player_state.is_empty():
		return {}
	var opponent_id := _find_other_player_id(player_id)
	var opponent_state := _safe_player_state(opponent_id)
	return {
		"player_id": player_id,
		"player_state": player_state,
		"opponent_id": opponent_id,
		"opponent_state": opponent_state,
		"player_speed": GameManager.get_effective_speed(player_id),
		"player_will": GameManager.get_effective_will(player_id),
		"opponent_speed": GameManager.get_effective_speed(opponent_id) if opponent_id != 0 and not opponent_state.is_empty() else 0,
		"opponent_will": GameManager.get_effective_will(opponent_id) if opponent_id != 0 and not opponent_state.is_empty() else 0,
	}

func _set_dust_mark_panel(panel: PanelContainer, hint_label: Label, visible: bool, hint_text: String, highlight: bool):
	panel.visible = visible
	if not visible:
		return
	hint_label.text = hint_text
	if highlight:
		panel.self_modulate = Color(1.0, 0.96, 0.78, 1.0)
	else:
		panel.self_modulate = Color(0.82, 0.82, 0.82, 0.94)

func _update_dust_mark_display(view_context: Dictionary):
	var player_state: Dictionary = view_context.get("player_state", {})
	var opponent_state: Dictionary = view_context.get("opponent_state", {})
	var player_id := int(view_context.get("player_id", 0))
	var player_has_mark := bool(player_state.get("has_dust_mark", false))
	var opponent_has_mark := bool(opponent_state.get("has_dust_mark", false))
	var player_can_use := (
		player_has_mark
		and GameManager.current_phase == GameManager.GamePhase.DUST_RISE
		and GameManager.active_player_id == player_id
		and _current_attack().is_empty()
		and not _has_pending_prompt()
	)
	_set_dust_mark_panel(
		player_dust_mark_panel,
		player_dust_mark_hint,
		player_has_mark,
		"可使用" if player_can_use else "我方持有",
		player_can_use
	)
	_set_dust_mark_panel(
		opponent_dust_mark_panel,
		opponent_dust_mark_hint,
		opponent_has_mark,
		"对手持有",
		false
	)

func _history_entry_text(entry: Dictionary, view_player_id: int) -> String:
	var event_name := str(entry.get("event", ""))
	var payload: Dictionary = entry.get("payload", {})
	match event_name:
		"match_start":
			return "对局开始"
		"init_roll":
			return "P%d 完成初始投掷" % int(payload.get("player", 0))
		"supply_draw":
			return "P%d 补充了 %d 枚能力骰" % [int(payload.get("player", 0)), int(payload.get("draw_count", 0))]
		"reroll_done":
			return "P%d 完成重掷" % int(payload.get("player", 0))
		"reroll_rejected":
			if str(payload.get("reason", "")) == "over_speed_limit":
				return "P%d 重掷失败：本次最多选择 %d 枚能力骰，请重新选择" % [int(payload.get("player", payload.get("player_id", 0))), int(payload.get("max_count", 0))]
			return "P%d 的重掷无效，请重新选择" % int(payload.get("player", payload.get("player_id", 0)))
		"dust_rise_activate":
			return "P%d 激活了第 %d 列神器" % [int(payload.get("player", 0)), int(payload.get("col_idx", 0))]
		"dust_rise_charge":
			return "P%d 为必杀充能至 %d" % [int(payload.get("player", 0)), int(payload.get("charge", 0))]
		"dust_mark_used":
			return "P%d 使用了尘印" % int(payload.get("player_id", payload.get("player", 0)))
		"dust_rise_skip":
			return "P%d 跳过了尘起" % int(payload.get("player", 0))
		"use_skill":
			return "P%d 发动了第 %d 列技能" % [int(payload.get("player", 0)), int(payload.get("artifact_col", 0))]
		"attack_created":
			return "P%d 发起了 %d 次攻击" % [int(payload.get("player", 0)), int(payload.get("count", 0))]
		"attack_resolved":
			var attacker := int(payload.get("attacker", 0))
			var defender := int(payload.get("defender", 0))
			var damage := int(payload.get("damage", 0))
			var att_text := "你" if attacker == view_player_id else "对手"
			var def_text := "你" if defender == view_player_id else "对手"
			return "%s 对 %s 造成了 %d 点伤害" % [att_text, def_text, damage]
		"phase_changed":
			return "阶段发生切换"
	return event_name

func _recent_history_summary(view_player_id: int, limit: int = 3) -> String:
	if not GameManager.game_state.has("history"):
		return ""
	var history: Array = GameManager.game_state.history
	if history.is_empty():
		return ""
	var start: int = max(history.size() - limit, 0)
	var parts: Array = []
	for i in range(start, history.size()):
		parts.append(_history_entry_text(history[i], view_player_id))
	return " | ".join(parts)

func _legal_action_hint(p_id: int) -> String:
	if _has_match_result():
		return "动作提示: 对局已结束，可点击“退出房间”返回大厅"
	var prompt := _current_prompt()
	if not prompt.is_empty():
		var owner_id := int(prompt.get("player", prompt.get("player_id", 0)))
		if owner_id == p_id:
			return "动作提示: 按中央提示面板逐步完成当前选择"
		return "动作提示: 等待对手完成当前选择"
	var current_attack := _current_attack()
	if not current_attack.is_empty():
		if int(current_attack.get("attacker", 0)) == p_id:
			return "动作提示: 等待对手响应当前攻击"
		return "动作提示: 选择 1 枚防御骰抵挡，或直接承受伤害"
	if GameManager.current_phase == GameManager.GamePhase.REROLL:
		if GameManager.game_state.has("opening_reroll_pending"):
			if GameManager.game_state.opening_reroll_pending.has(p_id):
				return "动作提示: 选择任意能力骰重掷，或直接结束开局重掷"
			return "动作提示: 等待对手完成开局重掷"
		if GameManager.active_player_id == p_id:
			return "动作提示: 选择能力骰重掷，单次最多 %d 枚，或结束重掷阶段" % max(GameManager.get_effective_speed(p_id), 0)
	if GameManager.current_phase == GameManager.GamePhase.DUST_RISE:
		if GameManager.active_player_id == p_id:
			return "动作提示: 选择冥想骰后点击神器、必杀或尘印"
		return "动作提示: 等待对手完成尘起"
	if GameManager.current_phase == GameManager.GamePhase.MAIN:
		if GameManager.active_player_id == p_id:
			return "动作提示: 选择攻击骰发起攻击，或选择能力骰发动技能"
		return "动作提示: 等待对手完成主要阶段"
	if GameManager.current_phase == GameManager.GamePhase.END:
		return "动作提示: 准备结束当前回合"
	return "动作提示: 等待下一步"

func _has_special_attack_permission(p_id: int) -> bool:
	var pk = _player_key(p_id)
	if pk == null:
		return false
	var p_state = GameManager.game_state.players[pk]
	# 预留“特殊BUFF可空手发起攻击”的统一开关
	if bool(p_state.get("allow_attack_without_dice", false)):
		return true
	return false

func _ready():
	GameManager.phase_changed.connect(_on_phase_changed)
	GameManager.state_updated.connect(_on_state_updated)
	GameManager.game_over.connect(_on_game_over)
	
	next_phase_btn.pressed.connect(_on_next_phase_pressed)
	attack_btn.pressed.connect(_on_attack_pressed)
	reroll_btn.pressed.connect(_on_reroll_pressed)
	end_reroll_btn.pressed.connect(_on_end_reroll_pressed)
	btn_act_left.pressed.connect(_on_act_left)
	btn_act_right.pressed.connect(_on_act_right)
	btn_act_cancel.pressed.connect(_on_act_cancel)
	btn_trg_def.pressed.connect(_on_trigger_to_defense)
	btn_trg_med.pressed.connect(_on_trigger_to_meditation)
	btn_trg_skip.pressed.connect(_on_trigger_skip)
	btn_trg_def.visible = false
	btn_trg_med.visible = false
	btn_trg_skip.visible = false
	
	if dust_mark_btn != null:
		dust_mark_btn.pressed.connect(_on_dust_mark_pressed)

	exit_room_btn = Button.new()
	exit_room_btn.visible = false
	exit_room_btn.layout_mode = 1
	exit_room_btn.anchors_preset = Control.PRESET_BOTTOM_RIGHT
	exit_room_btn.anchor_left = 1.0
	exit_room_btn.anchor_top = 1.0
	exit_room_btn.anchor_right = 1.0
	exit_room_btn.anchor_bottom = 1.0
	exit_room_btn.offset_left = -250.0
	exit_room_btn.offset_top = -396.0
	exit_room_btn.offset_right = -20.0
	exit_room_btn.offset_bottom = -348.0
	exit_room_btn.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	exit_room_btn.grow_vertical = Control.GROW_DIRECTION_BEGIN
	exit_room_btn.add_theme_font_size_override("font_size", 20)
	exit_room_btn.text = "退出房间"
	exit_room_btn.pressed.connect(_on_exit_room_pressed)
	$CanvasLayer/UI.add_child(exit_room_btn)

	_ensure_artifact_preview_overlay()

	if GameManager.is_local_hotseat():
		hotseat_overlay = ColorRect.new()
		hotseat_overlay.visible = false
		hotseat_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
		hotseat_overlay.color = Color(0, 0, 0, 0.82)
		$CanvasLayer/UI.add_child(hotseat_overlay)
		hotseat_label = Label.new()
		hotseat_label.set_anchors_preset(Control.PRESET_CENTER)
		hotseat_label.offset_left = -220
		hotseat_label.offset_top = -70
		hotseat_label.offset_right = 220
		hotseat_label.offset_bottom = -10
		hotseat_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hotseat_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		hotseat_label.add_theme_font_size_override("font_size", 28)
		hotseat_overlay.add_child(hotseat_label)
		hotseat_button = Button.new()
		hotseat_button.set_anchors_preset(Control.PRESET_CENTER)
		hotseat_button.offset_left = -120
		hotseat_button.offset_top = 10
		hotseat_button.offset_right = 120
		hotseat_button.offset_bottom = 60
		hotseat_button.text = "继续"
		hotseat_button.pressed.connect(func(): hotseat_overlay.visible = false)
		hotseat_overlay.add_child(hotseat_button)
	
	# Initial render + 主动请求一次全量同步，避免场景切换竞态导致空状态
	if multiplayer.has_multiplayer_peer() and multiplayer.get_peers().size() > 0:
		_invoke_manager("request_full_sync")
	elif not GameManager.game_state.has("players") or GameManager.game_state.players.size() == 0:
		print("Offline debug mode initialized.")
		if not multiplayer.has_multiplayer_peer() and not GameManager.is_local_hotseat():
			var peer = ENetMultiplayerPeer.new()
			peer.create_server(12345)
			multiplayer.multiplayer_peer = peer
		if not GameManager.is_local_hotseat():
			GameManager.player_loadouts[1] = ["001", "004", "007"]
			GameManager.player_loadouts[2] = ["002", "005", "008"]
			GameManager.initialize_game(1, 2)
	
	_update_ui()
	if _player_key(_local_player_id()) != null:
		_full_rebuild_board()
	else:
		get_tree().create_timer(0.35).timeout.connect(func():
			if multiplayer.has_multiplayer_peer() and _player_key(_local_player_id()) == null:
				_invoke_manager("request_full_sync")
				_update_ui()
		)

func _for_each_my_dice_node(cb: Callable):
	for slot in player_slots:
		var grid = slot.get_node("DiceGrid")
		for node in grid.get_children():
			cb.call(node)

func _clear_selected_dice():
	selected_dice_ids.clear()
	_for_each_my_dice_node(func(d):
		d.is_selected = false
		d._update_colors()
	)

func _show_transient_notice(text: String, duration_sec: float = 3.0):
	transient_notice_token += 1
	var token := transient_notice_token
	transient_notice_text = text
	_update_ui()
	get_tree().create_timer(duration_sec).timeout.connect(func():
		if token != transient_notice_token:
			return
		transient_notice_text = ""
		_update_ui()
	)

func _match_winner_id() -> int:
	return int(GameManager.game_state.get("winner_id", -1))

func _has_match_result() -> bool:
	return _match_winner_id() != -1

func _match_result_text() -> String:
	var winner_id := _match_winner_id()
	if winner_id == _local_player_id():
		return "游戏结束\n你赢了"
	if winner_id == 0:
		return "游戏结束\n平局"
	return "游戏结束\n你输了"

func _update_post_game_controls():
	var match_finished := _has_match_result()
	if exit_room_btn != null:
		exit_room_btn.visible = match_finished
		exit_room_btn.disabled = false
	next_phase_btn.visible = not match_finished
	if match_finished:
		attack_btn.visible = false
		reroll_btn.visible = false
		end_reroll_btn.visible = false
		activation_panel.visible = false
		trigger_panel.visible = false
		if dust_mark_btn != null:
			dust_mark_btn.visible = false

func _exit_room_to_lobby():
	selected_dice_ids.clear()
	NetworkManager.leave_game()
	GameManager.disable_local_hotseat()
	GameManager.reset_match_bootstrap()
	get_tree().change_scene_to_file("res://Scenes/MainLobby.tscn")

func _is_under_attack_as_defender(p_id: int) -> bool:
	var current_attack := _current_attack()
	if current_attack.is_empty():
		return false
	return int(current_attack.get("attacker", 0)) != p_id

func _can_select_dice_type(p_id: int, dice_type: String) -> bool:
	if GameManager.current_phase == GameManager.GamePhase.REROLL:
		return true
	if _has_pending_prompt():
		return false
	if _is_under_attack_as_defender(p_id):
		return dice_type == "defense"
	if GameManager.current_phase == GameManager.GamePhase.MAIN and GameManager.active_player_id == p_id:
		return dice_type == "attack"
	if GameManager.current_phase == GameManager.GamePhase.DUST_RISE and GameManager.active_player_id == p_id:
		return dice_type == "meditation"
	return false

func _on_phase_changed(new_phase, active_player_id):
	_update_ui()
	_clear_selected_dice()
	if _local_player_id() == active_player_id:
		next_phase_btn.disabled = false
	else:
		next_phase_btn.disabled = true
	_show_hotseat_overlay_if_needed(active_player_id)

func _on_state_updated(state):
	_full_rebuild_board()
	_update_ui()
	_show_hotseat_overlay_if_needed(GameManager.active_player_id)

func _get_card_data_safe(cid: String) -> Dictionary:
	var clean_id = cid.replace("A", "")
	var dict = CardDatabase.get_artifact(clean_id)
	if dict.is_empty():
		dict = CardDatabase.get_another_artifact(clean_id)
	return dict

func _ensure_artifact_preview_overlay():
	if artifact_preview_overlay != null:
		return
	artifact_preview_overlay = Control.new()
	artifact_preview_overlay.visible = false
	artifact_preview_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	artifact_preview_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	artifact_preview_overlay.z_index = 30
	$CanvasLayer/UI.add_child(artifact_preview_overlay)

	var backdrop_button := Button.new()
	backdrop_button.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop_button.focus_mode = Control.FOCUS_NONE
	backdrop_button.flat = true
	backdrop_button.mouse_filter = Control.MOUSE_FILTER_STOP
	var transparent_style := StyleBoxFlat.new()
	transparent_style.bg_color = Color(0, 0, 0, 0)
	backdrop_button.add_theme_stylebox_override("normal", transparent_style)
	backdrop_button.add_theme_stylebox_override("hover", transparent_style)
	backdrop_button.add_theme_stylebox_override("pressed", transparent_style)
	backdrop_button.add_theme_stylebox_override("focus", transparent_style)
	backdrop_button.pressed.connect(_hide_artifact_preview)
	artifact_preview_overlay.add_child(backdrop_button)

	var backdrop_fill := ColorRect.new()
	backdrop_fill.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop_fill.color = Color(0, 0, 0, 0.88)
	backdrop_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	backdrop_button.add_child(backdrop_fill)

	var preview_panel := PanelContainer.new()
	preview_panel.set_anchors_preset(Control.PRESET_CENTER)
	preview_panel.offset_left = -520.0
	preview_panel.offset_top = -290.0
	preview_panel.offset_right = 520.0
	preview_panel.offset_bottom = 290.0
	preview_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.08, 0.10, 0.14, 0.98)
	panel_style.border_width_left = 2
	panel_style.border_width_top = 2
	panel_style.border_width_right = 2
	panel_style.border_width_bottom = 2
	panel_style.border_color = Color(0.34, 0.48, 0.58, 1.0)
	panel_style.corner_radius_top_left = 14
	panel_style.corner_radius_top_right = 14
	panel_style.corner_radius_bottom_left = 14
	panel_style.corner_radius_bottom_right = 14
	preview_panel.add_theme_stylebox_override("panel", panel_style)
	artifact_preview_overlay.add_child(preview_panel)

	var panel_margin := MarginContainer.new()
	panel_margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel_margin.add_theme_constant_override("margin_left", 20)
	panel_margin.add_theme_constant_override("margin_top", 18)
	panel_margin.add_theme_constant_override("margin_right", 20)
	panel_margin.add_theme_constant_override("margin_bottom", 18)
	panel_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_panel.add_child(panel_margin)

	var content := VBoxContainer.new()
	content.set_anchors_preset(Control.PRESET_FULL_RECT)
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override("separation", 14)
	panel_margin.add_child(content)

	artifact_preview_title_label = Label.new()
	artifact_preview_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	artifact_preview_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	artifact_preview_title_label.custom_minimum_size = Vector2(0, 42)
	artifact_preview_title_label.add_theme_font_size_override("font_size", 28)
	artifact_preview_title_label.add_theme_color_override("font_color", Color(0.97, 0.98, 1.0, 1.0))
	artifact_preview_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(artifact_preview_title_label)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 18)
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(body)

	var image_column := VBoxContainer.new()
	image_column.custom_minimum_size = Vector2(340, 0)
	image_column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	image_column.add_theme_constant_override("separation", 8)
	image_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(image_column)

	var image_button := Button.new()
	image_button.custom_minimum_size = Vector2(340, 440)
	image_button.size_flags_vertical = Control.SIZE_EXPAND_FILL
	image_button.focus_mode = Control.FOCUS_NONE
	image_button.mouse_filter = Control.MOUSE_FILTER_STOP
	image_button.flat = true
	image_button.add_theme_stylebox_override("normal", transparent_style)
	image_button.add_theme_stylebox_override("hover", transparent_style)
	image_button.add_theme_stylebox_override("pressed", transparent_style)
	image_button.add_theme_stylebox_override("focus", transparent_style)
	image_button.pressed.connect(_hide_artifact_preview)
	image_column.add_child(image_button)

	artifact_preview_texture_rect = TextureRect.new()
	artifact_preview_texture_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	artifact_preview_texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	artifact_preview_texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	artifact_preview_texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	image_button.add_child(artifact_preview_texture_rect)

	var image_hint := Label.new()
	image_hint.text = "\u70b9\u51fb\u5361\u9762\u5173\u95ed"
	image_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	image_hint.add_theme_font_size_override("font_size", 16)
	image_hint.add_theme_color_override("font_color", Color(0.82, 0.86, 0.90, 1.0))
	image_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	image_column.add_child(image_hint)

	artifact_preview_rules_label = RichTextLabel.new()
	artifact_preview_rules_label.bbcode_enabled = true
	artifact_preview_rules_label.fit_content = false
	artifact_preview_rules_label.scroll_active = true
	artifact_preview_rules_label.selection_enabled = true
	artifact_preview_rules_label.custom_minimum_size = Vector2(0, 460)
	artifact_preview_rules_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	artifact_preview_rules_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	artifact_preview_rules_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(artifact_preview_rules_label)

func _normalize_preview_text(raw_text: String) -> String:
	var text := str(raw_text)
	text = text.replace("\r\n", "\n")
	text = text.replace("<br />", "\n")
	text = text.replace("<br/>", "\n")
	text = text.replace("<br>", "\n")
	text = text.replace("<b>", "[b]")
	text = text.replace("</b>", "[/b]")
	text = text.replace("&nbsp;", " ")
	var html_tag := RegEx.new()
	if html_tag.compile("<[^>]+>") == OK:
		text = html_tag.sub(text, "", true)
	return text.strip_edges()

func _append_preview_section(sections: Array, title: String, body: String):
	var normalized_body := _normalize_preview_text(body)
	if normalized_body == "":
		return
	sections.append("[b]%s[/b]\n%s" % [title, normalized_body])

func _build_fallback_preview_text(card_id: String, raw_data: Dictionary) -> String:
	if raw_data.is_empty():
		return ""
	var sections: Array = []
	_append_preview_section(sections, "\u5c5e\u6027", str(raw_data.get("CData", raw_data.get("AData", ""))))
	if int(raw_data.get("column", 0)) == 3:
		_append_preview_section(sections, "\u5145\u80fd / \u5fc5\u6740", str(raw_data.get("Cabi1", raw_data.get("Aabi1", ""))))
	else:
		_append_preview_section(sections, "\u5de6\u5f0f", str(raw_data.get("Cabi1", raw_data.get("Aabi1", ""))))
		_append_preview_section(sections, "\u53f3\u5f0f", str(raw_data.get("Cabi2", raw_data.get("Aabi2", ""))))
	return "\n\n".join(sections)

func _build_artifact_preview_text(card_id: String, raw_data: Dictionary) -> String:
	var card_profile: Dictionary = CardCatalog.get_card(card_id)
	if card_profile.is_empty():
		return _build_fallback_preview_text(card_id, raw_data)
	var sections: Array = []
	var tag_text := _normalize_preview_text(str(card_profile.get("tag", "")))
	if tag_text != "":
		sections.append("[i]%s[/i]" % tag_text)
	var display_text: Dictionary = card_profile.get("display_text", {})
	_append_preview_section(sections, "\u5c5e\u6027", str(display_text.get("stats", "")))
	var skill_slots: Dictionary = card_profile.get("skill_slots", {})
	if int(card_profile.get("column", 0)) == 3:
		var ultimate_text := str(skill_slots.get("ultimate", {}).get("text", ""))
		if ultimate_text == "":
			ultimate_text = str(skill_slots.get("left", {}).get("text", ""))
		_append_preview_section(sections, "\u5145\u80fd / \u5fc5\u6740", ultimate_text)
	else:
		_append_preview_section(sections, "\u5de6\u5f0f", str(skill_slots.get("left", {}).get("text", "")))
		_append_preview_section(sections, "\u53f3\u5f0f", str(skill_slots.get("right", {}).get("text", "")))
	if sections.is_empty():
		return _build_fallback_preview_text(card_id, raw_data)
	return "\n\n".join(sections)

func _show_artifact_preview(card_node: Control):
	if artifact_preview_overlay == null or card_node == null:
		return
	if not card_node.has_method("get_preview_texture") or not card_node.has_method("get_preview_card_id"):
		return
	var texture: Texture2D = card_node.get_preview_texture()
	var card_id := str(card_node.get_preview_card_id())
	var raw_data: Dictionary = {}
	if card_node.has_method("get_preview_card_data"):
		raw_data = card_node.get_preview_card_data()
	var card_profile: Dictionary = CardCatalog.get_card(card_id)
	var display_name: String = card_id
	if card_node.has_method("get_display_name"):
		display_name = str(card_node.get_display_name())
	if not card_profile.is_empty():
		display_name = str(card_profile.get("name", display_name))
	artifact_preview_texture_rect.texture = texture
	artifact_preview_title_label.text = "%s  %s" % [card_id, display_name]
	artifact_preview_rules_label.text = _build_artifact_preview_text(card_id, raw_data)
	artifact_preview_rules_label.scroll_to_line(0)
	artifact_preview_overlay.visible = true

func _hide_artifact_preview():
	if artifact_preview_overlay == null:
		return
	artifact_preview_overlay.visible = false

func _full_rebuild_board():
	var my_id = _local_player_id()
	var my_key = _player_key(my_id)
	if my_key == null:
		return
	var opp_key = null
	for pid in GameManager.game_state.players.keys():
		if str(pid) != str(my_id):
			opp_key = pid
			
	if opp_key != null:
		_build_player_area(opp_key, opponent_slots, false)
	_build_player_area(my_key, player_slots, true)

func _build_player_area(pid, slots: Array, is_me: bool):
	if not GameManager.game_state.players.has(pid):
		return
	var p_state = GameManager.game_state.players[pid]
	var loadout = p_state.get("loadout", [])
	
	var last_new_dice = p_state.get("_last_new_dice", [])
	var last_rerolled_dice = p_state.get("_last_rerolled_dice", [])
	
	for i in range(3):
		var slot = slots[i]
		var artifact_anchor = slot.get_node("ArtifactAnchor")
		var dice_grid = slot.get_node("DiceGrid")
		
		if not dice_grid.get_script():
			var drop_script = load("res://Scripts/DiceGridDrop.gd")
			dice_grid.set_script(drop_script)
			dice_grid.slot_index = i
			dice_grid.is_me = is_me
			dice_grid.dropped.connect(_on_dice_dropped_on_grid)
		
		if not artifact_anchor.get_script():
			var anchor_drop = load("res://Scripts/ArtifactAnchorDrop.gd")
			artifact_anchor.set_script(anchor_drop)
			artifact_anchor.col_idx = i + 1
			artifact_anchor.is_me = is_me
			artifact_anchor.dropped.connect(_on_dice_dropped_on_artifact)
		
		# Build artifact if not present
		if artifact_anchor.get_child_count() == 0 and loadout.size() > i:
			var card_id = loadout[i]
			var is_another = "A" in card_id
			var clean_id = card_id.replace("A", "")
			
			var card_data = _get_card_data_safe(card_id)
			var card_node = ArtifactCard.instantiate()
			artifact_anchor.add_child(card_node)
			card_node.setup(clean_id, is_another, card_data)
			card_node.inspect_clicked.connect(_on_artifact_inspect_requested)
			if is_me:
				card_node.card_clicked.connect(_on_my_artifact_clicked.bind(i + 1))
				card_node.activate_clicked.connect(_on_my_artifact_activate_clicked.bind(i + 1))
		
		# Keep artifact status/indicators in sync every refresh
		if artifact_anchor.get_child_count() > 0:
			var card_node = artifact_anchor.get_child(0)
			var c_id = ""
			if p_state.has("loadout") and p_state.loadout.size() > i:
				c_id = str(p_state.loadout[i])
				
			var art_state = p_state.artifacts[i]
			var status_str = ""
			var a_state = str(art_state.get("state", "inactive"))
			if a_state == "left":
				status_str = "激活(左)"
			elif a_state == "right":
				status_str = "激活(右)"
			elif a_state == "inactive":
				status_str = "未激活"
				
			var charge = int(art_state.get("charge", 0))
			var max_charge = 0
			var max_stacks = -1
			if c_id != "":
				var cdata = _get_card_data_safe(c_id)
				var stats = CardDatabase.parse_stats(cdata.get("CData", cdata.get("AData", "")))
				max_charge = int(stats.get("charge_req", 0))
				max_stacks = int(cdata.get("max_stacks", -1))
			var stacks = int(art_state.get("stacks", 0))
			
			if i == 2:
				var ready = bool(art_state.get("active", false))
				if ready:
					status_str = "必杀就绪"
					
			card_node.set_status(status_str)
			card_node.set_activation_side(a_state)
			card_node.update_counters(charge, max_charge, stacks, max_stacks)
			
			if art_state.has("stored_dice"):
				card_node.render_dice_on_artifact(art_state.stored_dice, DicePrefab)
			else:
				card_node.render_dice_on_artifact([], DicePrefab)
			
			if is_me:
				var show_btn = false
				var btn_txt = "发动技能"
				if GameManager.current_phase == GameManager.GamePhase.MAIN and int(GameManager.active_player_id) == int(str(pid)):
					if i == 0 or i == 1:
						var active_side = a_state
						if active_side == "left" or active_side == "right":
							var abi_key = "Cabi1" if active_side == "left" else "Cabi2"
							if c_id.begins_with("A"):
								abi_key = "Aabi1" if active_side == "left" else "Aabi2"
							var abi_text = card_node.card_data.get(abi_key, "")
							if "启动:" in abi_text or "启动：" in abi_text:
								show_btn = true
					elif i == 2:
						var ready = bool(art_state.get("active", false))
						if ready:
							var abi_text = card_node.card_data.get("Cabi1", "")
							if c_id.begins_with("A"): abi_text = card_node.card_data.get("Aabi1", "")
							if "必杀:" in abi_text or "必杀：" in abi_text:
								show_btn = true
								btn_txt = "发动必杀"
				
				if i == 2 and bool(p_state.get("ultimate_used", false)):
					show_btn = false
					status_str = "已使用"
					card_node.set_status(status_str)
					
				card_node.show_activate_btn(show_btn, btn_txt)
		
		# Clear existing dice to rebuild
		for child in dice_grid.get_children():
			child.queue_free()
			
		var type_to_render = ["defense", "attack", "meditation"][i]
		var dice_arr = p_state.dice[type_to_render]
		
		for die_data in dice_arr:
			var d_node = DicePrefab.instantiate()
			dice_grid.add_child(d_node)
			var animate = (die_data.id in last_new_dice) or (die_data.id in last_rerolled_dice)
			d_node.setup(die_data.id, die_data.val, type_to_render, animate)
			if is_me:
				d_node.toggled.connect(_on_my_dice_toggled)

func _on_my_dice_toggled(dice_node, is_selected):
	var p_id = _local_player_id()
	if is_selected and not _can_select_dice_type(p_id, str(dice_node.dice_type)):
		dice_node.is_selected = false
		dice_node._update_colors()
		return
	if is_selected and _is_under_attack_as_defender(p_id):
		# 防御阶段只允许选中1枚防御骰
		_for_each_my_dice_node(func(d):
			if d != dice_node and d.is_selected:
				d.is_selected = false
				d._update_colors()
		)
		selected_dice_ids.clear()
	
	if is_selected and GameManager.current_phase == GameManager.GamePhase.DUST_RISE:
		# 尘起阶段只允许选中1枚冥想骰
		_for_each_my_dice_node(func(d):
			if d != dice_node and d.is_selected:
				d.is_selected = false
				d._update_colors()
		)
		selected_dice_ids.clear()
	if is_selected:
		if not selected_dice_ids.has(dice_node.dice_id):
			selected_dice_ids.append(dice_node.dice_id)
	else:
		selected_dice_ids.erase(dice_node.dice_id)
		
	if dust_mark_btn != null:
		dust_mark_btn.visible = false
		var my_key = _player_key(p_id)
		if my_key != null and GameManager.current_phase == GameManager.GamePhase.DUST_RISE and GameManager.active_player_id == p_id:
			if bool(GameManager.game_state.players[my_key].get("has_dust_mark", false)):
				dust_mark_btn.visible = true
				
	_update_attack_button()
	_update_reroll_buttons()
	_update_trigger_panel()
	_update_post_game_controls()
	_update_post_game_controls()

func _update_attack_button():
	attack_btn.visible = false
	var p_id = _local_player_id()
	if _has_pending_prompt():
		return
	
	var current_attack := _current_attack()
	if not current_attack.is_empty():
		if int(current_attack.get("attacker", 0)) != p_id:
			attack_btn.visible = true
			if selected_dice_ids.size() == 1:
				attack_btn.text = "抵挡攻击"
			else:
				attack_btn.text = "承受伤害"
		return

	if GameManager.current_phase == GameManager.GamePhase.MAIN and GameManager.active_player_id == p_id:
		if selected_dice_ids.size() > 0 or _has_special_attack_permission(p_id):
			attack_btn.visible = true
			if selected_dice_ids.size() > 0:
				attack_btn.text = "发起攻击 (%d连击)" % selected_dice_ids.size()
			else:
				attack_btn.text = "发起攻击 (特殊)"

func _update_reroll_buttons():
	reroll_btn.visible = false
	end_reroll_btn.visible = false
	var p_id = _local_player_id()
	if not _current_attack().is_empty() or _has_pending_prompt():
		return
	if GameManager.current_phase != GameManager.GamePhase.REROLL:
		return
	var opening_mode = GameManager.game_state.has("opening_reroll_pending")
	if opening_mode:
		if not GameManager.game_state.opening_reroll_pending.has(p_id):
			return
	else:
		if GameManager.active_player_id != p_id:
			return
	var left = GameManager.get_reroll_actions_left(p_id)
	end_reroll_btn.visible = true
	if opening_mode:
		if selected_dice_ids.size() > 0:
			reroll_btn.visible = true
			reroll_btn.text = "开局重掷"
	elif selected_dice_ids.size() > 0 and left > 0:
		reroll_btn.visible = true
		reroll_btn.text = "重掷 (剩余 %d 次)" % left

func _on_reroll_pressed():
	var p_id = _local_player_id()
	var opening_mode = GameManager.game_state.has("opening_reroll_pending")
	var can_reroll = false
	if opening_mode:
		can_reroll = GameManager.game_state.opening_reroll_pending.has(p_id)
	else:
		can_reroll = (GameManager.active_player_id == p_id)
	if GameManager.current_phase == GameManager.GamePhase.REROLL and can_reroll:
		if selected_dice_ids.size() > 0:
			if not opening_mode:
				var max_count: int = max(int(GameManager.get_effective_speed(p_id)), 0)
				if selected_dice_ids.size() > max_count:
					_show_transient_notice("重掷失败：本次最多选择 %d 枚能力骰，请重新选择。" % max_count)
					return
					_show_transient_notice("重掷失败：本次最多选择 %d 枚能力骰，请重新选择。" % max_count)
					return
			_invoke_manager("request_reroll", [selected_dice_ids.duplicate()])
			selected_dice_ids.clear()
			_update_reroll_buttons()

func _on_end_reroll_pressed():
	var p_id = _local_player_id()
	if GameManager.current_phase != GameManager.GamePhase.REROLL:
		return
	if GameManager.game_state.has("opening_reroll_pending"):
		# 开局重掷阶段通过 request_reroll 自动消耗本人的一次资格并统一推进阶段
		if GameManager.game_state.opening_reroll_pending.has(p_id):
			_invoke_manager("request_reroll", [[]])
		return
	if p_id == GameManager.active_player_id:
		_invoke_manager("request_advance_phase")

func _on_attack_pressed():
	var p_id = _local_player_id()
	if _has_pending_prompt():
		return
	var current_attack := _current_attack()
	if not current_attack.is_empty():
		if int(current_attack.get("attacker", 0)) != p_id:
			var def_id = -1
			if selected_dice_ids.size() == 1:
				def_id = selected_dice_ids[0]
			_invoke_manager("respond_to_attack", [def_id])
			selected_dice_ids.clear()
		return
		
	if GameManager.current_phase == GameManager.GamePhase.MAIN and GameManager.active_player_id == p_id:
		if selected_dice_ids.size() > 0 or _has_special_attack_permission(p_id):
			_invoke_manager("request_attack", [selected_dice_ids.duplicate()])
			selected_dice_ids.clear()

func _on_my_artifact_activate_clicked(card_node, col_idx):
	var p_id = _local_player_id()
	if not _current_attack().is_empty() or _has_pending_prompt():
		return
	if GameManager.current_phase == GameManager.GamePhase.MAIN and GameManager.active_player_id == p_id:
		var p_key2 = _player_key(p_id)
		if p_key2 == null:
			return
		var p_state = GameManager.game_state.players[p_key2]
		if col_idx == 3 and bool(p_state.artifacts[2].get("active", false)):
			_invoke_manager("request_use_skill", [col_idx, selected_dice_ids.duplicate()])
			selected_dice_ids.clear()
			_update_attack_button()
			_update_reroll_buttons()
			return
		_invoke_manager("request_use_skill", [col_idx, selected_dice_ids.duplicate()])
		selected_dice_ids.clear()
		_update_attack_button()
		_update_reroll_buttons()

func _on_my_artifact_clicked(card_node, col_idx):
	var p_id = _local_player_id()
	if not _current_attack().is_empty() or _has_pending_prompt():
		return
	
	if GameManager.current_phase == GameManager.GamePhase.DUST_RISE and GameManager.active_player_id == p_id:
		var p_key = _player_key(p_id)
		if p_key == null:
			return
		var p_state = GameManager.game_state.players[p_key]
		var art_state = p_state.artifacts[col_idx - 1]
		if (col_idx == 1 or col_idx == 2) and art_state.state == "inactive":
			_invoke_manager("request_dust_rise_action", [col_idx, "choose", selected_dice_ids.duplicate()])
			selected_dice_ids.clear()
			return
		_invoke_manager("request_dust_rise_action", [col_idx, "toggle", selected_dice_ids.duplicate()])
		selected_dice_ids.clear()
		return

	if GameManager.current_phase == GameManager.GamePhase.MAIN and GameManager.active_player_id == p_id:
		var p_key2 = _player_key(p_id)
		if p_key2 == null:
			return
		var p_state = GameManager.game_state.players[p_key2]
		if col_idx == 3 and bool(p_state.artifacts[2].get("active", false)):
			_invoke_manager("request_use_skill", [col_idx, selected_dice_ids.duplicate()])
			selected_dice_ids.clear()
			_update_attack_button()
			_update_reroll_buttons()
			return
		if selected_dice_ids.size() > 0:
			_invoke_manager("request_use_skill", [col_idx, selected_dice_ids.duplicate()])
			selected_dice_ids.clear()
			_update_attack_button()
			_update_reroll_buttons()

func _on_artifact_inspect_requested(card_node):
	_show_artifact_preview(card_node)

func _on_act_left():
	activation_panel.visible = false
	if pending_activation_col != -1:
		_invoke_manager("request_dust_rise_action", [pending_activation_col, "left", selected_dice_ids.duplicate()])
		selected_dice_ids.clear()
		pending_activation_col = -1

func _on_act_right():
	activation_panel.visible = false
	if pending_activation_col != -1:
		_invoke_manager("request_dust_rise_action", [pending_activation_col, "right", selected_dice_ids.duplicate()])
		selected_dice_ids.clear()
		pending_activation_col = -1

func _on_dust_mark_pressed():
	if GameManager.current_phase == GameManager.GamePhase.DUST_RISE and GameManager.active_player_id == _local_player_id():
		selected_dice_ids.clear()
		_invoke_manager("request_use_dust_mark")

func _on_act_cancel():
	activation_panel.visible = false
	pending_activation_col = -1

func _on_dice_dropped_on_grid(slot_idx, is_me, data):
	if not is_me:
		# 拖放到对手区域：发起攻击
		if selected_dice_ids.size() > 0:
			_on_attack_pressed()
	else:
		# 拖放到自己区域时，若当前 prompt 存在同名区域选项，则直接响应
		var zone_option_ids: Array = ["defense", "attack", "meditation"]
		if _has_pending_prompt() and slot_idx >= 0 and slot_idx < zone_option_ids.size():
			var target_option: String = str(zone_option_ids[slot_idx])
			for i in range(current_prompt_options.size()):
				if str(current_prompt_options[i].get("id", "")) == target_option:
					_send_prompt_choice(i)
					break

func _on_dice_dropped_on_artifact(col_idx, is_me, data):
	if is_me:
		# 拖放到自己法宝：发动技能
		if selected_dice_ids.size() > 0:
			_on_my_artifact_clicked(null, col_idx)

func _update_ui():
	var view_context := _build_view_context()
	if view_context.is_empty():
		phase_label.text = "第 1 回合\n初始化阶段\n等待同步状态"
		_set_phase_label_color(Color(1, 1, 1))
		next_phase_btn.disabled = false
		dust_fall_label.text = "尘落层数: 0/10"
		self_life_label.text = "我方生命 --"
		opponent_life_label.text = "对手生命 --"
		if player_dust_mark_panel != null:
			player_dust_mark_panel.visible = false
		if opponent_dust_mark_panel != null:
			opponent_dust_mark_panel.visible = false
		state_label.text = "状态同步中..."
		attack_btn.visible = false
		reroll_btn.visible = false
		end_reroll_btn.visible = false
		trigger_panel.visible = false
		_update_post_game_controls()
		return
	var p_id := int(view_context.get("player_id", 0))
	var p_state: Dictionary = view_context.get("player_state", {})
	var opp_id := int(view_context.get("opponent_id", 0))
	var opp_state: Dictionary = view_context.get("opponent_state", {})
	var phase_str = ""
	match GameManager.current_phase:
		GameManager.GamePhase.INIT: phase_str = "初始化阶段"
		GameManager.GamePhase.SUPPLY: phase_str = "补充阶段"
		GameManager.GamePhase.REROLL: phase_str = "重掷阶段"
		GameManager.GamePhase.DUST_RISE: phase_str = "尘起阶段"
		GameManager.GamePhase.MAIN: phase_str = "主要阶段"
		GameManager.GamePhase.END: phase_str = "结束阶段"
	
	var is_my_turn = GameManager.active_player_id == p_id
	var display_turn = (GameManager.turn_count + 1) / 2
	var phase_lines: Array = ["第 %d 回合" % display_turn, phase_str]
	if is_my_turn:
		phase_lines.append("你的行动")
		_set_phase_label_color(Color(1, 1, 1))
	else:
		phase_lines.append("对方行动")
		_set_phase_label_color(Color(0.6, 0.6, 0.6))

	# 初始化阶段进度提示
	if GameManager.current_phase == GameManager.GamePhase.INIT:
		var init_done = bool(GameManager.game_state.get("_init_done", false))
		var progress_line = ""
		if not init_done:
			progress_line = "初始化进度: 正在生成初始能力骰..."
		elif GameManager.game_state.has("opening_reroll_pending"):
			progress_line = "初始化进度: 初始能力骰完成，进入开局重掷"
		else:
			progress_line = "初始化进度: 已完成，等待进入下一阶段"
		phase_lines.append(progress_line)
	
	var current_prompt := _current_prompt()
	var current_attack := _current_attack()
	if not current_prompt.is_empty():
		var prompt_owner := int(current_prompt.get("player", current_prompt.get("player_id", 0)))
		if prompt_owner == p_id:
			phase_lines.append("等待你确认")
		else:
			phase_lines.append("等待对手确认")
		next_phase_btn.disabled = true
	elif not current_attack.is_empty():
		var total_attacks: int = GameManager.game_state.pending_attacks.size()
		if int(current_attack.get("attacker", 0)) == p_id:
			phase_lines.append("攻击结算中（剩余 %d 次）" % total_attacks)
			next_phase_btn.disabled = true
		else:
			phase_lines.append("防御结算中（剩余 %d 次）" % total_attacks)
			_set_phase_label_color(Color(1, 0.3, 0.3))
			next_phase_btn.disabled = true
	else:
		if GameManager.current_phase == GameManager.GamePhase.INIT:
			next_phase_btn.disabled = false
		else:
			next_phase_btn.disabled = not is_my_turn
	phase_label.text = "\n".join(phase_lines)
	if _has_match_result():
		phase_label.text = _match_result_text()
		_set_phase_label_color(Color(1, 1, 1))
		next_phase_btn.disabled = true
			
	dust_fall_label.text = "尘落层数: " + str(GameManager.dust_fall_count) + "/10"
	_update_dust_mark_display(view_context)
	
	self_life_label.text = "我方生命 %d" % int(p_state.get("life", 0))
	if opp_state.is_empty():
		opponent_life_label.text = "对手生命 --"
	else:
		opponent_life_label.text = "对手生命 %d" % int(opp_state.get("life", 0))

	var state_lines: Array = []
	state_lines.append("我方属性: %s | %s" % [
		_format_effective_stat("速度", int(view_context.get("player_speed", 0)), int(p_state.get("speed", 0))),
		_format_effective_stat("意志", int(view_context.get("player_will", 0)), int(p_state.get("will", 0))),
	])
	if not opp_state.is_empty():
		state_lines.append("对手属性: %s | %s" % [
			_format_effective_stat("速度", int(view_context.get("opponent_speed", 0)), int(opp_state.get("speed", 0))),
			_format_effective_stat("意志", int(view_context.get("opponent_will", 0)), int(opp_state.get("will", 0))),
		])
	var timing_point := str(GameManager.game_state.get("current_timing_point", ""))
	if timing_point != "":
		state_lines.append("当前时点: %s" % _timing_point_label(timing_point))
	var attack_summary := _attack_summary(current_attack, p_id)
	if attack_summary != "":
		state_lines.append(attack_summary)
	if GameManager.game_state.has("attack_hint"):
		var h = GameManager.game_state.attack_hint
		var who = "你" if int(h.get("player", 0)) == p_id else "对手"
		state_lines.append("增伤提示（%s）: %s" % [who, str(h.get("text", ""))])
	var prompt_text := ""
	if not current_prompt.is_empty():
		prompt_text = str(current_prompt.get("label", ""))
		if prompt_text == "":
			prompt_text = str(trigger_label.text)
	if prompt_text != "":
		state_lines.append("当前提示: %s" % prompt_text)
	if transient_notice_text != "":
		state_lines.append("临时提示: %s" % transient_notice_text)
	var history_summary := _recent_history_summary(p_id)
	if history_summary != "":
		state_lines.append("最近记录: %s" % history_summary)
	state_lines.append(_legal_action_hint(p_id))
	if _has_match_result():
		state_lines.append("对局已结束，可点击右侧退出房间返回大厅。")
	state_label.text = "\n".join(state_lines)
		
	if dust_mark_btn != null:
		dust_mark_btn.visible = false
		if GameManager.current_phase == GameManager.GamePhase.DUST_RISE and is_my_turn:
			if bool(p_state.get("has_dust_mark", false)):
				dust_mark_btn.visible = true
	
	if GameManager.current_phase == GameManager.GamePhase.END:
		next_phase_btn.text = "结束回合"
	elif GameManager.current_phase == GameManager.GamePhase.DUST_RISE:
		var has_done := bool(p_state.get("_dust_rise_done_this_turn", false))
		if not has_done:
			next_phase_btn.text = "跳过尘起"
		else:
			next_phase_btn.text = "结束尘起"
	else:
		next_phase_btn.text = "结束阶段"
	
	_update_attack_button()
	_update_reroll_buttons()
	_update_trigger_panel()
	_update_post_game_controls()

func _on_next_phase_pressed():
	var p_id = _local_player_id()
	var p_key = _player_key(p_id)
	if p_key == null:
		if multiplayer.has_multiplayer_peer():
			_invoke_manager("request_full_sync")
		return
	if not _current_attack().is_empty() or _has_pending_prompt():
		return
	if GameManager.current_phase == GameManager.GamePhase.INIT:
		_invoke_manager("request_advance_phase")
		return
	if p_id == GameManager.active_player_id:
		var has_done = bool(GameManager.game_state.players[p_key].get("_dust_rise_done_this_turn", false))
		if GameManager.current_phase == GameManager.GamePhase.DUST_RISE and not has_done:
			_invoke_manager("request_skip_dust_rise")
		else:
			_invoke_manager("request_advance_phase")

func _on_game_over(_winner_id):
	phase_label.text = _match_result_text()
	next_phase_btn.disabled = true
	_update_post_game_controls()

func _on_exit_room_pressed():
	_exit_room_to_lobby()

func _show_hotseat_overlay_if_needed(player_id: int):
	if not GameManager.is_local_hotseat() or hotseat_overlay == null:
		return
	if player_id == 0 or player_id == _last_hotseat_player:
		return
	_last_hotseat_player = player_id
	hotseat_label.text = "轮到玩家 %d\n请切换视角后继续" % player_id
	hotseat_overlay.visible = true

func _clear_dynamic_prompt_buttons():
	for button in dynamic_prompt_buttons:
		if is_instance_valid(button):
			button.queue_free()
	dynamic_prompt_buttons.clear()

func _rebuild_prompt_buttons(options: Array):
	_clear_dynamic_prompt_buttons()
	var button_height := 42.0
	var spacing := 8.0
	var top := 62.0
	var count: int = max(options.size(), 1)
	var desired_height: float = max(220.0, top + count * (button_height + spacing) + 18.0)
	trigger_panel.offset_top = -desired_height / 2.0
	trigger_panel.offset_bottom = desired_height / 2.0
	for i in range(options.size()):
		var option: Dictionary = options[i]
		var button := Button.new()
		button.text = str(option.get("label", option.get("id", "选项")))
		button.offset_left = 20.0
		button.offset_top = top + i * (button_height + spacing)
		button.offset_right = 320.0
		button.offset_bottom = button.offset_top + button_height
		button.mouse_filter = Control.MOUSE_FILTER_STOP
		button.pressed.connect(func(idx := i): _send_prompt_choice(idx))
		trigger_panel.add_child(button)
		dynamic_prompt_buttons.append(button)

func _update_trigger_panel():
	trigger_panel.visible = false
	current_prompt_options.clear()
	_clear_dynamic_prompt_buttons()
	activation_panel.visible = false
	var p_id = _local_player_id()
	var trig := _current_prompt()
	if trig.is_empty():
		return
	if int(trig.get("player", trig.get("player_id", 0))) != p_id:
		return
	var options: Array = trig.get("options", [])
	if options.is_empty():
		options = [
			{"id": "defense", "label": "移到防御区"},
			{"id": "meditation", "label": "移到冥想区"},
			{"id": "skip", "label": "跳过"},
		]
	current_prompt_options = options.duplicate(true)
	var default_text := "请选择如何结算当前效果"
	match str(trig.get("kind", "")):
		"raincut_move":
			default_text = "裁雨流：将点数 %d 移动到哪？" % int(trig.get("die_val", 0))
		"artifact_side_choice":
			default_text = "请选择要激活的神器面"
		"stored_die_choice":
			default_text = "请选择要消耗的存骰"
		"cancel_damage_choice":
			default_text = "请选择是否取消本次伤害"
		"select_die_then_zone":
			default_text = "请选择能力骰或目标区域"
		"reroll_selection":
			default_text = "请选择要重掷的能力骰"
	trigger_label.text = str(trig.get("label", default_text))
	_rebuild_prompt_buttons(current_prompt_options)
	trigger_panel.visible = true

func _on_trigger_to_defense():
	trigger_panel.visible = false
	_send_prompt_choice(0)

func _on_trigger_to_meditation():
	trigger_panel.visible = false
	_send_prompt_choice(1)

func _on_trigger_skip():
	trigger_panel.visible = false
	_send_prompt_choice(2)

func _send_prompt_choice(index: int):
	if index >= 0 and index < current_prompt_options.size():
		_invoke_manager("request_trigger_response", [str(current_prompt_options[index].get("id", "skip"))])
	else:
		_invoke_manager("request_trigger_response", ["skip"])
