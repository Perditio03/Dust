extends Node

const MatchEngineRef = preload("res://Scripts/Core/MatchEngine.gd")

enum GamePhase {
	INIT,
	SUPPLY,
	REROLL,
	DUST_RISE,
	MAIN,
	END,
}

const DECK_MODE_DEMO_PRESET := "demo_preset"
const DECK_MODE_EXPERIMENTAL := "experimental_full_pool"
const DECK_MODE_STANDARD_DRAFT := "standard_draft"

const DRAFT_PHASE_AWAIT_START := "await_start"
const DRAFT_PHASE_BAN := "ban"
const DRAFT_PHASE_PICK_SAME_COLUMN := "pick_same_column"
const DRAFT_PHASE_OPEN_PICK := "open_pick"
const DRAFT_PHASE_DOUBLE_PICK := "double_pick"
const DRAFT_PHASE_FINAL_PICK := "final_pick"
const DRAFT_PHASE_VARIANT_CHOICE := "variant_choice"
const DRAFT_PHASE_COMPLETED := "completed"

const DEMO_LOADOUT_RAINCUT := ["001", "002", "003"]
const DEMO_LOADOUT_ASSASSIN := ["004", "005", "006"]

var engine: RefCounted = null

var current_phase := GamePhase.INIT
var first_player_id := 0
var second_player_id := 0
var active_player_id := 0
var turn_count := 1
var dust_fall_count := 0
var player_loadouts: Dictionary = {}
var game_state: Dictionary = {"players": {}}
var deck_builder_mode := DECK_MODE_DEMO_PRESET
var demo_preset_swapped := false
var standard_draft_state: Dictionary = {}

var local_hotseat_enabled := false
var local_hotseat_selection_player := 1
var local_view_player_id := 1

var match_log_enabled := true
var _match_bootstrapped := false

signal deck_building_complete
signal phase_changed(new_phase, active_player)
signal state_updated(state_diff)
signal game_over(winner_id)
signal hotseat_turn_changed(player_id)
signal draft_state_changed(draft_state)

func _ready():
	_ensure_engine()
	_reset_standard_draft_state(false)
	_sync_from_snapshot(engine.get_snapshot(), false)

func _exit_tree():
	if engine != null and engine.has_method("cleanup"):
		engine.cleanup()
	engine = null

func _ensure_engine():
	if engine == null:
		engine = MatchEngineRef.new()

func _card_catalog():
	var main_loop := Engine.get_main_loop()
	if main_loop is SceneTree:
		return main_loop.root.get_node_or_null("CardCatalog")
	return null

func _ensure_card_catalog():
	var catalog = _card_catalog()
	if catalog == null:
		return null
	if int(catalog.normalized_cards.size()) == 0:
		catalog.load_local_data()
	return catalog

func _make_empty_loadout() -> Array:
	return ["", "", ""]

func _draft_player_key(player_id: int) -> String:
	return str(player_id)

func _empty_standard_draft_state() -> Dictionary:
	return {
		"mode": DECK_MODE_STANDARD_DRAFT,
		"started": false,
		"phase": DRAFT_PHASE_AWAIT_START,
		"another_enabled": false,
		"first_player_id": 0,
		"second_player_id": 0,
		"current_player_id": 0,
		"current_column": 0,
		"pool": {"1": [], "2": [], "3": []},
		"removed_cards": [],
		"assignments": {},
		"pending_variant_queue": [],
		"pending_variant": {},
		"resume_phase": DRAFT_PHASE_AWAIT_START,
		"resume_player_id": 0,
		"double_pick_columns": [],
		"double_picked_columns": [],
		"history": [],
	}

func _draft_actor_id_from_state(state: Dictionary = standard_draft_state) -> int:
	if state.is_empty():
		return 0
	if str(state.get("phase", DRAFT_PHASE_AWAIT_START)) == DRAFT_PHASE_VARIANT_CHOICE:
		var pending_variant: Dictionary = state.get("pending_variant", {})
		return int(pending_variant.get("player_id", 0))
	return int(state.get("current_player_id", 0))

func _sync_local_hotseat_turn_from_draft(state: Dictionary = standard_draft_state):
	if not local_hotseat_enabled:
		return
	var next_player_id := _draft_actor_id_from_state(state)
	if next_player_id == 0:
		next_player_id = 1
	if local_hotseat_selection_player != next_player_id:
		local_hotseat_selection_player = next_player_id
		local_view_player_id = next_player_id
		hotseat_turn_changed.emit(next_player_id)

func _emit_draft_state_changed():
	_sync_local_hotseat_turn_from_draft(standard_draft_state)
	draft_state_changed.emit(standard_draft_state.duplicate(true))

func _reset_standard_draft_state(emit_signal: bool = true):
	standard_draft_state = _empty_standard_draft_state()
	if emit_signal:
		_emit_draft_state_changed()

func reset_match_bootstrap():
	_match_bootstrapped = false
	player_loadouts.clear()
	deck_builder_mode = DECK_MODE_DEMO_PRESET
	demo_preset_swapped = false
	_reset_standard_draft_state()

func prepare_local_hotseat():
	local_hotseat_enabled = true
	local_hotseat_selection_player = 1
	local_view_player_id = 1
	reset_match_bootstrap()
	hotseat_turn_changed.emit(local_hotseat_selection_player)

func disable_local_hotseat():
	local_hotseat_enabled = false
	local_hotseat_selection_player = 1
	local_view_player_id = _safe_unique_id()

func use_demo_preset_mode():
	deck_builder_mode = DECK_MODE_DEMO_PRESET
	_reset_standard_draft_state()

func use_experimental_mode():
	deck_builder_mode = DECK_MODE_EXPERIMENTAL
	_reset_standard_draft_state()

func use_standard_draft_mode():
	deck_builder_mode = DECK_MODE_STANDARD_DRAFT
	if standard_draft_state.is_empty():
		_reset_standard_draft_state()

func is_demo_preset_mode() -> bool:
	return deck_builder_mode == DECK_MODE_DEMO_PRESET

func is_experimental_deck_mode() -> bool:
	return deck_builder_mode == DECK_MODE_EXPERIMENTAL

func is_standard_draft_mode() -> bool:
	return deck_builder_mode == DECK_MODE_STANDARD_DRAFT

func is_standard_draft_started() -> bool:
	return bool(standard_draft_state.get("started", false))

func is_standard_draft_in_progress() -> bool:
	return is_standard_draft_started() and str(standard_draft_state.get("phase", DRAFT_PHASE_AWAIT_START)) != DRAFT_PHASE_COMPLETED

func get_standard_draft_state() -> Dictionary:
	return standard_draft_state.duplicate(true)

func get_standard_draft_actor_id() -> int:
	return _draft_actor_id_from_state()

func set_standard_draft_another_enabled(enabled: bool):
	if is_standard_draft_started():
		return
	standard_draft_state["another_enabled"] = enabled
	_emit_draft_state_changed()

func is_standard_draft_another_enabled() -> bool:
	return bool(standard_draft_state.get("another_enabled", false))

func toggle_demo_preset_swap():
	demo_preset_swapped = not demo_preset_swapped

func get_demo_preset_loadout(slot_index: int) -> Array:
	var use_raincut := slot_index == 1
	if demo_preset_swapped:
		use_raincut = not use_raincut
	if use_raincut:
		return DEMO_LOADOUT_RAINCUT.duplicate()
	return DEMO_LOADOUT_ASSASSIN.duplicate()

func is_local_hotseat() -> bool:
	return local_hotseat_enabled

func get_view_player_id() -> int:
	if local_hotseat_enabled:
		var prompt_player := _resolve_prompt_player(game_state)
		if prompt_player != 0:
			return prompt_player
		return local_view_player_id
	var pid := _safe_unique_id()
	if pid == 0:
		return active_player_id if active_player_id != 0 else 1
	return pid

func get_match_log_path() -> String:
	_ensure_engine()
	return engine.get_match_log_path()

func get_effective_speed(pid: int) -> int:
	_ensure_engine()
	if engine.has_method("has_player_state") and not engine.has_player_state(pid):
		engine.load_snapshot(game_state)
	return engine.get_effective_speed(pid)

func get_effective_will(pid: int) -> int:
	_ensure_engine()
	if engine.has_method("has_player_state") and not engine.has_player_state(pid):
		engine.load_snapshot(game_state)
	return engine.get_effective_will(pid)

func get_reroll_actions_left(pid: int) -> int:
	_ensure_engine()
	return engine.get_reroll_actions_left(pid)

func initialize_game(first_id: int, second_id: int):
	_ensure_engine()
	var network_role := "local"
	if _is_server_context():
		network_role = "server"
	var config: Dictionary = engine.build_match_config(0, "core_duel", [first_id, second_id], player_loadouts, local_hotseat_enabled, network_role)
	var snapshot: Dictionary = engine.start_match(config)
	_sync_from_snapshot(snapshot, true)
	_broadcast_snapshot(snapshot)

func _other_player_id(player_id: int, state: Dictionary = game_state) -> int:
	if not state.has("players"):
		return 0
	for pid in state.players.keys():
		if int(pid) != player_id:
			return int(pid)
	return 0

func _resolve_sender_id(default_player_id: int = 0) -> int:
	var sender_id := 0
	if multiplayer != null:
		sender_id = multiplayer.get_remote_sender_id()
	if sender_id == 0:
		if default_player_id != 0:
			return default_player_id
		if local_hotseat_enabled and active_player_id != 0:
			return active_player_id
		sender_id = _safe_unique_id()
		if sender_id == 0:
			sender_id = 1
	return sender_id

func _safe_unique_id() -> int:
	if multiplayer == null:
		return 0
	return multiplayer.get_unique_id()

func _has_network_peer() -> bool:
	return multiplayer != null and multiplayer.has_multiplayer_peer()

func _is_server_context() -> bool:
	return multiplayer != null and multiplayer.is_server()

func _resolve_prompt_player(state: Dictionary) -> int:
	if state.has("pending_trigger"):
		return int(state.pending_trigger.get("player_id", state.pending_trigger.get("player", 0)))
	if state.has("prompts") and not state.prompts.is_empty():
		var prompt: Dictionary = state.prompts[0]
		return int(prompt.get("player_id", prompt.get("player", 0)))
	return 0

func _sync_from_snapshot(snapshot: Dictionary, emit_phase_signal: bool = true):
	var prev_phase := current_phase
	var prev_active := active_player_id
	_ensure_engine()
	if engine.has_method("load_snapshot"):
		engine.load_snapshot(snapshot)
	game_state = snapshot.duplicate(true)
	current_phase = int(snapshot.get("phase", GamePhase.INIT))
	first_player_id = int(snapshot.get("first_player_id", 0))
	second_player_id = int(snapshot.get("second_player_id", 0))
	active_player_id = int(snapshot.get("active_player_id", 0))
	turn_count = int(snapshot.get("turn", 1))
	dust_fall_count = int(snapshot.get("dust_fall", 0))
	if local_hotseat_enabled:
		var prompt_player := _resolve_prompt_player(snapshot)
		if prompt_player != 0:
			local_view_player_id = prompt_player
		elif active_player_id != 0:
			local_view_player_id = active_player_id
	state_updated.emit(game_state)
	if emit_phase_signal and (prev_phase != current_phase or prev_active != active_player_id):
		phase_changed.emit(current_phase, active_player_id)

func _broadcast_snapshot(snapshot: Dictionary):
	if _has_network_peer() and _is_server_context():
		rpc("sync_game_state", snapshot)
		rpc("sync_phase", int(snapshot.get("phase", current_phase)), int(snapshot.get("active_player_id", active_player_id)))
		var winner := int(snapshot.get("winner_id", -1))
		if winner != -1:
			rpc("sync_game_over", winner)
	else:
		sync_game_state(snapshot)
		sync_phase(int(snapshot.get("phase", current_phase)), int(snapshot.get("active_player_id", active_player_id)))
		var winner_local := int(snapshot.get("winner_id", -1))
		if winner_local != -1:
			sync_game_over(winner_local)

func _broadcast_standard_draft_state():
	if _has_network_peer() and _is_server_context():
		rpc("sync_standard_draft_state", standard_draft_state)
	else:
		sync_standard_draft_state(standard_draft_state)

func _dispatch_action(action_type: String, player_id: int, payload: Dictionary = {}):
	_ensure_engine()
	var result: Dictionary = engine.dispatch({
		"type": action_type,
		"player_id": player_id,
		"payload": payload.duplicate(true),
	})
	_broadcast_snapshot(result.get("snapshot", {}))

@rpc("authority", "call_local", "reliable")
func rpc_deck_building_complete():
	deck_building_complete.emit()

@rpc("authority", "call_local", "reliable")
func sync_standard_draft_state(new_state: Dictionary):
	if new_state.is_empty():
		standard_draft_state = _empty_standard_draft_state()
	else:
		standard_draft_state = new_state.duplicate(true)
	if bool(standard_draft_state.get("started", false)):
		deck_builder_mode = DECK_MODE_STANDARD_DRAFT
	_emit_draft_state_changed()

@rpc("any_peer", "reliable")
func submit_loadout(col1: String, col2: String, col3: String):
	if local_hotseat_enabled:
		_submit_local_hotseat_loadout([col1, col2, col3])
		return
	var sender_id := _resolve_sender_id()
	player_loadouts[sender_id] = [col1, col2, col3]
	if _is_server_context() and not _match_bootstrapped and player_loadouts.size() >= 2:
		_match_bootstrapped = true
		var pids: Array = []
		for pid in player_loadouts.keys():
			pids.append(int(pid))
		initialize_game(int(pids[0]), int(pids[1]))
		rpc("rpc_deck_building_complete")

func _submit_local_hotseat_loadout(loadout: Array):
	var sender_id := int(local_hotseat_selection_player)
	if sender_id < 1 or sender_id > 2:
		sender_id = 1
		local_hotseat_selection_player = 1
	player_loadouts[sender_id] = loadout.duplicate()
	if sender_id == 1:
		local_hotseat_selection_player = 2
		local_view_player_id = 2
		hotseat_turn_changed.emit(2)
		return
	if _match_bootstrapped:
		return
	_match_bootstrapped = true
	local_view_player_id = 1
	var ids := [1, 2]
	ids.shuffle()
	initialize_game(int(ids[0]), int(ids[1]))
	rpc_deck_building_complete()

func _draft_participant_ids() -> Array:
	if local_hotseat_enabled:
		return [1, 2]
	if _has_network_peer():
		var ids: Array = []
		if _is_server_context():
			ids.append(1)
			for peer_id_variant in multiplayer.get_peers():
				ids.append(int(peer_id_variant))
		else:
			var self_id := _safe_unique_id()
			if self_id != 0:
				ids = [1, self_id]
		if ids.size() >= 2:
			return [int(ids[0]), int(ids[1])]
	return [1, 2]

func _generate_standard_draft_pool() -> Dictionary:
	var catalog = _ensure_card_catalog()
	var pool := {"1": [], "2": [], "3": []}
	if catalog == null:
		return pool
	randomize()
	for column in [1, 2, 3]:
		var candidates: Array = []
		for card_variant in catalog.get_cards_by_column(column):
			var card: Dictionary = card_variant
			if str(card.get("group", "")) != "C":
				continue
			candidates.append(str(card.get("id", "")))
		candidates.shuffle()
		pool[str(column)] = candidates.slice(0, min(3, candidates.size()))
	return pool

func _card_column(card_id: String) -> int:
	var catalog = _ensure_card_catalog()
	if catalog == null:
		return 0
	var card: Dictionary = catalog.get_card(card_id)
	if card.is_empty():
		return 0
	return int(card.get("column", 0))

func _another_variant_id(base_card_id: String) -> String:
	var catalog = _ensure_card_catalog()
	if catalog == null:
		return ""
	if catalog.has_method("get_another_card_id"):
		return str(catalog.get_another_card_id(base_card_id))
	return ""

func _has_another_variant(base_card_id: String) -> bool:
	return _another_variant_id(base_card_id) != ""

func _resolve_base_card_id(card_id: String) -> String:
	var catalog = _ensure_card_catalog()
	if catalog != null and catalog.has_method("get_base_card_id"):
		return str(catalog.get_base_card_id(card_id))
	return card_id

func _get_draft_assignment(state: Dictionary, player_id: int) -> Array:
	var assignments: Dictionary = state.get("assignments", {})
	return assignments.get(_draft_player_key(player_id), _make_empty_loadout()).duplicate()

func _set_draft_assignment(state: Dictionary, player_id: int, loadout: Array):
	var assignments: Dictionary = state.get("assignments", {}).duplicate(true)
	assignments[_draft_player_key(player_id)] = loadout.duplicate()
	state["assignments"] = assignments

func _update_player_loadouts_from_draft_assignments(assignments: Dictionary):
	player_loadouts.clear()
	for player_key_variant in assignments.keys():
		var player_key := str(player_key_variant)
		player_loadouts[int(player_key)] = assignments[player_key].duplicate()

func _append_standard_draft_history(state: Dictionary, message: String):
	var history: Array = state.get("history", []).duplicate()
	history.append(message)
	state["history"] = history

func _remove_card_from_draft_pool(state: Dictionary, column: int, card_id: String) -> bool:
	var pool: Dictionary = state.get("pool", {}).duplicate(true)
	var column_key := str(column)
	var column_cards: Array = pool.get(column_key, []).duplicate()
	var index := column_cards.find(card_id)
	if index == -1:
		return false
	column_cards.remove_at(index)
	pool[column_key] = column_cards
	state["pool"] = pool
	return true

func _remaining_draft_columns(state: Dictionary) -> Array:
	var columns: Array = []
	var pool: Dictionary = state.get("pool", {})
	for column in [1, 2, 3]:
		if pool.get(str(column), []).size() > 0:
			columns.append(column)
	return columns

func _draft_missing_columns(state: Dictionary, player_id: int) -> Array:
	var missing: Array = []
	var loadout: Array = _get_draft_assignment(state, player_id)
	for column in [1, 2, 3]:
		if str(loadout[column - 1]) == "":
			missing.append(column)
	return missing

func _assign_draft_base_card(state: Dictionary, player_id: int, base_card_id: String):
	var loadout: Array = _get_draft_assignment(state, player_id)
	var column := _card_column(base_card_id)
	if column < 1 or column > 3:
		return
	loadout[column - 1] = base_card_id
	_set_draft_assignment(state, player_id, loadout)
	if bool(state.get("another_enabled", false)) and _has_another_variant(base_card_id):
		var queue: Array = state.get("pending_variant_queue", []).duplicate(true)
		queue.append({
			"player_id": player_id,
			"column": column,
			"base_card_id": base_card_id,
		})
		state["pending_variant_queue"] = queue

func _advance_standard_draft_after_variant_queue(state: Dictionary):
	var queue: Array = state.get("pending_variant_queue", []).duplicate(true)
	if not queue.is_empty():
		var pending_variant: Dictionary = Dictionary(queue[0]).duplicate(true)
		state["phase"] = DRAFT_PHASE_VARIANT_CHOICE
		state["pending_variant"] = pending_variant
		state["current_player_id"] = int(pending_variant.get("player_id", 0))
		return
	state["pending_variant"] = {}
	state["phase"] = str(state.get("resume_phase", DRAFT_PHASE_COMPLETED))
	state["current_player_id"] = int(state.get("resume_player_id", 0))

func _prepare_variant_queue_or_resume(state: Dictionary, next_phase: String, next_player_id: int):
	state["resume_phase"] = next_phase
	state["resume_player_id"] = next_player_id
	_update_player_loadouts_from_draft_assignments(state.get("assignments", {}))
	_advance_standard_draft_after_variant_queue(state)

func _finalize_standard_draft_pool(state: Dictionary):
	var pool: Dictionary = state.get("pool", {}).duplicate(true)
	var removed_cards: Array = state.get("removed_cards", []).duplicate()
	for column_key_variant in pool.keys():
		var column_key := str(column_key_variant)
		for card_id_variant in pool[column_key]:
			removed_cards.append(str(card_id_variant))
		pool[column_key] = []
	state["removed_cards"] = removed_cards
	state["pool"] = pool

func _start_standard_draft_internal(another_enabled: bool) -> bool:
	var participants: Array = _draft_participant_ids()
	if participants.size() < 2:
		participants = [1, 2]
	participants.shuffle()
	var state := _empty_standard_draft_state()
	state["started"] = true
	state["another_enabled"] = another_enabled
	state["first_player_id"] = int(participants[0])
	state["second_player_id"] = int(participants[1])
	state["current_player_id"] = int(participants[0])
	state["phase"] = DRAFT_PHASE_BAN
	state["pool"] = _generate_standard_draft_pool()
	state["assignments"] = {
		_draft_player_key(int(participants[0])): _make_empty_loadout(),
		_draft_player_key(int(participants[1])): _make_empty_loadout(),
	}
	player_loadouts = {
		int(participants[0]): _make_empty_loadout(),
		int(participants[1]): _make_empty_loadout(),
	}
	_append_standard_draft_history(state, "轮选开始")
	standard_draft_state = state
	return true

func _apply_standard_draft_pick(state: Dictionary, player_id: int, card_id: String) -> bool:
	if player_id != int(state.get("current_player_id", 0)):
		return false
	var base_card_id := _resolve_base_card_id(card_id)
	if base_card_id != card_id:
		return false
	var column := _card_column(base_card_id)
	if column < 1 or column > 3:
		return false
	var phase := str(state.get("phase", DRAFT_PHASE_AWAIT_START))
	var first_id := int(state.get("first_player_id", 0))
	var second_id := int(state.get("second_player_id", 0))
	match phase:
		DRAFT_PHASE_BAN:
			if not _remove_card_from_draft_pool(state, column, base_card_id):
				return false
			var removed_cards: Array = state.get("removed_cards", []).duplicate()
			removed_cards.append(base_card_id)
			state["removed_cards"] = removed_cards
			state["current_column"] = column
			state["phase"] = DRAFT_PHASE_PICK_SAME_COLUMN
			state["current_player_id"] = second_id
			_append_standard_draft_history(state, "先手移除 %s" % base_card_id)
		DRAFT_PHASE_PICK_SAME_COLUMN:
			if column != int(state.get("current_column", 0)):
				return false
			if not _remove_card_from_draft_pool(state, column, base_card_id):
				return false
			_assign_draft_base_card(state, second_id, base_card_id)
			var remaining_same_column: Array = state.get("pool", {}).get(str(column), []).duplicate()
			if remaining_same_column.size() != 1:
				return false
			var auto_card := str(remaining_same_column[0])
			if not _remove_card_from_draft_pool(state, column, auto_card):
				return false
			_assign_draft_base_card(state, first_id, auto_card)
			state["current_column"] = 0
			_append_standard_draft_history(state, "后手拿取 %s，先手自动获得 %s" % [base_card_id, auto_card])
			_prepare_variant_queue_or_resume(state, DRAFT_PHASE_OPEN_PICK, first_id)
		DRAFT_PHASE_OPEN_PICK:
			if not _remove_card_from_draft_pool(state, column, base_card_id):
				return false
			_assign_draft_base_card(state, first_id, base_card_id)
			state["double_pick_columns"] = _remaining_draft_columns(state)
			state["double_picked_columns"] = []
			_append_standard_draft_history(state, "先手公开拿取 %s" % base_card_id)
			_prepare_variant_queue_or_resume(state, DRAFT_PHASE_DOUBLE_PICK, second_id)
		DRAFT_PHASE_DOUBLE_PICK:
			var allowed_columns: Array = state.get("double_pick_columns", []).duplicate()
			var picked_columns: Array = state.get("double_picked_columns", []).duplicate()
			if not allowed_columns.has(column) or picked_columns.has(column):
				return false
			if not _remove_card_from_draft_pool(state, column, base_card_id):
				return false
			_assign_draft_base_card(state, second_id, base_card_id)
			picked_columns.append(column)
			state["double_picked_columns"] = picked_columns
			_append_standard_draft_history(state, "后手拿取 %s" % base_card_id)
			if picked_columns.size() >= 2:
				_prepare_variant_queue_or_resume(state, DRAFT_PHASE_FINAL_PICK, first_id)
			else:
				_prepare_variant_queue_or_resume(state, DRAFT_PHASE_DOUBLE_PICK, second_id)
		DRAFT_PHASE_FINAL_PICK:
			var missing_columns: Array = _draft_missing_columns(state, first_id)
			if missing_columns.size() != 1 or int(missing_columns[0]) != column:
				return false
			if not _remove_card_from_draft_pool(state, column, base_card_id):
				return false
			_assign_draft_base_card(state, first_id, base_card_id)
			_finalize_standard_draft_pool(state)
			_append_standard_draft_history(state, "先手最终拿取 %s" % base_card_id)
			_prepare_variant_queue_or_resume(state, DRAFT_PHASE_COMPLETED, 0)
		_:
			return false
	_update_player_loadouts_from_draft_assignments(state.get("assignments", {}))
	return true

func _apply_standard_draft_variant_choice(state: Dictionary, player_id: int, card_id: String) -> bool:
	var pending_variant: Dictionary = state.get("pending_variant", {})
	if pending_variant.is_empty():
		return false
	if player_id != int(pending_variant.get("player_id", 0)):
		return false
	var base_card_id := str(pending_variant.get("base_card_id", ""))
	var allowed_cards: Array = [base_card_id]
	var another_card_id := _another_variant_id(base_card_id)
	if another_card_id != "":
		allowed_cards.append(another_card_id)
	if not allowed_cards.has(card_id):
		return false
	var loadout: Array = _get_draft_assignment(state, player_id)
	var column := int(pending_variant.get("column", 0))
	if column < 1 or column > 3:
		return false
	loadout[column - 1] = card_id
	_set_draft_assignment(state, player_id, loadout)
	var queue: Array = state.get("pending_variant_queue", []).duplicate(true)
	if not queue.is_empty():
		queue.pop_front()
	state["pending_variant_queue"] = queue
	state["pending_variant"] = {}
	_append_standard_draft_history(state, "玩家 %d 为 %s 选择 %s" % [player_id, base_card_id, card_id])
	_update_player_loadouts_from_draft_assignments(state.get("assignments", {}))
	_advance_standard_draft_after_variant_queue(state)
	return true

func _complete_standard_draft_if_ready():
	if str(standard_draft_state.get("phase", DRAFT_PHASE_AWAIT_START)) != DRAFT_PHASE_COMPLETED:
		return
	if _match_bootstrapped:
		return
	for loadout_variant in standard_draft_state.get("assignments", {}).values():
		var loadout: Array = Array(loadout_variant)
		if loadout.size() < 3:
			return
		for card_id_variant in loadout:
			if str(card_id_variant) == "":
				return
	var first_id := int(standard_draft_state.get("first_player_id", 0))
	var second_id := int(standard_draft_state.get("second_player_id", 0))
	if first_id == 0 or second_id == 0:
		return
	_match_bootstrapped = true
	initialize_game(first_id, second_id)
	if _is_server_context():
		rpc("rpc_deck_building_complete")
	else:
		rpc_deck_building_complete()

@rpc("any_peer", "reliable")
func request_standard_draft_action(action_type: String, payload: Dictionary = {}):
	if not _is_server_context() and _has_network_peer():
		return
	var sender_id := _resolve_sender_id(_draft_actor_id_from_state())
	var changed := false
	match action_type:
		"set_another_enabled":
			if not is_standard_draft_started():
				deck_builder_mode = DECK_MODE_STANDARD_DRAFT
				standard_draft_state["another_enabled"] = bool(payload.get("enabled", false))
				changed = true
		"start":
			deck_builder_mode = DECK_MODE_STANDARD_DRAFT
			if not is_standard_draft_started():
				changed = _start_standard_draft_internal(bool(payload.get("another_enabled", false)))
		"pick_card":
			if is_standard_draft_started():
				changed = _apply_standard_draft_pick(standard_draft_state, sender_id, str(payload.get("card_id", "")))
		"choose_variant":
			if is_standard_draft_started():
				changed = _apply_standard_draft_variant_choice(standard_draft_state, sender_id, str(payload.get("card_id", "")))
	if not changed:
		return
	_broadcast_standard_draft_state()
	_complete_standard_draft_if_ready()

@rpc("any_peer", "call_local", "reliable")
func request_use_dust_mark():
	var sender_id := _resolve_sender_id()
	if sender_id != active_player_id or current_phase != GamePhase.DUST_RISE:
		return
	_dispatch_action("use_dust_mark", sender_id)

@rpc("any_peer", "call_local", "reliable")
func request_advance_phase():
	var sender_id := _resolve_sender_id()
	_dispatch_action("advance_phase", sender_id)

@rpc("authority", "call_local", "reliable")
func sync_phase(new_phase: int, p_active_player_id: int):
	current_phase = new_phase
	active_player_id = p_active_player_id
	if local_hotseat_enabled:
		var prompt_player := _resolve_prompt_player(game_state)
		if prompt_player != 0:
			local_view_player_id = prompt_player
		elif active_player_id != 0:
			local_view_player_id = active_player_id
	phase_changed.emit(current_phase, active_player_id)

@rpc("authority", "call_local", "reliable")
func sync_game_state(new_state: Dictionary):
	_sync_from_snapshot(new_state, false)

@rpc("any_peer", "call_local", "reliable")
func request_full_sync():
	if not _is_server_context():
		return
	_ensure_engine()
	var sender_id := _resolve_sender_id()
	rpc_id(sender_id, "sync_game_state", engine.get_snapshot())
	rpc_id(sender_id, "sync_phase", current_phase, active_player_id)
	rpc_id(sender_id, "sync_standard_draft_state", standard_draft_state)

@rpc("any_peer", "call_local", "reliable")
func request_dust_rise_action(col_idx: int, choice: String, consumed_dice_ids: Array = []):
	var sender_id := _resolve_sender_id()
	if col_idx == 3:
		_dispatch_action("dust_rise_charge", sender_id, {"consumed_dice_ids": consumed_dice_ids})
		return
	if choice == "toggle":
		var p_state: Dictionary = game_state.players.get(sender_id, {})
		var artifacts: Array = p_state.get("artifacts", [])
		if artifacts.size() < col_idx:
			return
		var art_state: Dictionary = artifacts[col_idx - 1]
		var side: String = "left" if str(art_state.get("state", "inactive")) != "left" else "right"
		_dispatch_action("dust_rise_activate_side", sender_id, {"col_idx": col_idx, "side": side, "consumed_dice_ids": consumed_dice_ids})
		return
	_dispatch_action("dust_rise_activate_side", sender_id, {"col_idx": col_idx, "side": choice, "consumed_dice_ids": consumed_dice_ids})

@rpc("any_peer", "call_local", "reliable")
func request_skip_dust_rise():
	var sender_id := _resolve_sender_id()
	_dispatch_action("dust_rise_skip", sender_id)

@rpc("any_peer", "call_local", "reliable")
func request_use_skill(artifact_col: int, consumed_dice_ids: Array):
	var sender_id := _resolve_sender_id()
	_dispatch_action("use_skill", sender_id, {"artifact_col": artifact_col, "consumed_dice_ids": consumed_dice_ids})

@rpc("any_peer", "call_local", "reliable")
func request_attack(attack_dice_ids: Array):
	var sender_id := _resolve_sender_id()
	_dispatch_action("declare_attack", sender_id, {"attack_dice_ids": attack_dice_ids})

@rpc("any_peer", "call_local", "reliable")
func respond_to_attack(defend_dice_id: int):
	var sender_id := _resolve_sender_id()
	_dispatch_action("defend_attack", sender_id, {"defend_dice_id": defend_dice_id})

@rpc("any_peer", "call_local", "reliable")
func request_reroll(dice_ids: Array):
	var sender_id := _resolve_sender_id()
	_dispatch_action("reroll_dice", sender_id, {"dice_ids": dice_ids})

@rpc("any_peer", "call_local", "reliable")
func request_trigger_response(choice: String):
	var default_player := _resolve_prompt_player(game_state)
	var sender_id := _resolve_sender_id(default_player)
	_dispatch_action("respond_prompt", sender_id, {"choice": choice, "selection": []})

@rpc("authority", "call_local", "reliable")
func sync_game_over(p_winner_id: int):
	game_over.emit(p_winner_id)
