extends RefCounted

const RulesReducerRef = preload("res://Scripts/Core/RulesReducer.gd")
const CardCatalogRef = preload("res://Scripts/Autoloads/CardCatalog.gd")
const SkillLogicRef = preload("res://Scripts/Autoloads/SkillLogic.gd")
const TimingPointRef = preload("res://Scripts/Core/TimingPoint.gd")
const ArtifactResolverRef = preload("res://Scripts/Core/ArtifactResolver.gd")

enum GamePhase {
	INIT,
	SUPPLY,
	REROLL,
	DUST_RISE,
	MAIN,
	END,
}

var current_phase := GamePhase.INIT
var first_player_id := 0
var second_player_id := 0
var active_player_id := 0
var turn_count := 1
var dust_fall_count := 0
var rng_seed := 0
var winner_id := -1
var player_loadouts: Dictionary = {}
var game_state: Dictionary = {"players": {}}
var replay_entries: Array = []
var current_match_config: Dictionary = {}
var card_catalog: Node = null
var skill_logic: Node = null
var artifact_resolver: RefCounted = null

var match_log_enabled := true
var match_log_path := ""

func build_match_config(
	seed_value: int = 0,
	mode: String = "core_duel",
	players: Array = [1, 2],
	loadouts: Dictionary = {},
	local_hotseat: bool = false,
	network_role: String = "local"
) -> Dictionary:
	return {
		"seed": seed_value,
		"mode": mode,
		"players": players.duplicate(),
		"loadouts": loadouts.duplicate(true),
		"local_hotseat": local_hotseat,
		"network_role": network_role,
	}

func start_match(config: Dictionary) -> Dictionary:
	var players: Array = config.get("players", [1, 2]).duplicate()
	if players.size() < 2:
		players = [1, 2]
	player_loadouts = _normalize_player_loadouts(config.get("loadouts", {}))
	first_player_id = int(players[0])
	second_player_id = int(players[1])
	active_player_id = first_player_id
	turn_count = 1
	dust_fall_count = 0
	winner_id = -1
	rng_seed = int(config.get("seed", 0))
	if rng_seed == 0:
		rng_seed = int(Time.get_unix_time_from_system())
	seed(rng_seed)
	game_state = {"players": {}}
	game_state.players[first_player_id] = _create_initial_player_state(first_player_id)
	game_state.players[second_player_id] = _create_initial_player_state(second_player_id)
	game_state.players[second_player_id]["has_dust_mark"] = true
	game_state["pending_attacks"] = []
	game_state["pending_effects"] = []
	game_state["prompts"] = []
	game_state["history"] = []
	game_state["_init_done"] = false
	game_state["current_timing_point"] = ""
	replay_entries.clear()
	_start_match_log()
	current_match_config = config.duplicate(true)
	current_match_config["players"] = [first_player_id, second_player_id]
	current_match_config["loadouts"] = player_loadouts.duplicate(true)
	current_match_config["seed"] = rng_seed
	_append_history("match_start", {
		"seed": rng_seed,
		"first_player_id": first_player_id,
		"second_player_id": second_player_id,
		"loadouts": player_loadouts.duplicate(true),
	})
	current_phase = GamePhase.INIT
	_handle_init_phase()
	var snapshot := get_snapshot()
	_append_replay_start(snapshot)
	return snapshot

func set_loadout(player_id: int, loadout: Array):
	player_loadouts[player_id] = loadout.duplicate()

func dispatch(action: Dictionary) -> Dictionary:
	var action_type := str(action.get("type", ""))
	var player_id := int(action.get("player_id", 0))
	var payload: Dictionary = action.get("payload", {}).duplicate(true)
	var events: Array = []
	match action_type:
		"start_match":
			start_match(payload)
			events.append(RulesReducerRef.make_event("match_started", {"seed": rng_seed}))
		"select_loadout":
			set_loadout(player_id, payload.get("loadout", []))
			events.append(RulesReducerRef.make_event("loadout_selected", {"player_id": player_id}))
		"advance_phase":
			events = _action_advance_phase(player_id)
		"reroll_dice":
			events = _action_reroll(player_id, payload.get("dice_ids", []))
		"finish_reroll":
			events = _action_finish_reroll(player_id)
		"dust_rise_activate_side":
			events = _action_dust_rise_activate_side(player_id, int(payload.get("col_idx", 0)), str(payload.get("side", "")), payload.get("consumed_dice_ids", []))
		"dust_rise_charge":
			events = _action_dust_rise_charge(player_id, payload.get("consumed_dice_ids", []))
		"dust_rise_skip":
			events = _action_dust_rise_skip(player_id)
		"use_skill":
			events = _action_use_skill(player_id, int(payload.get("artifact_col", 0)), payload.get("consumed_dice_ids", []))
		"declare_attack":
			events = _action_attack(player_id, payload.get("attack_dice_ids", []))
		"defend_attack":
			events = _action_defend(player_id, int(payload.get("defend_dice_id", -1)))
		"respond_prompt":
			events = _action_prompt_response(player_id, payload.get("choice", ""), payload.get("selection", []))
		"use_dust_mark":
			events = _action_use_dust_mark(player_id)
	_flush_pending_027_prompts(events)
	_flush_force_end_main(events)
	_sync_prompt_compat()
	RulesReducerRef.sync_meta(game_state, current_phase, turn_count, dust_fall_count, rng_seed, active_player_id, first_player_id, second_player_id)
	var snapshot := get_snapshot()
	var replay_entry := {
		"seed": rng_seed,
		"action": action.duplicate(true),
		"events": events.duplicate(true),
		"snapshot_hash": RulesReducerRef.snapshot_hash(snapshot),
		"winner_id": winner_id,
	}
	replay_entries.append(replay_entry.duplicate(true))
	_append_replay_dispatch(replay_entry)
	return {
		"snapshot": snapshot,
		"events": events,
		"winner_id": winner_id,
	}

func get_snapshot(view_player_id: int = 0) -> Dictionary:
	_sync_prompt_compat()
	RulesReducerRef.sync_meta(game_state, current_phase, turn_count, dust_fall_count, rng_seed, active_player_id, first_player_id, second_player_id)
	var snapshot := game_state.duplicate(true)
	snapshot["winner_id"] = winner_id
	snapshot["view_player_id"] = view_player_id
	return snapshot

func load_snapshot(snapshot: Dictionary):
	var restored: Dictionary = snapshot.duplicate(true)
	if restored.has("players"):
		var normalized_players := {}
		var restored_players: Dictionary = restored.get("players", {})
		for pid_variant in restored_players.keys():
			normalized_players[int(pid_variant)] = Dictionary(restored_players[pid_variant]).duplicate(true)
		restored["players"] = normalized_players
	if restored.has("opening_reroll_pending"):
		var pending_data = restored.get("opening_reroll_pending")
		if pending_data is Array:
			var normalized_pending_list: Array = []
			for pid_variant in pending_data:
				normalized_pending_list.append(int(pid_variant))
			restored["opening_reroll_pending"] = normalized_pending_list
		elif pending_data is Dictionary:
			var normalized_pending := {}
			for pid_variant in pending_data.keys():
				normalized_pending[int(pid_variant)] = pending_data[pid_variant]
			restored["opening_reroll_pending"] = normalized_pending
	game_state = restored
	current_phase = int(restored.get("phase", GamePhase.INIT))
	first_player_id = int(restored.get("first_player_id", 0))
	second_player_id = int(restored.get("second_player_id", 0))
	active_player_id = int(restored.get("active_player_id", 0))
	turn_count = int(restored.get("turn", 1))
	dust_fall_count = int(restored.get("dust_fall", 0))
	rng_seed = int(restored.get("seed", rng_seed))
	winner_id = int(restored.get("winner_id", -1))
	_sync_prompt_compat()

func has_player_state(pid: int) -> bool:
	return game_state.has("players") and game_state.players.has(pid)

func get_replay_entries() -> Array:
	return replay_entries.duplicate(true)

func get_effective_speed(pid: int) -> int:
	return _get_player_speed(pid)

func get_effective_will(pid: int) -> int:
	return _get_player_will(pid)

func get_reroll_actions_left(pid: int) -> int:
	if not game_state.players.has(pid):
		return 0
	if current_phase == GamePhase.REROLL and game_state.has("opening_reroll_pending"):
		return 1 if game_state.opening_reroll_pending.has(pid) else 0
	return int(game_state.players[pid].get("reroll_actions_left", 0))

func get_match_log_path() -> String:
	return ProjectSettings.globalize_path(match_log_path) if match_log_path != "" else ""

func cleanup():
	if card_catalog != null:
		card_catalog.free()
		card_catalog = null
	if skill_logic != null:
		skill_logic.free()
		skill_logic = null
	artifact_resolver = null

func _start_match_log():
	if not match_log_enabled:
		return
	var ts := "%s_%s" % [str(int(Time.get_unix_time_from_system())), str(Time.get_ticks_usec())]
	match_log_path = "user://match_logs/match_%s_%s_%s.log" % [ts, str(first_player_id), str(second_player_id)]
	DirAccess.make_dir_recursive_absolute("user://match_logs")

func _append_log_record(record: Dictionary):
	if not match_log_enabled or match_log_path == "":
		return
	var mode := FileAccess.READ_WRITE if FileAccess.file_exists(match_log_path) else FileAccess.WRITE
	var file := FileAccess.open(match_log_path, mode)
	if file == null:
		return
	if mode == FileAccess.READ_WRITE:
		file.seek_end()
	file.store_line(JSON.stringify(record))
	file.flush()

func _append_history(event_type: String, payload: Dictionary = {}):
	var entry := {
		"record_type": "history",
		"ts": int(Time.get_unix_time_from_system()),
		"turn": int(turn_count),
		"phase": int(current_phase),
		"active_player_id": int(active_player_id),
		"event": event_type,
		"payload": payload.duplicate(true),
	}
	if not game_state.has("history"):
		game_state["history"] = []
	game_state.history.append(entry)
	_append_log_record(entry)

func _append_replay_start(snapshot: Dictionary):
	var entry := {
		"record_type": "replay_start",
		"ts": int(Time.get_unix_time_from_system()),
		"config": current_match_config.duplicate(true),
		"snapshot_hash": RulesReducerRef.snapshot_hash(snapshot),
		"winner_id": winner_id,
	}
	_append_log_record(entry)

func _append_replay_dispatch(replay_entry: Dictionary):
	var entry := replay_entry.duplicate(true)
	entry["record_type"] = "replay_dispatch"
	entry["ts"] = int(Time.get_unix_time_from_system())
	entry["index"] = replay_entries.size()
	_append_log_record(entry)

func _sync_prompt_compat():
	if not game_state.has("prompts"):
		game_state["prompts"] = []
	if game_state.prompts.is_empty():
		if game_state.has("pending_trigger"):
			game_state.erase("pending_trigger")
		return
	var prompt: Dictionary = game_state.prompts[0]
	var compat: Dictionary = prompt.duplicate(true)
	if not compat.has("player") and compat.has("player_id"):
		compat["player"] = int(compat["player_id"])
	game_state["pending_trigger"] = compat

func _enqueue_prompt(prompt: Dictionary):
	if not game_state.has("prompts"):
		game_state["prompts"] = []
	var data: Dictionary = prompt.duplicate(true)
	if not data.has("player") and data.has("player_id"):
		data["player"] = int(data["player_id"])
	game_state.prompts.append(data)
	_sync_prompt_compat()

func _sync_034_store_to_artifact(player_id: int):
	# UI expects artifact-stored dice objects; 034/A03 currently stores only values.
	if not game_state.players.has(player_id):
		return
	var p_state: Dictionary = game_state.players[player_id]
	if not p_state.has("034_store"):
		return
	if not p_state.has("artifacts") or p_state.artifacts.size() < 1:
		return
	var values: Array = p_state.get("034_store", [])
	var out: Array = []
	for i in range(values.size()):
		out.append({
			"id": -100 - i,
			"val": int(values[i]),
			"type": "meditation",
		})
	p_state.artifacts[0]["stored_dice"] = out

func _set_034_store_values(player_id: int, values: Array):
	if not game_state.players.has(player_id):
		return
	game_state.players[player_id]["034_store"] = values.duplicate()
	_sync_034_store_to_artifact(player_id)

func _get_034_store_setup_spec(card_id: String, side: String) -> Dictionary:
	match "%s|%s" % [card_id, side]:
		"034|left":
			return {"count": 3, "distinct": true, "skill_name": "破障"}
		"034|right":
			return {"count": 3, "distinct": true, "skill_name": "不动菩提"}
		"A03|left":
			return {"count": 2, "distinct": false, "skill_name": "破障"}
		"A03|right":
			return {"count": 2, "distinct": true, "skill_name": "不动菩提"}
	return {}

func _consume_034_store_index(player_id: int, store_index: int) -> int:
	if not game_state.players.has(player_id):
		return -1
	var p_state: Dictionary = game_state.players[player_id]
	var store_vals: Array = p_state.get("034_store", [])
	if store_index < 0 or store_index >= store_vals.size():
		return -1
	var store_val := int(store_vals[store_index])
	store_vals.remove_at(store_index)
	p_state["034_store"] = store_vals
	_sync_034_store_to_artifact(player_id)
	return store_val

func _pop_prompt() -> Dictionary:
	if not game_state.has("prompts") or game_state.prompts.is_empty():
		return {}
	var prompt: Dictionary = game_state.prompts.pop_front()
	_sync_prompt_compat()
	return prompt

func _next_effect_id(kind: String) -> String:
	var counter := int(game_state.get("_effect_counter", 0)) + 1
	game_state["_effect_counter"] = counter
	return "%s_%d" % [kind, counter]

func _enqueue_pending_effect(effect: Dictionary) -> String:
	if not game_state.has("pending_effects"):
		game_state["pending_effects"] = []
	var data: Dictionary = effect.duplicate(true)
	if str(data.get("id", "")) == "":
		data["id"] = _next_effect_id(str(data.get("kind", "effect")))
	game_state.pending_effects.append(data)
	return str(data["id"])

func _take_pending_effect(effect_id: String) -> Dictionary:
	if not game_state.has("pending_effects"):
		return {}
	for i in range(game_state.pending_effects.size()):
		var effect: Dictionary = game_state.pending_effects[i]
		if str(effect.get("id", "")) == effect_id:
			game_state.pending_effects.remove_at(i)
			return effect
	return {}

func _find_die_entry(player_id: int, die_id: int) -> Dictionary:
	if not game_state.players.has(player_id):
		return {}
	var p_state: Dictionary = game_state.players[player_id]
	for zone in ["defense", "attack", "meditation"]:
		for i in range(p_state.dice[zone].size()):
			var die_obj: Dictionary = p_state.dice[zone][i]
			if int(die_obj.get("id", 0)) == die_id:
				return {
					"player_id": player_id,
					"zone": zone,
					"index": i,
					"die": die_obj.duplicate(true),
				}
	return {}

func _remove_die_from_zone(player_id: int, zone: String, die_id: int) -> Dictionary:
	if not game_state.players.has(player_id):
		return {}
	var p_state: Dictionary = game_state.players[player_id]
	for i in range(p_state.dice[zone].size()):
		if int(p_state.dice[zone][i].get("id", 0)) == die_id:
			return p_state.dice[zone].pop_at(i)
	return {}

func _remove_selected_dice_by_ids(player_id: int, selected_ids: Array, allowed_zones: Array = []) -> Array:
	var removed: Array = []
	for die_id_variant in selected_ids:
		var die_id: int = int(die_id_variant)
		var entry: Dictionary = _find_die_entry(player_id, die_id)
		if entry.is_empty():
			return []
		var zone: String = str(entry.get("zone", ""))
		if not allowed_zones.is_empty() and not allowed_zones.has(zone):
			return []
		var die_obj: Dictionary = _remove_die_from_zone(player_id, zone, die_id)
		if die_obj.is_empty():
			return []
		removed.append({
			"zone": zone,
			"die": die_obj.duplicate(true),
		})
	return removed

func _move_die_to_zone(player_id: int, die_id: int, target_zone: String) -> bool:
	var entry := _find_die_entry(player_id, die_id)
	if entry.is_empty():
		return false
	var die_obj: Dictionary = _remove_die_from_zone(player_id, str(entry.get("zone", "")), die_id)
	if die_obj.is_empty():
		return false
	game_state.players[player_id].dice[target_zone].append(die_obj)
	return true

func _build_die_option(player_id: int, zone: String, die_obj: Dictionary, prefix: String = "die") -> Dictionary:
	return {
		"id": "%s:%d:%s:%d" % [prefix, player_id, zone, int(die_obj.get("id", 0))],
		"label": "P%d %s区 %d (ID:%d)" % [player_id, _zone_label(zone), int(die_obj.get("val", 0)), int(die_obj.get("id", 0))],
	}

func _collect_all_dice_options(prefix: String = "die") -> Array:
	var options: Array = []
	for pid_variant in game_state.players.keys():
		var pid := int(pid_variant)
		var p_state: Dictionary = game_state.players[pid]
		for zone in ["defense", "attack", "meditation"]:
			for die_obj in p_state.dice[zone]:
				options.append(_build_die_option(pid, zone, die_obj, prefix))
	return options

func _collect_player_dice_options(player_id: int, prefix: String = "die", min_val: int = 1) -> Array:
	var options: Array = []
	if not game_state.players.has(player_id):
		return options
	var p_state: Dictionary = game_state.players[player_id]
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in p_state.dice[zone]:
			if int(die_obj.get("val", 0)) < min_val:
				continue
			options.append(_build_die_option(player_id, zone, die_obj, prefix))
	return options

func _collect_zone_options(prefix: String = "zone") -> Array:
	var options: Array = []
	for pid_variant in game_state.players.keys():
		var pid := int(pid_variant)
		for zone in ["defense", "attack", "meditation"]:
			options.append({
				"id": "%s:%d:%s" % [prefix, pid, zone],
				"label": "P%d %s" % [pid, zone],
			})
	return options

func _opponent_has_die_value(player_id: int, die_val: int) -> bool:
	var opponent_id := _other_player_id(player_id)
	if not game_state.players.has(opponent_id):
		return false
	var opponent_state: Dictionary = game_state.players[opponent_id]
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in opponent_state.dice[zone]:
			if int(die_obj.get("val", 0)) == die_val:
				return true
	return false

func _can_attack_from_any_zone(player_id: int) -> bool:
	var col1_id := _get_player_artifact_clean_id(player_id, 1)
	var side := str(game_state.players[player_id].artifacts[0].get("state", "inactive"))
	return col1_id == "025" and side == "left"

func _reroll_zone_to_distribution(player_id: int, zone: String) -> Array:
	var rerolled_ids: Array = []
	if not game_state.players.has(player_id):
		return rerolled_ids
	var ids: Array = []
	for die_obj in game_state.players[player_id].dice[zone]:
		ids.append(int(die_obj.get("id", 0)))
	for die_id in ids:
		if _reroll_die_and_reassign(player_id, int(die_id)):
			rerolled_ids.append(int(die_id))
	game_state.players[player_id]["_last_rerolled_dice"] = rerolled_ids.duplicate()
	return rerolled_ids

func _reassign_die_by_value(player_id: int, die_id: int, new_val: int) -> bool:
	var entry := _find_die_entry(player_id, die_id)
	if entry.is_empty():
		return false
	var old_zone := str(entry.get("zone", ""))
	var die_obj: Dictionary = _remove_die_from_zone(player_id, old_zone, die_id)
	if die_obj.is_empty():
		return false
	die_obj["val"] = new_val
	_skill_logic()._reassign_zone_by_value(game_state.players[player_id], die_obj)
	game_state.players[player_id]["_last_new_dice"] = [die_id]
	return true

func _set_die_value_keep_zone(player_id: int, die_id: int, new_val: int) -> bool:
	var entry := _find_die_entry(player_id, die_id)
	if entry.is_empty():
		return false
	var zone := str(entry.get("zone", ""))
	var idx := int(entry.get("index", -1))
	if idx < 0:
		return false
	game_state.players[player_id].dice[zone][idx]["val"] = new_val
	game_state.players[player_id]["_last_new_dice"] = [die_id]
	return true

func _zone_label(zone: String) -> String:
	return str({"defense": "防御", "attack": "攻击", "meditation": "冥想"}.get(zone, zone))
	return str({"defense": "防御", "attack": "攻击", "meditation": "冥想"}.get(zone, zone))

func _zone_label_cn(zone: String) -> String:
	return str({"defense": "防御", "attack": "攻击", "meditation": "冥想"}.get(zone, zone))
	return str({"defense": "防御", "attack": "攻击", "meditation": "冥想"}.get(zone, zone))

func _has_true_sword_active(player_id: int) -> bool:
	if not game_state.players.has(player_id):
		return false
	var card_id := _get_player_artifact_clean_id(player_id, 1)
	var side := str(game_state.players[player_id].artifacts[0].get("state", "inactive"))
	return side == "left" and (card_id == "010" or card_id == "A02")

func _is_true_sword_virtual_entry(entry) -> bool:
	return entry is Dictionary and str(entry.get("kind", "")) == "true_sword"

func _make_true_sword_virtual_entry(source_ids: Array, zone: String) -> Dictionary:
	return {
		"kind": "true_sword",
		"source_ids": source_ids.duplicate(),
		"zone": zone,
		"val": 5,
	}

func _selection_uses_source_die(chosen_ids: Array, die_id: int) -> bool:
	for selected_variant in chosen_ids:
		if _is_true_sword_virtual_entry(selected_variant):
			var selected_entry: Dictionary = selected_variant
			for source_id_variant in selected_entry.get("source_ids", []):
				if int(source_id_variant) == die_id:
					return true
		elif int(selected_variant) == die_id:
			return true
	return false

func _has_explicit_die_selection(selection) -> bool:
	if selection is Dictionary:
		return not Dictionary(selection).is_empty()
	return int(selection) != -1

func _can_use_stored_034_dice(player_id: int) -> bool:
	if not game_state.players.has(player_id):
		return false
	var card_id := _get_player_artifact_clean_id(player_id, 1)
	if not ["034", "A03"].has(card_id):
		return false
	var art_state: Dictionary = game_state.players[player_id].artifacts[0]
	if str(art_state.get("state", "inactive")) != "left":
		return false
	return game_state.players[player_id].get("034_store", []).size() > 0

func _zone_for_player_die_value(player_id: int, die_val: int) -> String:
	if not game_state.players.has(player_id):
		return "defense"
	var p_state: Dictionary = game_state.players[player_id]
	var dist: Dictionary = p_state.get("dice_distribution", _default_dice_distribution()).duplicate(true)
	if dist.has(die_val):
		return str(dist[die_val])
	if dist.has(str(die_val)):
		return str(dist[str(die_val)])
	return "defense"

func _make_stored_die_selection(player_id: int, store_index: int) -> Dictionary:
	if not _can_use_stored_034_dice(player_id):
		return {}
	var store_vals: Array = game_state.players[player_id].get("034_store", [])
	if store_index < 0 or store_index >= store_vals.size():
		return {}
	var die_val := int(store_vals[store_index])
	return {
		"kind": "stored",
		"store_index": store_index,
		"zone": _zone_for_player_die_value(player_id, die_val),
		"val": die_val,
	}

func _selection_uses_store_index(chosen_ids: Array, store_index: int) -> bool:
	for selected_variant in chosen_ids:
		if selected_variant is Dictionary and str(Dictionary(selected_variant).get("kind", "")) == "stored":
			if int(Dictionary(selected_variant).get("store_index", -1)) == store_index:
				return true
	return false

func _build_027_stored_die(player_id: int, die_id: int, die_val: int) -> Dictionary:
	return {
		"id": die_id,
		"val": die_val,
		"type": _zone_for_player_die_value(player_id, die_val),
	}

func _get_027_stored_dice(player_id: int) -> Array:
	if not game_state.players.has(player_id):
		return []
	if _get_player_artifact_clean_id(player_id, 3) != "027":
		return []
	return game_state.players[player_id].artifacts[2].get("stored_dice", [])

func _remove_027_stored_die(player_id: int, stored_index: int) -> Dictionary:
	if not game_state.players.has(player_id):
		return {}
	var art_state: Dictionary = game_state.players[player_id].artifacts[2]
	var stored_dice: Array = art_state.get("stored_dice", [])
	if stored_index < 0 or stored_index >= stored_dice.size():
		return {}
	var removed: Dictionary = Dictionary(stored_dice[stored_index]).duplicate(true)
	stored_dice.remove_at(stored_index)
	art_state["stored_dice"] = stored_dice
	if stored_dice.is_empty():
		game_state.players[player_id]["027_pending_attack_triggers"] = 0
	return removed

func _consume_027_attack_trigger(player_id: int):
	if not game_state.players.has(player_id):
		return
	var p_state: Dictionary = game_state.players[player_id]
	var remaining: int = max(int(p_state.get("027_pending_attack_triggers", 0)) - 1, 0)
	if _get_027_stored_dice(player_id).is_empty():
		remaining = 0
	p_state["027_pending_attack_triggers"] = remaining

func _collect_027_target_options(player_id: int, stored_value: int) -> Array:
	var options: Array = []
	var target_player_id := _other_player_id(player_id)
	if target_player_id == 0 or not game_state.players.has(target_player_id):
		return options
	var zone_labels := {
		"defense": "防御",
		"attack": "攻击",
		"meditation": "冥想",
	}
	for zone in ["defense", "attack", "meditation"]:
		for die_obj_variant in game_state.players[target_player_id].dice[zone]:
			var die_obj: Dictionary = die_obj_variant
			if int(die_obj.get("val", 0)) != stored_value:
				continue
			var die_id := int(die_obj.get("id", 0))
			options.append({
				"id": "027_target:%d:%s:%d" % [target_player_id, zone, die_id],
				"label": "%s区 %d (ID:%d)" % [zone_labels.get(zone, zone), stored_value, die_id],
			})
	return options

func _queue_027_attack_choice_prompt(player_id: int) -> bool:
	var stored_dice: Array = _get_027_stored_dice(player_id)
	if stored_dice.is_empty():
		if game_state.players.has(player_id):
			game_state.players[player_id]["027_pending_attack_triggers"] = 0
		return false
	var options: Array = []
	for i in range(stored_dice.size()):
		var stored_die: Dictionary = Dictionary(stored_dice[i])
		options.append({
			"id": "027_store:%d" % i,
			"label": "点数 %d" % int(stored_die.get("val", 0)),
		})
	var prompt := RulesReducerRef.build_prompt(
		"027_attack_choice",
		player_id,
		"027_attack_choice",
		"027",
		options,
		1,
		1,
		false,
		{}
	)
	prompt["label"] = "寒光：选择 1 枚神骰"
	_enqueue_prompt(prompt)
	return true

func _queue_027_attack_mode_prompt(player_id: int, stored_index: int, stored_value: int) -> bool:
	var options: Array = [{
		"id": "027_move",
		"label": "移入自己的对应区域",
	}]
	if not _collect_027_target_options(player_id, stored_value).is_empty():
		options.append({
			"id": "027_discard",
			"label": "移除此神骰并弃置对方同点数能力骰",
		})
	var prompt := RulesReducerRef.build_prompt(
		"027_attack_mode",
		player_id,
		"027_attack_mode",
		"027",
		options,
		1,
		1,
		false,
		{
			"stored_index": stored_index,
			"stored_value": stored_value,
		}
	)
	prompt["label"] = "寒光：为点数 %d 选择效果" % stored_value
	_enqueue_prompt(prompt)
	return true

func _queue_027_attack_target_prompt(player_id: int, stored_index: int, stored_value: int) -> bool:
	var options: Array = _collect_027_target_options(player_id, stored_value)
	if options.is_empty():
		return false
	var prompt := RulesReducerRef.build_prompt(
		"027_attack_target",
		player_id,
		"027_attack_target",
		"027",
		options,
		1,
		1,
		false,
		{
			"stored_index": stored_index,
			"stored_value": stored_value,
		}
	)
	prompt["label"] = "寒光：选择对方 1 枚同点数能力骰"
	_enqueue_prompt(prompt)
	return true

func _flush_pending_027_prompts(events: Array):
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return
	if not game_state.has("players"):
		return
	if not game_state.has("pending_attacks") or game_state.pending_attacks.is_empty():
		for pid_variant in game_state.players.keys():
			game_state.players[int(pid_variant)]["027_pending_attack_triggers"] = 0
		return
	var candidate_ids: Array = []
	var first_attack: Dictionary = game_state.pending_attacks[0]
	var attack_owner_id := int(first_attack.get("attacker", 0))
	if attack_owner_id != 0:
		candidate_ids.append(attack_owner_id)
	for pid_variant in game_state.players.keys():
		var pid := int(pid_variant)
		if not candidate_ids.has(pid):
			candidate_ids.append(pid)
	for pid in candidate_ids:
		if not game_state.players.has(pid):
			continue
		var p_state: Dictionary = game_state.players[pid]
		if int(p_state.get("027_pending_attack_triggers", 0)) <= 0:
			continue
		if _get_027_stored_dice(pid).is_empty():
			p_state["027_pending_attack_triggers"] = 0
			continue
		if _queue_027_attack_choice_prompt(pid):
			events.append(RulesReducerRef.make_event("prompt_requested", {
				"kind": "027_attack_choice",
				"player_id": pid,
			}))
		return

func _flush_force_end_main(events: Array):
	if current_phase != GamePhase.MAIN:
		return
	if game_state.has("pending_attacks") and not game_state.pending_attacks.is_empty():
		return
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return
	if not game_state.players.has(active_player_id):
		return
	var p_state: Dictionary = game_state.players[active_player_id]
	if not bool(p_state.get("force_end_main", false)):
		return
	var prev_phase := current_phase
	_advance_phase_internal()
	if current_phase != prev_phase:
		p_state["force_end_main"] = false
		events.append(RulesReducerRef.make_event("phase_advanced", {"phase": current_phase}))

func _build_cost_selection_entries(player_id: int, chosen_ids: Array) -> Array:
	var entries: Array = []
	var reserved_sources := {}
	var reserved_store_indices := {}
	for selected_variant in chosen_ids:
		if _is_true_sword_virtual_entry(selected_variant):
			var selected_entry: Dictionary = selected_variant
			var source_ids: Array = selected_entry.get("source_ids", []).duplicate()
			var virtual_zone := str(selected_entry.get("zone", ""))
			if source_ids.size() != 2 or not ["defense", "attack", "meditation"].has(virtual_zone):
				return []
			var source_entries: Array = []
			for source_id_variant in source_ids:
				var source_id := int(source_id_variant)
				if reserved_sources.has(source_id):
					return []
				var source_entry: Dictionary = _find_die_entry(player_id, source_id)
				if source_entry.is_empty():
					return []
				reserved_sources[source_id] = true
				source_entries.append(source_entry.duplicate(true))
			entries.append({
				"kind": "virtual",
				"zone": virtual_zone,
				"die": {"id": 0, "val": 5},
				"source_ids": source_ids.duplicate(),
				"source_entries": source_entries.duplicate(true),
			})
		elif selected_variant is Dictionary and str(Dictionary(selected_variant).get("kind", "")) == "stored":
			var stored_entry: Dictionary = Dictionary(selected_variant)
			if not _can_use_stored_034_dice(player_id):
				return []
			var store_index := int(stored_entry.get("store_index", -1))
			if store_index < 0 or reserved_store_indices.has(store_index):
				return []
			var resolved_stored_entry: Dictionary = _make_stored_die_selection(player_id, store_index)
			if resolved_stored_entry.is_empty():
				return []
			var expected_zone := str(resolved_stored_entry.get("zone", ""))
			var expected_val := int(resolved_stored_entry.get("val", 0))
			if str(stored_entry.get("zone", expected_zone)) != expected_zone:
				return []
			if int(stored_entry.get("val", expected_val)) != expected_val:
				return []
			reserved_store_indices[store_index] = true
			entries.append({
				"kind": "stored",
				"zone": expected_zone,
				"die": {"id": -100 - store_index, "val": expected_val},
				"store_index": store_index,
				"source_ids": [],
				"source_entries": [],
			})
		else:
			var die_id := int(selected_variant)
			if die_id <= 0 or reserved_sources.has(die_id):
				return []
			var entry: Dictionary = _find_die_entry(player_id, die_id)
			if entry.is_empty():
				return []
			reserved_sources[die_id] = true
			entries.append({
				"kind": "real",
				"zone": str(entry.get("zone", "")),
				"die": entry.get("die", {}).duplicate(true),
				"source_ids": [die_id],
				"source_entries": [entry.duplicate(true)],
			})
	return entries

func _collect_true_sword_source_options(player_id: int, chosen_ids: Array = []) -> Array:
	var options: Array = []
	if not game_state.players.has(player_id):
		return options
	var zone_labels := {"defense": "防御", "attack": "攻击", "meditation": "冥想"}
	for zone in ["defense", "attack", "meditation"]:
		for die_obj_variant in game_state.players[player_id].dice[zone]:
			var die_obj: Dictionary = die_obj_variant
			var die_id := int(die_obj.get("id", 0))
			if _selection_uses_source_die(chosen_ids, die_id):
				continue
			options.append({
				"die_id": die_id,
				"zone": zone,
				"label": "选择%s区 %d 点 (ID:%d)" % [str(zone_labels.get(zone, zone)), int(die_obj.get("val", 0)), die_id],
			})
	return options

func _can_begin_true_sword(player_id: int, chosen_ids: Array = []) -> bool:
	return _has_true_sword_active(player_id) and _collect_true_sword_source_options(player_id, chosen_ids).size() >= 2

func _can_add_true_sword_zone(player_id: int, chosen_ids: Array, profile: Dictionary, zone: String, source_ids: Array, selection_kind: String) -> bool:
	var tentative: Array = chosen_ids.duplicate(true)
	tentative.append(_make_true_sword_virtual_entry(source_ids, zone))
	match selection_kind:
		"effect_die_selection":
			return _effect_cost_selection_is_valid(player_id, tentative, profile, false)
		"startup_cost_selection":
			return _startup_cost_selection_is_valid(player_id, tentative, profile, false)
		"attack_use_selection":
			return zone == "attack"
		"defense_use_selection":
			var allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
			return chosen_ids.is_empty() and allowed_zones.size() == 1 and zone == str(allowed_zones[0])
	return false

func _collect_true_sword_zone_options(player_id: int, chosen_ids: Array, profile: Dictionary, source_ids: Array, selection_kind: String) -> Array:
	var options: Array = []
	var candidate_zones: Array = profile.get("allowed_zones", []).duplicate()
	if candidate_zones.is_empty():
		candidate_zones = ["defense", "attack", "meditation"]
	for zone_variant in candidate_zones:
		var zone := str(zone_variant)
		if _can_add_true_sword_zone(player_id, chosen_ids, profile, zone, source_ids, selection_kind):
			options.append(zone)
	return options

func _queue_true_sword_prompt(player_id: int, source_card: String, selection_kind: String, parent_effect: Dictionary, chosen_ids: Array, selection_profile: Dictionary, source_ids: Array = []) -> bool:
	if not _has_true_sword_active(player_id):
		return false
	var clean_options: Array = []
	var clean_label := "真实之剑：选择 2 枚素材骰"
	if source_ids.size() < 2:
		var clean_selected_lookup := {}
		for source_id_variant in source_ids:
			clean_selected_lookup[int(source_id_variant)] = true
		for option_variant in _collect_true_sword_source_options(player_id, chosen_ids):
			var option: Dictionary = option_variant
			var die_id := int(option.get("die_id", 0))
			if clean_selected_lookup.has(die_id):
				continue
			clean_options.append({
				"id": "true_sword_source:%d" % die_id,
				"label": str(option.get("label", "")),
			})
		clean_label = "真实之剑：选择 2 枚素材骰（已选 %d/2）" % source_ids.size()
	else:
		for zone_variant in _collect_true_sword_zone_options(player_id, chosen_ids, selection_profile, source_ids, selection_kind):
			var zone := str(zone_variant)
			clean_options.append({
				"id": "true_sword_zone:%s" % zone,
				"label": "视为 1 枚 5 点%s骰" % _zone_label_cn(zone),
			})
		clean_label = "真实之剑：选择本次视为的能力骰类型"
	clean_options.append({"id": "true_sword_cancel", "label": "返回原流程"})
	if clean_options.size() <= 1:
		return false
	var clean_effect_id := _enqueue_pending_effect({
		"kind": "true_sword_selection",
		"player_id": player_id,
		"source_card": source_card,
		"selection_kind": selection_kind,
		"parent_effect": parent_effect.duplicate(true),
		"chosen_ids": chosen_ids.duplicate(true),
		"selection_profile": selection_profile.duplicate(true),
		"source_ids": source_ids.duplicate(),
	})
	var clean_prompt := RulesReducerRef.build_prompt(
		"true_sword_selection",
		player_id,
		"true_sword_selection",
		source_card,
		clean_options,
		1,
		1,
		false,
		{"effect_id": clean_effect_id}
	)
	clean_prompt["label"] = clean_label
	_enqueue_prompt(clean_prompt)
	return true
	if not _has_true_sword_active(player_id):
		return false
	var options: Array = []
	var label := "真实之剑：选择 2 枚素材骰"
	if source_ids.size() < 2:
		var selected_lookup := {}
		for source_id_variant in source_ids:
			selected_lookup[int(source_id_variant)] = true
		for option_variant in _collect_true_sword_source_options(player_id, chosen_ids):
			var option: Dictionary = option_variant
			var die_id := int(option.get("die_id", 0))
			if selected_lookup.has(die_id):
				continue
			options.append({
				"id": "true_sword_source:%d" % die_id,
				"label": str(option.get("label", "")),
			})
		label = "真实之剑：选择 2 枚素材骰（已选 %d/2）" % source_ids.size()
	else:
		var zone_labels := {"defense": "防御", "attack": "攻击", "meditation": "冥想"}
		for zone_variant in _collect_true_sword_zone_options(player_id, chosen_ids, selection_profile, source_ids, selection_kind):
			var zone := str(zone_variant)
			options.append({
				"id": "true_sword_zone:%s" % zone,
				"label": "视为 1 枚 5 点%s骰" % str(zone_labels.get(zone, zone)),
			})
		label = "真实之剑：选择本次视为的能力骰类型"
	options.append({"id": "true_sword_cancel", "label": "返回原流程"})
	if options.size() <= 1:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "true_sword_selection",
		"player_id": player_id,
		"source_card": source_card,
		"selection_kind": selection_kind,
		"parent_effect": parent_effect.duplicate(true),
		"chosen_ids": chosen_ids.duplicate(true),
		"selection_profile": selection_profile.duplicate(true),
		"source_ids": source_ids.duplicate(),
	})
	var prompt := RulesReducerRef.build_prompt(
		"true_sword_selection",
		player_id,
		"true_sword_selection",
		source_card,
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = label
	_enqueue_prompt(prompt)
	return true

func _queue_or_finalize_effect_cost_prompt(player_id: int, effect_data: Dictionary, chosen_ids: Array) -> Array:
	var events: Array = []
	var selection_profile: Dictionary = effect_data.get("selection_profile", {}).duplicate(true)
	var should_auto_finish: bool = bool(selection_profile.get("auto_finish_on_max", true))
	var max_count: int = int(selection_profile.get("max_count", 0))
	var reached_max := max_count > 0 and chosen_ids.size() >= max_count
	if should_auto_finish and reached_max and _effect_cost_selection_is_valid(player_id, chosen_ids, selection_profile, true):
		events.append_array(_resume_effect_with_selected_dice(player_id, effect_data, chosen_ids))
		return events
	if _queue_effect_cost_selection_prompt(
		player_id,
		str(effect_data.get("source_card", "")),
		str(effect_data.get("prompt_label", "")),
		selection_profile,
		str(effect_data.get("resume_kind", "")),
		effect_data.get("resume_payload", {}).duplicate(true),
		chosen_ids
	):
		return events
	if _effect_cost_selection_is_valid(player_id, chosen_ids, selection_profile, true):
		events.append_array(_resume_effect_with_selected_dice(player_id, effect_data, chosen_ids))
	return events

func _continue_true_sword_parent_selection(player_id: int, selection_kind: String, parent_effect: Dictionary, chosen_ids: Array) -> Array:
	match selection_kind:
		"effect_die_selection":
			return _queue_or_finalize_effect_cost_prompt(player_id, parent_effect, chosen_ids)
		"startup_cost_selection":
			return _queue_or_finalize_startup_cost_prompt(
				player_id,
				int(parent_effect.get("artifact_col", 0)),
				str(parent_effect.get("card_id", "")),
				str(parent_effect.get("side", "")),
				chosen_ids
			)
		"attack_use_selection":
			return _queue_or_finalize_attack_use_prompt(player_id, parent_effect, chosen_ids)
		"defense_use_selection":
			return _queue_or_finalize_defense_use_prompt(player_id, parent_effect, chosen_ids)
	return []

func _consume_selected_cost_entries(player_id: int, chosen_ids: Array, allowed_cost_zones: Array = []) -> Array:
	var removed: Array = []
	var entries: Array = _build_cost_selection_entries(player_id, chosen_ids)
	if entries.size() != chosen_ids.size():
		return []
	var stored_entries: Array = []
	var non_stored_entries: Array = []
	for entry_variant in entries:
		if str(Dictionary(entry_variant).get("kind", "")) == "stored":
			stored_entries.append(Dictionary(entry_variant).duplicate(true))
		else:
			non_stored_entries.append(Dictionary(entry_variant).duplicate(true))
	stored_entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("store_index", -1)) > int(b.get("store_index", -1))
	)
	var ordered_entries: Array = []
	ordered_entries.append_array(stored_entries)
	ordered_entries.append_array(non_stored_entries)
	for entry_variant in ordered_entries:
		var entry: Dictionary = entry_variant
		var cost_zone := str(entry.get("zone", ""))
		if not allowed_cost_zones.is_empty() and not allowed_cost_zones.has(cost_zone):
			return []
		if str(entry.get("kind", "")) == "stored":
			var removed_val := _consume_034_store_index(player_id, int(entry.get("store_index", -1)))
			if removed_val < 0:
				return []
			removed.append({
				"zone": cost_zone,
				"die": {"id": -100 - int(entry.get("store_index", -1)), "val": removed_val},
				"stored": true,
			})
			if cost_zone == "defense" or cost_zone == "meditation":
				_skill_logic().on_zone_dice_consumed(player_id, cost_zone, 1, game_state)
		elif str(entry.get("kind", "")) == "virtual":
			var removed_sources: Array = []
			for source_entry_variant in entry.get("source_entries", []):
				var source_entry: Dictionary = source_entry_variant
				var source_zone := str(source_entry.get("zone", ""))
				var source_id := int(source_entry.get("die", {}).get("id", 0))
				var source_die: Dictionary = _remove_die_from_zone(player_id, source_zone, source_id)
				if source_die.is_empty():
					return []
				removed_sources.append({
					"zone": source_zone,
					"die": source_die.duplicate(true),
				})
			removed.append({
				"zone": cost_zone,
				"die": {"id": 0, "val": 5},
				"virtual": true,
				"source_dice": removed_sources.duplicate(true),
			})
			if cost_zone == "defense" or cost_zone == "meditation":
				_skill_logic().on_zone_dice_consumed(player_id, cost_zone, 1, game_state)
		else:
			var real_sources: Array = entry.get("source_entries", [])
			if real_sources.is_empty():
				return []
			var real_source: Dictionary = real_sources[0]
			var real_zone := str(real_source.get("zone", ""))
			var real_id := int(real_source.get("die", {}).get("id", 0))
			var real_die: Dictionary = _remove_die_from_zone(player_id, real_zone, real_id)
			if real_die.is_empty():
				return []
			removed.append({
				"zone": cost_zone,
				"die": real_die.duplicate(true),
			})
			if cost_zone == "defense" or cost_zone == "meditation":
				_skill_logic().on_zone_dice_consumed(player_id, cost_zone, 1, game_state)
	return removed

func _build_attack_use_entries(player_id: int, chosen_ids: Array) -> Array:
	var entries: Array = _build_cost_selection_entries(player_id, chosen_ids)
	if entries.size() != chosen_ids.size():
		return []
	var allow_any_zone_attack: bool = _can_attack_from_any_zone(player_id)
	for entry_variant in entries:
		var entry: Dictionary = entry_variant
		var zone: String = str(entry.get("zone", ""))
		var die_val: int = int(entry.get("die", {}).get("val", 0))
		if zone == "attack":
			continue
		if not allow_any_zone_attack:
			return []
		if _opponent_has_die_value(player_id, die_val):
			return []
	return entries

func _queue_attack_use_prompt(player_id: int, chosen_ids: Array = []) -> bool:
	if not game_state.players.has(player_id):
		return false
	var p_state: Dictionary = game_state.players[player_id]
	var allow_any_zone_attack: bool = _can_attack_from_any_zone(player_id)
	var options: Array = []
	var zone_labels: Dictionary = {"defense": "防御", "attack": "攻击", "meditation": "冥想"}
	for zone in ["attack", "defense", "meditation"]:
		if zone != "attack" and not allow_any_zone_attack:
			continue
		for die_obj_variant in p_state.dice[zone]:
			var die_obj: Dictionary = die_obj_variant
			var die_id: int = int(die_obj.get("id", 0))
			if _selection_uses_source_die(chosen_ids, die_id):
				continue
			var tentative_ids: Array = chosen_ids.duplicate(true)
			tentative_ids.append(die_id)
			if _build_attack_use_entries(player_id, tentative_ids).size() != tentative_ids.size():
				continue
			options.append({
				"id": "attack_use:%s:%d" % [zone, die_id],
				"label": "选择%s区 %d 点作为攻击骰" % [str(zone_labels.get(zone, zone)), int(die_obj.get("val", 0))],
			})
	if _can_use_stored_034_dice(player_id):
		var store_vals: Array = game_state.players[player_id].get("034_store", [])
		for store_index in range(store_vals.size()):
			if _selection_uses_store_index(chosen_ids, store_index):
				continue
			var stored_selection: Dictionary = _make_stored_die_selection(player_id, store_index)
			if stored_selection.is_empty():
				continue
			var tentative_store: Array = chosen_ids.duplicate(true)
			tentative_store.append(stored_selection)
			if _build_attack_use_entries(player_id, tentative_store).size() != tentative_store.size():
				continue
			var stored_zone := str(stored_selection.get("zone", ""))
			var stored_val := int(stored_selection.get("val", 0))
			options.append({
				"id": "attack_use_store:%d" % store_index,
				"label": "使用存放骰 %d 点（视为%s骰）攻击" % [stored_val, str(zone_labels.get(stored_zone, stored_zone))],
			})
	if _can_begin_true_sword(player_id, chosen_ids):
		options.append({
			"id": "attack_use_true_sword",
			"label": "启动真实之剑",
		})
	var chosen_valid: bool = _build_attack_use_entries(player_id, chosen_ids).size() == chosen_ids.size()
	if (chosen_valid and not chosen_ids.is_empty()) or (chosen_ids.is_empty() and bool(p_state.get("allow_attack_without_dice", false))):
		options.append({
			"id": "attack_use_finish",
			"label": "确认攻击 (%d)" % chosen_ids.size(),
		})
	options.append({
		"id": "attack_use_cancel",
		"label": "取消攻击",
	})
	if options.size() <= 1 and not ((chosen_valid and not chosen_ids.is_empty()) or bool(p_state.get("allow_attack_without_dice", false))):
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "attack_use_selection",
		"player_id": player_id,
		"chosen_ids": chosen_ids.duplicate(true),
	})
	var source_card := _get_player_artifact_clean_id(player_id, 1) if _has_true_sword_active(player_id) else "attack"
	var prompt := RulesReducerRef.build_prompt(
		"attack_use_selection",
		player_id,
		"attack_use_selection",
		source_card,
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "攻击：选择要使用的攻击骰"
	_enqueue_prompt(prompt)
	return true

func _queue_or_finalize_attack_use_prompt(player_id: int, effect_data: Dictionary, chosen_ids: Array) -> Array:
	var events: Array = []
	if _queue_attack_use_prompt(player_id, chosen_ids):
		return events
	var p_state: Dictionary = game_state.players[player_id]
	var chosen_valid: bool = _build_attack_use_entries(player_id, chosen_ids).size() == chosen_ids.size()
	if (chosen_valid and not chosen_ids.is_empty()) or (chosen_ids.is_empty() and bool(p_state.get("allow_attack_without_dice", false))):
		events.append_array(_resolve_attack_with_selected_entries(player_id, chosen_ids))
	return events

func _build_defense_use_entries(player_id: int, chosen_ids: Array, defense_zone: String) -> Array:
	var entries: Array = _build_cost_selection_entries(player_id, chosen_ids)
	if entries.size() != chosen_ids.size():
		return []
	for entry_variant in entries:
		var entry: Dictionary = entry_variant
		if str(entry.get("zone", "")) != defense_zone:
			return []
	return entries

func _queue_defense_use_prompt(player_id: int, current_attack: Dictionary, chosen_ids: Array = []) -> bool:
	if not game_state.players.has(player_id):
		return false
	var defense_zone: String = str(current_attack.get("defense_zone", "defense"))
	var options: Array = []
	var zone_label: String = str({"defense": "防御", "attack": "攻击", "meditation": "冥想"}.get(defense_zone, defense_zone))
	for die_obj_variant in game_state.players[player_id].dice[defense_zone]:
		var die_obj: Dictionary = die_obj_variant
		var die_id: int = int(die_obj.get("id", 0))
		if _selection_uses_source_die(chosen_ids, die_id):
			continue
		var tentative_ids: Array = chosen_ids.duplicate(true)
		tentative_ids.append(die_id)
		if _build_defense_use_entries(player_id, tentative_ids, defense_zone).size() != tentative_ids.size():
			continue
		options.append({
			"id": "defense_use:%s:%d" % [defense_zone, die_id],
			"label": "使用%s区 %d 点进行防御" % [zone_label, int(die_obj.get("val", 0))],
		})
	if chosen_ids.is_empty() and _can_use_stored_034_dice(player_id):
		var store_vals: Array = game_state.players[player_id].get("034_store", [])
		for store_index in range(store_vals.size()):
			var stored_selection: Dictionary = _make_stored_die_selection(player_id, store_index)
			if stored_selection.is_empty() or str(stored_selection.get("zone", "")) != defense_zone:
				continue
			options.append({
				"id": "defense_use_store:%d" % store_index,
				"label": "使用存放骰 %d 点进行防御" % int(stored_selection.get("val", 0)),
			})
	if chosen_ids.is_empty() and _can_begin_true_sword(player_id, chosen_ids) and _can_add_true_sword_zone(
		player_id,
		chosen_ids,
		{"allowed_zones": [defense_zone], "min_count": 1, "max_count": 1},
		defense_zone,
		[],
		"defense_use_selection"
	):
		options.append({
			"id": "defense_use_true_sword",
			"label": "启动真实之剑",
		})
	options.append({
		"id": "defense_use_skip",
		"label": "不防御",
	})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "defense_use_selection",
		"player_id": player_id,
		"attack": current_attack.duplicate(true),
		"defense_zone": defense_zone,
		"chosen_ids": chosen_ids.duplicate(true),
	})
	var source_card := _get_player_artifact_clean_id(player_id, 1) if _has_true_sword_active(player_id) else "defense"
	var prompt := RulesReducerRef.build_prompt(
		"defense_use_selection",
		player_id,
		"defense_use_selection",
		source_card,
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "防御：选择本次使用的%s骰" % zone_label
	_enqueue_prompt(prompt)
	return true

func _queue_or_finalize_defense_use_prompt(player_id: int, effect_data: Dictionary, chosen_ids: Array) -> Array:
	var attack: Dictionary = effect_data.get("attack", {}).duplicate(true)
	var defense_zone: String = str(effect_data.get("defense_zone", attack.get("defense_zone", "defense")))
	if chosen_ids.is_empty():
		var prompt_events: Array = []
		if _queue_defense_use_prompt(player_id, attack, chosen_ids):
			return prompt_events
		prompt_events.append_array(_resolve_defense_with_selection(player_id, attack, -1))
		return prompt_events
	var valid: bool = _build_defense_use_entries(player_id, chosen_ids, defense_zone).size() == chosen_ids.size()
	if valid:
		return _resolve_defense_with_selection(player_id, attack, chosen_ids[0])
	return []

func _queue_virtual_attack(player_id: int, die_val: int) -> Array:
	var events: Array = []
	if not game_state.has("pending_attacks"):
		game_state["pending_attacks"] = []
	var hint_texts: Array = _skill_logic().collect_attack_damage_hints(player_id, game_state)
	var base_buff := int(_skill_logic().compute_attack_damage_bonus(player_id, game_state))
	var def_mode: String = str(_skill_logic().allow_defense_zone_for_attack(player_id, game_state))
	var dmg := die_val + base_buff
	var mod: Dictionary = _skill_logic().on_attack_created(player_id, dmg, die_val, game_state)
	if str(mod.get("hint", "")) != "":
		hint_texts.append(str(mod.get("hint", "")))
	game_state.pending_attacks.append({
		"attacker": player_id,
		"damage": int(mod.get("damage", dmg)),
		"unblockable": bool(mod.get("unblockable", false)),
		"die_val": int(mod.get("die_val", die_val)),
		"defense_zone": def_mode,
		"is_virtual": true,
	})
	if hint_texts.size() > 0:
		game_state["attack_hint"] = {"player": player_id, "text": " | ".join(hint_texts)}
	events.append(RulesReducerRef.make_event("attack_created", {"player_id": player_id, "count": 1, "virtual": true}))
	return events

func _other_player_id(player_id: int, state: Dictionary = game_state) -> int:
	for pid in state.players.keys():
		if int(pid) != player_id:
			return int(pid)
	return 0

func _create_initial_player_state(pid: int) -> Dictionary:
	var loadout: Array = player_loadouts.get(pid, ["001", "002", "003"])
	var c1_stats := _get_card_stats(str(loadout[0]))
	var c2_stats := _get_card_stats(str(loadout[1]))
	var c3_stats := _get_card_stats(str(loadout[2]))
	var dice_dist: Dictionary = c2_stats.get("dist", _default_dice_distribution()).duplicate(true)
	return {
		"loadout": loadout.duplicate(),
		"life": c3_stats.get("life", 20),
		"speed": c1_stats.get("speed", 3),
		"will": c1_stats.get("will", 5),
		"dice_distribution": dice_dist,
		"artifacts": [
			{"state": "inactive", "stacks": 0, "stored_dice": [], "startup_used_turn": -1},
			{"state": "inactive", "stacks": 0, "stored_dice": [], "startup_used_turn": -1},
			{"charge": 0, "active": false, "req": c3_stats.get("charge_req", 3), "stacks": 0, "stored_dice": []},
		],
		"ultimate_used": false,
		"extra_dust_rise": 0,
		"free_dust_rise": 0,
		"_dust_rise_done_this_turn": false,
		"dust_mark_manual_end_pending": false,
		"force_end_main": false,
		"027_pending_attack_triggers": 0,
		"001_unblockable": false,
		"001_triggers_used": 0,
		"002_dmg_buff": 0,
		"dice": {
			"defense": [],
			"attack": [],
			"meditation": [],
		},
		"dice_id_counter": 0,
		"has_dust_mark": false,
	}

func _normalize_player_loadouts(loadouts: Dictionary) -> Dictionary:
	var normalized: Dictionary = {}
	for key_variant in loadouts.keys():
		var pid := int(key_variant)
		normalized[pid] = Array(loadouts[key_variant]).duplicate(true)
	return normalized

func _ensure_card_catalog():
	if card_catalog == null:
		card_catalog = CardCatalogRef.new()
		card_catalog.load_local_data()

func _skill_logic() -> Node:
	if skill_logic == null:
		skill_logic = SkillLogicRef.new()
	skill_logic.engine = self
	return skill_logic

func _resolver() -> RefCounted:
	if artifact_resolver == null:
		artifact_resolver = ArtifactResolverRef.new()
	return artifact_resolver

func _get_card_display_name(card_id: String) -> String:
	_ensure_card_catalog()
	var card_data: Dictionary = card_catalog.get_card(card_id)
	if not card_data.is_empty():
		var display_name := str(card_data.get("name", ""))
		if display_name != "":
			return display_name
	return str(card_id)

func _effect_kind_label(effect_kind: String) -> String:
	match effect_kind:
		"startup":
			return "启动效果"
		"charge":
			return "充能效果"
		"trigger":
			return "触发效果"
		"ultimate":
			return "必杀效果"
	return "效果"

func _slot_label(slot: String) -> String:
	match slot:
		"left":
			return "左式"
		"right":
			return "右式"
		"ultimate":
			return "必杀"
	return ""

func _effect_confirmation_is_optional(card_id: String, slot: String, effect_kind: String) -> bool:
	if effect_kind != "trigger":
		return false
	_ensure_card_catalog()
	var skill_spec: Dictionary = card_catalog.get_skill_spec(card_id, slot)
	var choice_points: Array = skill_spec.get("choice_points", []).duplicate()
	return choice_points.has("optional")

func _queue_effect_confirmation_prompt(player_id: int, card_id: String, slot: String, effect_kind: String, resume_kind: String, resume_payload: Dictionary = {}) -> bool:
	var optional_ui := _effect_confirmation_is_optional(card_id, slot, effect_kind)
	var options_ui: Array = [{"id": "confirm", "label": "确认执行"}]
	if optional_ui:
		options_ui.append({"id": "skip", "label": "跳过本次"})
	var effect_id_ui := _enqueue_pending_effect({
		"kind": "effect_confirmation",
		"player_id": player_id,
		"card_id": card_id,
		"slot": slot,
		"effect_kind": effect_kind,
		"resume_kind": resume_kind,
		"resume_payload": resume_payload.duplicate(true),
		"optional": optional_ui,
	})
	var slot_label_ui: String = str({"left": "左式", "right": "右式", "ultimate": "必杀"}.get(slot, ""))
	var effect_label_ui: String = str({"startup": "启动效果", "charge": "充能效果", "trigger": "触发效果", "ultimate": "必杀效果"}.get(effect_kind, "效果"))
	var label_prefix_ui := _get_card_display_name(card_id)
	if str(slot_label_ui) != "":
		label_prefix_ui += " " + str(slot_label_ui)
	var prompt_ui := RulesReducerRef.build_prompt(
		"effect_confirmation",
		player_id,
		"effect_confirmation",
		card_id,
		options_ui,
		1,
		1,
		false,
		{"effect_id": effect_id_ui}
	)
	prompt_ui["label"] = "%s：确认执行%s" % [label_prefix_ui, effect_label_ui]
	_enqueue_prompt(prompt_ui)
	return true
	var optional := _effect_confirmation_is_optional(card_id, slot, effect_kind)
	var options: Array = [{"id": "confirm", "label": "确认执行"}]
	if optional:
		options.append({"id": "skip", "label": "跳过本次"})
	var effect_id := _enqueue_pending_effect({
		"kind": "effect_confirmation",
		"player_id": player_id,
		"card_id": card_id,
		"slot": slot,
		"effect_kind": effect_kind,
		"resume_kind": resume_kind,
		"resume_payload": resume_payload.duplicate(true),
		"optional": optional,
	})
	var slot_label := _slot_label(slot)
	var label_prefix := _get_card_display_name(card_id)
	if slot_label != "":
		label_prefix += " " + slot_label
	var prompt := RulesReducerRef.build_prompt(
		"effect_confirmation",
		player_id,
		"effect_confirmation",
		card_id,
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "%s：确认执行%s" % [label_prefix, _effect_kind_label(effect_kind)]
	_enqueue_prompt(prompt)
	return true

func _effect_cost_selection_is_valid(player_id: int, chosen_ids: Array, profile: Dictionary, require_minimum: bool = true) -> bool:
	if not game_state.players.has(player_id):
		return false
	var min_count: int = int(profile.get("min_count", 0))
	var max_count: int = int(profile.get("max_count", chosen_ids.size()))
	if chosen_ids.size() > max_count:
		return false
	if require_minimum and chosen_ids.size() < min_count:
		return false
	var allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
	var max_by_zone: Dictionary = profile.get("max_by_zone", {}).duplicate(true)
	var exact_by_zone: Dictionary = profile.get("exact_by_zone", {}).duplicate(true)
	var zone_counts := {"defense": 0, "attack": 0, "meditation": 0}
	var entries: Array = _build_cost_selection_entries(player_id, chosen_ids)
	if entries.size() != chosen_ids.size():
		return false
	for entry_variant in entries:
		var entry: Dictionary = entry_variant
		var zone: String = str(entry.get("zone", ""))
		if not allowed_zones.is_empty() and not allowed_zones.has(zone):
			return false
		zone_counts[zone] = int(zone_counts.get(zone, 0)) + 1
		if max_by_zone.has(zone) and int(zone_counts.get(zone, 0)) > int(max_by_zone.get(zone, 0)):
			return false
		if exact_by_zone.has(zone) and int(zone_counts.get(zone, 0)) > int(exact_by_zone.get(zone, 0)):
			return false
	if require_minimum:
		for zone_key_variant in exact_by_zone.keys():
			var zone_key: String = str(zone_key_variant)
			if int(zone_counts.get(zone_key, 0)) != int(exact_by_zone.get(zone_key, 0)):
				return false
	return true

func _count_available_effect_cost_choices(player_id: int, profile: Dictionary, chosen_ids: Array = []) -> int:
	if not game_state.players.has(player_id):
		return 0
	var allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
	var count := 0
	for zone_variant in allowed_zones:
		var zone := str(zone_variant)
		for die_obj_variant in game_state.players[player_id].dice[zone]:
			var die_obj: Dictionary = Dictionary(die_obj_variant)
			var die_id := int(die_obj.get("id", 0))
			if _selection_uses_source_die(chosen_ids, die_id):
				continue
			var tentative_ids: Array = chosen_ids.duplicate(true)
			tentative_ids.append(die_id)
			if _effect_cost_selection_is_valid(player_id, tentative_ids, profile, false):
				count += 1
	if bool(profile.get("allow_stored_dice", false)) and _can_use_stored_034_dice(player_id):
		var store_vals: Array = game_state.players[player_id].get("034_store", [])
		for store_index in range(store_vals.size()):
			if _selection_uses_store_index(chosen_ids, store_index):
				continue
			var stored_selection: Dictionary = _make_stored_die_selection(player_id, store_index)
			if stored_selection.is_empty():
				continue
			var tentative_store: Array = chosen_ids.duplicate(true)
			tentative_store.append(stored_selection)
			if _effect_cost_selection_is_valid(player_id, tentative_store, profile, false):
				count += 1
	if bool(profile.get("allow_true_sword", false)):
		var max_count: int = int(profile.get("max_count", 0))
		if (max_count <= 0 or chosen_ids.size() < max_count) and _can_begin_true_sword(player_id, chosen_ids):
			count += 1
	return count

func _effect_target_selection_is_valid(target_player_id: int, chosen_ids: Array, profile: Dictionary, require_minimum: bool = true) -> bool:
	if not game_state.players.has(target_player_id):
		return false
	var min_count: int = int(profile.get("min_count", 0))
	var max_count: int = int(profile.get("max_count", chosen_ids.size()))
	if chosen_ids.size() > max_count:
		return false
	if require_minimum and chosen_ids.size() < min_count:
		return false
	var allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
	var max_by_zone: Dictionary = profile.get("max_by_zone", {}).duplicate(true)
	var exact_by_zone: Dictionary = profile.get("exact_by_zone", {}).duplicate(true)
	var seen := {}
	var zone_counts := {"defense": 0, "attack": 0, "meditation": 0}
	for die_id_variant in chosen_ids:
		var die_id: int = int(die_id_variant)
		if seen.has(die_id):
			return false
		seen[die_id] = true
		var entry: Dictionary = _find_die_entry(target_player_id, die_id)
		if entry.is_empty():
			return false
		var zone: String = str(entry.get("zone", ""))
		if not allowed_zones.is_empty() and not allowed_zones.has(zone):
			return false
		zone_counts[zone] = int(zone_counts.get(zone, 0)) + 1
		if max_by_zone.has(zone) and int(zone_counts.get(zone, 0)) > int(max_by_zone.get(zone, 0)):
			return false
		if exact_by_zone.has(zone) and int(zone_counts.get(zone, 0)) > int(exact_by_zone.get(zone, 0)):
			return false
	if require_minimum:
		for zone_key_variant in exact_by_zone.keys():
			var zone_key: String = str(zone_key_variant)
			if int(zone_counts.get(zone_key, 0)) != int(exact_by_zone.get(zone_key, 0)):
				return false
	return true

func _queue_effect_cost_selection_prompt(player_id: int, source_card: String, prompt_label: String, profile: Dictionary, resume_kind: String, resume_payload: Dictionary = {}, chosen_ids: Array = []) -> bool:
	if not game_state.players.has(player_id):
		return false
	var clean_max_count: int = int(profile.get("max_count", 0))
	var clean_min_count: int = int(profile.get("min_count", 0))
	var clean_allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
	var clean_options: Array = []
	for zone_variant in clean_allowed_zones:
		var zone := str(zone_variant)
		for die_obj_variant in game_state.players[player_id].dice[zone]:
			var die_obj: Dictionary = Dictionary(die_obj_variant)
			var die_id: int = int(die_obj.get("id", 0))
			if _selection_uses_source_die(chosen_ids, die_id):
				continue
			var clean_tentative_ids: Array = chosen_ids.duplicate(true)
			clean_tentative_ids.append(die_id)
			if not _effect_cost_selection_is_valid(player_id, clean_tentative_ids, profile, false):
				continue
			clean_options.append({
				"id": "effect_cost:%s:%d" % [zone, die_id],
				"label": "选择%s区 %d 点 (ID:%d)" % [_zone_label_cn(zone), int(die_obj.get("val", 0)), die_id],
			})
	if bool(profile.get("allow_stored_dice", false)) and _can_use_stored_034_dice(player_id):
		var clean_store_vals: Array = game_state.players[player_id].get("034_store", [])
		for store_index in range(clean_store_vals.size()):
			if _selection_uses_store_index(chosen_ids, store_index):
				continue
			var clean_stored_selection: Dictionary = _make_stored_die_selection(player_id, store_index)
			if clean_stored_selection.is_empty():
				continue
			var clean_tentative_store: Array = chosen_ids.duplicate(true)
			clean_tentative_store.append(clean_stored_selection)
			if not _effect_cost_selection_is_valid(player_id, clean_tentative_store, profile, false):
				continue
			var clean_store_zone := str(clean_stored_selection.get("zone", ""))
			var clean_store_val := int(clean_stored_selection.get("val", 0))
			clean_options.append({
				"id": "effect_cost_store:%d" % store_index,
				"label": "使用存放骰 %d 点（视为%s骰）" % [clean_store_val, _zone_label_cn(clean_store_zone)],
			})
	if bool(profile.get("allow_true_sword", false)) and (clean_max_count <= 0 or chosen_ids.size() < clean_max_count) and _can_begin_true_sword(player_id, chosen_ids):
		clean_options.append({
			"id": "effect_cost_true_sword",
			"label": "启动真实之剑",
		})
	if _effect_cost_selection_is_valid(player_id, chosen_ids, profile, true):
		clean_options.append({
			"id": "effect_cost_finish",
			"label": "确认使用 (%d/%d)" % [chosen_ids.size(), max(clean_min_count, chosen_ids.size()) if clean_max_count <= 0 else clean_max_count],
		})
	if clean_options.is_empty():
		return false
	var clean_effect_id := _enqueue_pending_effect({
		"kind": "effect_die_selection",
		"player_id": player_id,
		"source_card": source_card,
		"prompt_label": prompt_label,
		"selection_profile": profile.duplicate(true),
		"chosen_ids": chosen_ids.duplicate(true),
		"resume_kind": resume_kind,
		"resume_payload": resume_payload.duplicate(true),
	})
	var clean_prompt := RulesReducerRef.build_prompt(
		"effect_die_selection",
		player_id,
		"effect_die_selection",
		source_card,
		clean_options,
		1,
		1,
		false,
		{"effect_id": clean_effect_id}
	)
	var clean_progress_suffix := ""
	if clean_max_count > 1:
		clean_progress_suffix = "（已选 %d/%d）" % [chosen_ids.size(), clean_max_count]
	elif clean_min_count > 0:
		clean_progress_suffix = "（已选 %d/%d）" % [chosen_ids.size(), clean_min_count]
	clean_prompt["label"] = prompt_label + clean_progress_suffix
	_enqueue_prompt(clean_prompt)
	return true
	if not game_state.players.has(player_id):
		return false
	var max_count_ui: int = int(profile.get("max_count", 0))
	var min_count_ui: int = int(profile.get("min_count", 0))
	var allowed_zones_ui: Array = profile.get("allowed_zones", []).duplicate()
	var zone_labels_ui := {"defense": "防御", "attack": "攻击", "meditation": "冥想"}
	var options_ui: Array = []
	for zone_variant_ui in allowed_zones_ui:
		var zone_ui := str(zone_variant_ui)
		for die_obj_variant_ui in game_state.players[player_id].dice[zone_ui]:
			var die_obj_ui: Dictionary = Dictionary(die_obj_variant_ui)
			var die_id_ui: int = int(die_obj_ui.get("id", 0))
			if _selection_uses_source_die(chosen_ids, die_id_ui):
				continue
			var tentative_ids_ui: Array = chosen_ids.duplicate(true)
			tentative_ids_ui.append(die_id_ui)
			if not _effect_cost_selection_is_valid(player_id, tentative_ids_ui, profile, false):
				continue
			options_ui.append({
				"id": "effect_cost:%s:%d" % [zone_ui, die_id_ui],
				"label": "选择%s区 %d 点 (ID:%d)" % [str(zone_labels_ui.get(zone_ui, zone_ui)), int(die_obj_ui.get("val", 0)), die_id_ui],
			})
	if bool(profile.get("allow_stored_dice", false)) and _can_use_stored_034_dice(player_id):
		var store_vals_ui: Array = game_state.players[player_id].get("034_store", [])
		for store_index_ui in range(store_vals_ui.size()):
			if _selection_uses_store_index(chosen_ids, store_index_ui):
				continue
			var stored_selection_ui: Dictionary = _make_stored_die_selection(player_id, store_index_ui)
			if stored_selection_ui.is_empty():
				continue
			var tentative_store_ui: Array = chosen_ids.duplicate(true)
			tentative_store_ui.append(stored_selection_ui)
			if not _effect_cost_selection_is_valid(player_id, tentative_store_ui, profile, false):
				continue
			var store_zone_ui := str(stored_selection_ui.get("zone", ""))
			var store_val_ui := int(stored_selection_ui.get("val", 0))
			options_ui.append({
				"id": "effect_cost_store:%d" % store_index_ui,
				"label": "使用存放骰 %d 点（视为%s骰）" % [store_val_ui, str(zone_labels_ui.get(store_zone_ui, store_zone_ui))],
			})
	if bool(profile.get("allow_true_sword", false)) and (max_count_ui <= 0 or chosen_ids.size() < max_count_ui) and _can_begin_true_sword(player_id, chosen_ids):
		options_ui.append({
			"id": "effect_cost_true_sword",
			"label": "启动真实之剑",
		})
	if _effect_cost_selection_is_valid(player_id, chosen_ids, profile, true):
		options_ui.append({
			"id": "effect_cost_finish",
			"label": "确认使用 (%d/%d)" % [chosen_ids.size(), max(min_count_ui, chosen_ids.size()) if max_count_ui <= 0 else max_count_ui],
		})
	if options_ui.is_empty():
		return false
	var effect_id_ui := _enqueue_pending_effect({
		"kind": "effect_die_selection",
		"player_id": player_id,
		"source_card": source_card,
		"prompt_label": prompt_label,
		"selection_profile": profile.duplicate(true),
		"chosen_ids": chosen_ids.duplicate(true),
		"resume_kind": resume_kind,
		"resume_payload": resume_payload.duplicate(true),
	})
	var prompt_ui := RulesReducerRef.build_prompt(
		"effect_die_selection",
		player_id,
		"effect_die_selection",
		source_card,
		options_ui,
		1,
		1,
		false,
		{"effect_id": effect_id_ui}
	)
	var progress_suffix_ui := ""
	if max_count_ui > 1:
		progress_suffix_ui = "（已选 %d/%d）" % [chosen_ids.size(), max_count_ui]
	elif min_count_ui > 0:
		progress_suffix_ui = "（已选 %d/%d）" % [chosen_ids.size(), min_count_ui]
	prompt_ui["label"] = prompt_label + progress_suffix_ui
	_enqueue_prompt(prompt_ui)
	return true
	if not game_state.players.has(player_id):
		return false
	var max_count: int = int(profile.get("max_count", 0))
	var min_count: int = int(profile.get("min_count", 0))
	var allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
	var options: Array = []
	for zone_variant in allowed_zones:
		var zone: String = str(zone_variant)
		for die_obj_variant in game_state.players[player_id].dice[zone]:
			var die_obj: Dictionary = Dictionary(die_obj_variant)
			var die_id: int = int(die_obj.get("id", 0))
			if _selection_uses_source_die(chosen_ids, die_id):
				continue
			var tentative_ids: Array = chosen_ids.duplicate(true)
			tentative_ids.append(die_id)
			if not _effect_cost_selection_is_valid(player_id, tentative_ids, profile, false):
				continue
			options.append({
				"id": "effect_cost:%s:%d" % [zone, die_id],
				"label": "选择%s区 %d 点 (ID:%d)" % [_zone_label_cn(zone), int(die_obj.get("val", 0)), die_id],
			})
	if (max_count <= 0 or chosen_ids.size() < max_count) and _can_begin_true_sword(player_id, chosen_ids):
		options.append({
			"id": "effect_cost_true_sword",
			"label": "启动真实之剑",
		})
	if _effect_cost_selection_is_valid(player_id, chosen_ids, profile, true):
		options.append({
			"id": "effect_cost_finish",
			"label": "确认使用 (%d/%d)" % [chosen_ids.size(), max(min_count, chosen_ids.size()) if max_count <= 0 else max_count],
		})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "effect_die_selection",
		"player_id": player_id,
		"source_card": source_card,
		"prompt_label": prompt_label,
		"selection_profile": profile.duplicate(true),
		"chosen_ids": chosen_ids.duplicate(true),
		"resume_kind": resume_kind,
		"resume_payload": resume_payload.duplicate(true),
	})
	var prompt := RulesReducerRef.build_prompt(
		"effect_die_selection",
		player_id,
		"effect_die_selection",
		source_card,
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	var progress_suffix := ""
	if max_count > 1:
		progress_suffix = "（已选 %d/%d）" % [chosen_ids.size(), max_count]
	elif min_count > 0:
		progress_suffix = "（已选 %d/%d）" % [chosen_ids.size(), min_count]
	prompt["label"] = prompt_label + progress_suffix
	_enqueue_prompt(prompt)
	return true

func _queue_effect_target_selection_prompt(prompt_player_id: int, target_player_id: int, source_card: String, prompt_label: String, profile: Dictionary, resume_kind: String, resume_payload: Dictionary = {}, chosen_ids: Array = []) -> bool:
	if not game_state.players.has(prompt_player_id) or not game_state.players.has(target_player_id):
		return false
	var clean_max_count: int = int(profile.get("max_count", 0))
	var clean_min_count: int = int(profile.get("min_count", 0))
	var clean_allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
	var clean_options: Array = []
	for zone_variant in clean_allowed_zones:
		var zone := str(zone_variant)
		for die_obj_variant in game_state.players[target_player_id].dice[zone]:
			var die_obj: Dictionary = Dictionary(die_obj_variant)
			var die_id: int = int(die_obj.get("id", 0))
			if chosen_ids.has(die_id):
				continue
			var clean_tentative_ids: Array = chosen_ids.duplicate()
			clean_tentative_ids.append(die_id)
			if not _effect_target_selection_is_valid(target_player_id, clean_tentative_ids, profile, false):
				continue
			clean_options.append({
				"id": "effect_target:%s:%d" % [zone, die_id],
				"label": "选择 P%d 的%s区 %d 点 (ID:%d)" % [target_player_id, _zone_label_cn(zone), int(die_obj.get("val", 0)), die_id],
			})
	if _effect_target_selection_is_valid(target_player_id, chosen_ids, profile, true):
		clean_options.append({
			"id": "effect_target_finish",
			"label": "确认目标 (%d/%d)" % [chosen_ids.size(), max(clean_min_count, chosen_ids.size()) if clean_max_count <= 0 else clean_max_count],
		})
	if clean_options.is_empty():
		return false
	var clean_effect_id := _enqueue_pending_effect({
		"kind": "effect_target_selection",
		"player_id": prompt_player_id,
		"target_player_id": target_player_id,
		"source_card": source_card,
		"prompt_label": prompt_label,
		"selection_profile": profile.duplicate(true),
		"chosen_ids": chosen_ids.duplicate(true),
		"resume_kind": resume_kind,
		"resume_payload": resume_payload.duplicate(true),
	})
	var clean_prompt := RulesReducerRef.build_prompt(
		"effect_target_selection",
		prompt_player_id,
		"effect_target_selection",
		source_card,
		clean_options,
		1,
		1,
		false,
		{"effect_id": clean_effect_id}
	)
	var clean_progress_suffix := ""
	if clean_max_count > 1:
		clean_progress_suffix = "（已选 %d/%d）" % [chosen_ids.size(), clean_max_count]
	elif clean_min_count > 0:
		clean_progress_suffix = "（已选 %d/%d）" % [chosen_ids.size(), clean_min_count]
	clean_prompt["label"] = prompt_label + clean_progress_suffix
	_enqueue_prompt(clean_prompt)
	return true
	if not game_state.players.has(prompt_player_id) or not game_state.players.has(target_player_id):
		return false
	var max_count: int = int(profile.get("max_count", 0))
	var min_count: int = int(profile.get("min_count", 0))
	var allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
	var options: Array = []
	for zone_variant in allowed_zones:
		var zone: String = str(zone_variant)
		for die_obj_variant in game_state.players[target_player_id].dice[zone]:
			var die_obj: Dictionary = Dictionary(die_obj_variant)
			var die_id: int = int(die_obj.get("id", 0))
			if chosen_ids.has(die_id):
				continue
			var tentative_ids: Array = chosen_ids.duplicate()
			tentative_ids.append(die_id)
			if not _effect_target_selection_is_valid(target_player_id, tentative_ids, profile, false):
				continue
			options.append({
				"id": "effect_target:%s:%d" % [zone, die_id],
				"label": "选择P%d的%s区 %d 点 (ID:%d)" % [target_player_id, _zone_label_cn(zone), int(die_obj.get("val", 0)), die_id],
			})
	if _effect_target_selection_is_valid(target_player_id, chosen_ids, profile, true):
		options.append({
			"id": "effect_target_finish",
			"label": "确认目标 (%d/%d)" % [chosen_ids.size(), max(min_count, chosen_ids.size()) if max_count <= 0 else max_count],
		})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "effect_target_selection",
		"player_id": prompt_player_id,
		"target_player_id": target_player_id,
		"source_card": source_card,
		"prompt_label": prompt_label,
		"selection_profile": profile.duplicate(true),
		"chosen_ids": chosen_ids.duplicate(true),
		"resume_kind": resume_kind,
		"resume_payload": resume_payload.duplicate(true),
	})
	var prompt := RulesReducerRef.build_prompt(
		"effect_target_selection",
		prompt_player_id,
		"effect_target_selection",
		source_card,
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	var progress_suffix := ""
	if max_count > 1:
		progress_suffix = "（已选 %d/%d）" % [chosen_ids.size(), max_count]
	elif min_count > 0:
		progress_suffix = "（已选 %d/%d）" % [chosen_ids.size(), min_count]
	prompt["label"] = prompt_label + progress_suffix
	_enqueue_prompt(prompt)
	return true

func _resume_effect_with_selected_dice(player_id: int, effect: Dictionary, chosen_ids: Array) -> Array:
	var events: Array = []
	var resume_kind: String = str(effect.get("resume_kind", ""))
	var resume_payload: Dictionary = effect.get("resume_payload", {}).duplicate(true)
	var selected_ids_key: String = str(resume_payload.get("selected_ids_key", "selected_dice_ids"))
	if selected_ids_key == "":
		selected_ids_key = "selected_dice_ids"
	match resume_kind:
		"timing_effect":
			var effect_spec: Dictionary = resume_payload.get("effect_spec", {}).duplicate(true)
			var effect_context: Dictionary = resume_payload.get("context", {}).duplicate(true)
			effect_context["confirmed"] = true
			effect_context[selected_ids_key] = chosen_ids.duplicate(true)
			events.append_array(_resolver().resolve_effect(self, effect_spec, effect_context))
		"startup":
			var startup_context: Dictionary = resume_payload.get("context", {}).duplicate(true)
			startup_context["confirmed"] = true
			startup_context[selected_ids_key] = chosen_ids.duplicate(true)
			events.append_array(_resolver().resolve_startup(
				self,
				int(resume_payload.get("player_id", player_id)),
				str(resume_payload.get("card_id", effect.get("source_card", ""))),
				str(resume_payload.get("side", "")),
				resume_payload.get("consumed_vals", []).duplicate(),
				startup_context
			))
		"charge":
			var charge_context: Dictionary = resume_payload.get("context", {}).duplicate(true)
			charge_context["confirmed"] = true
			charge_context[selected_ids_key] = chosen_ids.duplicate(true)
			events.append_array(_resolver().resolve_charge(
				self,
				int(resume_payload.get("player_id", player_id)),
				str(resume_payload.get("card_id", effect.get("source_card", ""))),
				bool(resume_payload.get("was_active", false)),
				charge_context
			))
		"ultimate":
			var ultimate_context: Dictionary = resume_payload.get("context", {}).duplicate(true)
			ultimate_context["confirmed"] = true
			ultimate_context[selected_ids_key] = chosen_ids.duplicate(true)
			events.append_array(_resolver().resolve_ultimate(
				self,
				int(resume_payload.get("player_id", player_id)),
				str(resume_payload.get("card_id", effect.get("source_card", ""))),
				resume_payload.get("consumed_vals", []).duplicate(),
				ultimate_context
			))
		"dust_rise_action":
			events.append_array(_resume_dust_rise_with_selected_payment(
				int(resume_payload.get("player_id", player_id)),
				resume_payload.duplicate(true),
				chosen_ids.duplicate(true)
			))
		"019_choice_target":
			events.append_array(_resume_019_choice_target_selection(player_id, effect, chosen_ids))
		"023_resonance_discard":
			events.append_array(_resume_023_resonance_discard_selection(player_id, effect, chosen_ids))
		"004_block_cancel":
			var attacker_id: int = int(resume_payload.get("attacker_id", player_id))
			var defender_id: int = int(resume_payload.get("defender_id", 0))
			var removed_attack := false
			var removed_meditation := false
			var removed_entries := _consume_selected_cost_entries(attacker_id, chosen_ids, ["attack", "meditation"])
			for removed_entry_variant in removed_entries:
				var removed_entry: Dictionary = removed_entry_variant
				var cost_zone := str(removed_entry.get("zone", ""))
				if cost_zone == "attack":
					removed_attack = true
				elif cost_zone == "meditation":
					removed_meditation = true
			if removed_attack and removed_meditation:
				var restored_damage: int = int(resume_payload.get("base_damage", 0))
				var pre: Dictionary = _skill_logic().before_receive_attack(attacker_id, defender_id, restored_damage, game_state)
				restored_damage = int(pre.get("damage", restored_damage))
				events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "004_block_cancel_choice", "choice": "cancel_block"}))
				events.append_array(_finalize_attack_resolution(
					attacker_id,
					defender_id,
					resume_payload.get("attack", {}).duplicate(true),
					restored_damage,
					false
				))
				_skill_logic()._deal_true_damage_from(attacker_id, defender_id, 2, game_state)
				check_game_over()
	return events

func _set_current_timing(timing_point: String):
	game_state["current_timing_point"] = timing_point

func _dispatch_timing(timing_point: String, context: Dictionary = {}) -> Array:
	_set_current_timing(timing_point)
	var effects: Array = _resolver().collect_effects(self, timing_point, context)
	var events: Array = []
	for effect_spec in effects:
		events.append_array(_resolver().resolve_effect(self, effect_spec, context))
	return events

func _get_card_data(card_id: String) -> Dictionary:
	_ensure_card_catalog()
	var clean_id := card_id.replace("A", "")
	var data: Dictionary = card_catalog.get_artifact(clean_id)
	if data.is_empty():
		data = card_catalog.get_another_artifact(clean_id)
	return data

func _get_normalized_card(card_id: String) -> Dictionary:
	_ensure_card_catalog()
	return card_catalog.get_card(str(card_id))

func _get_card_stats(card_id: String) -> Dictionary:
	var card := _get_normalized_card(card_id)
	if card.is_empty():
		return {"dist": _default_dice_distribution()}
	return card.get("stats", {}).duplicate(true)

func _default_dice_distribution() -> Dictionary:
	return {
		1: "defense",
		2: "defense",
		3: "attack",
		4: "attack",
		5: "meditation",
		6: "meditation",
	}

func _handle_init_phase():
	if bool(game_state.get("_init_done", false)):
		return
	game_state["_init_done"] = true
	game_state.players[second_player_id]["has_dust_mark"] = true
	for pid in game_state.players.keys():
		var p_state: Dictionary = game_state.players[pid]
		var will := _get_player_will(int(pid))
		var initial_dice: Array = []
		for _i in range(will):
			initial_dice.append(randi() % 6 + 1)
		_assign_dice_to_zones(int(pid), initial_dice)
		p_state["reroll_actions_left"] = will
		_append_history("init_roll", {"player": int(pid), "rolls": initial_dice.duplicate()})
	game_state["opening_reroll_pending"] = [first_player_id, second_player_id]
	current_phase = GamePhase.REROLL

func _handle_supply_phase():
	_set_current_timing(TimingPointRef.SUPPLY_BEFORE)
	var p_state: Dictionary = game_state.players[active_player_id]
	var speed: int = _get_player_speed(active_player_id)
	var will: int = _get_player_will(active_player_id)
	var current_dice_count: int = p_state.dice.defense.size() + p_state.dice.attack.size() + p_state.dice.meditation.size()
	var draw_count: int = min(speed, will - current_dice_count)
	if draw_count > 0:
		var drawn_dice: Array = []
		for _i in range(draw_count):
			drawn_dice.append(randi() % 6 + 1)
		_assign_dice_to_zones(active_player_id, drawn_dice)
		_skill_logic().on_supply_phase(active_player_id, draw_count, game_state)
		_append_history("supply_draw", {"player": active_player_id, "draw_count": draw_count, "rolls": drawn_dice.duplicate()})
	if _get_player_artifact_clean_id(active_player_id, 2) == "029" and str(game_state.players[active_player_id].artifacts[1].get("state", "inactive")) == "left":
		_rebuild_zone_distribution_029(active_player_id)
	_dispatch_timing(TimingPointRef.SUPPLY_AFTER, {
		"player_id": active_player_id,
		"opponent_id": _other_player_id(active_player_id),
		"draw_count": draw_count,
	})

func _assign_dice_to_zones(pid: int, dice_rolls: Array):
	var p_state: Dictionary = game_state.players[pid]
	var dist: Dictionary = p_state.dice_distribution
	var new_dice_list: Array = []
	for roll in dice_rolls:
		var zone := "defense"
		if dist.has(roll):
			zone = dist[roll]
		elif dist.has(str(roll)):
			zone = dist[str(roll)]
		p_state.dice_id_counter += 1
		var die_obj := {"id": p_state.dice_id_counter, "val": int(roll)}
		p_state.dice[zone].append(die_obj)
		new_dice_list.append(die_obj.id)
	p_state["_last_new_dice"] = new_dice_list
	if p_state.has("_last_rerolled_dice"):
		p_state.erase("_last_rerolled_dice")

func _get_player_artifact_clean_id(pid: int, col_idx: int) -> String:
	var p_state: Dictionary = game_state.players[pid]
	if not p_state.has("loadout") or p_state.loadout.size() < col_idx:
		return ""
	return str(p_state.loadout[col_idx - 1])

func _allows_multiple_startups_per_turn(card_id: String, side: String) -> bool:
	match "%s|%s" % [card_id.replace("A", ""), side]:
		_:
			return false

func _is_startup_used_this_turn(player_id: int, artifact_col: int) -> bool:
	if artifact_col < 1 or artifact_col > 2:
		return false
	if not game_state.players.has(player_id):
		return false
	var p_state: Dictionary = game_state.players[player_id]
	var art_state: Dictionary = p_state.artifacts[artifact_col - 1]
	var active_side := str(art_state.get("state", "inactive"))
	if active_side == "inactive":
		return false
	var raw_id := str(p_state.loadout[artifact_col - 1])
	if _allows_multiple_startups_per_turn(raw_id, active_side):
		return false
	return int(art_state.get("startup_used_turn", -1)) == int(turn_count)

func _mark_startup_used_this_turn(player_id: int, artifact_col: int):
	if artifact_col < 1 or artifact_col > 2:
		return
	if not game_state.players.has(player_id):
		return
	var p_state: Dictionary = game_state.players[player_id]
	var art_state: Dictionary = p_state.artifacts[artifact_col - 1]
	var active_side := str(art_state.get("state", "inactive"))
	if active_side == "inactive":
		return
	var raw_id := str(p_state.loadout[artifact_col - 1])
	if _allows_multiple_startups_per_turn(raw_id, active_side):
		return
	art_state["startup_used_turn"] = int(turn_count)

func _get_player_speed(pid: int) -> int:
	var p_state: Dictionary = game_state.players[pid]
	var speed := int(p_state.speed)
	if not bool(game_state.get("disable_continuous_until_turn_end", false)):
		speed += int(_skill_logic().compute_speed_bonus(pid, game_state))
	return speed

func _get_player_will(pid: int) -> int:
	var p_state: Dictionary = game_state.players[pid]
	var will := int(p_state.will)
	if not bool(game_state.get("disable_continuous_until_turn_end", false)):
		will += int(_skill_logic().compute_will_bonus(pid, game_state))
	return will

func _get_player_reroll_actions(pid: int) -> int:
	var p_state: Dictionary = game_state.players[pid]
	var col2_id := _get_player_artifact_clean_id(pid, 2)
	var col2_state := str(p_state.artifacts[1].get("state", "inactive"))
	if col2_id == "002" and col2_state == "left":
		return 2
	return 1

func _get_current_reroll_controller_id() -> int:
	if game_state.has("reroll_override_player_id"):
		return int(game_state.get("reroll_override_player_id", 0))
	return active_player_id

func _get_player_reroll_max_dice(pid: int, opening_mode: bool = false) -> int:
	if opening_mode:
		return -1
	if not game_state.players.has(pid):
		return 0
	return max(_get_player_speed(pid), 0)

func _reroll_die_and_reassign(pid: int, die_id: int) -> bool:
	var p_state: Dictionary = game_state.players[pid]
	var found := false
	var old_type := ""
	var old_index := -1
	for zone in ["defense", "attack", "meditation"]:
		for i in range(p_state.dice[zone].size()):
			if int(p_state.dice[zone][i].id) == die_id:
				found = true
				old_type = zone
				old_index = i
				break
		if found:
			break
	if not found:
		return false
	var new_val := randi() % 6 + 1
	var die_obj := {"id": die_id, "val": new_val}
	p_state.dice[old_type].remove_at(old_index)
	var dist: Dictionary = p_state.dice_distribution
	var new_type := "defense"
	if dist.has(new_val):
		new_type = dist[new_val]
	elif dist.has(str(new_val)):
		new_type = dist[str(new_val)]
	p_state.dice[new_type].append(die_obj)
	return true

func _switch_turns():
	if active_player_id == first_player_id:
		active_player_id = second_player_id
	else:
		active_player_id = first_player_id
	turn_count += 1
	var p_state: Dictionary = game_state.players[active_player_id]
	p_state["_dust_rise_done_this_turn"] = false
	p_state["extra_dust_rise"] = 0
	p_state["free_dust_rise"] = 0
	p_state["dust_mark_manual_end_pending"] = false
	_skill_logic().on_turn_start(active_player_id, game_state)
	_dispatch_timing(TimingPointRef.TURN_START, {"player_id": active_player_id, "opponent_id": _other_player_id(active_player_id)})

func _advance_phase_internal():
	if check_game_over():
		return
	if current_phase == GamePhase.MAIN:
		_skill_logic().on_main_phase_end(active_player_id, game_state)
		_dispatch_timing(TimingPointRef.MAIN_PHASE_END, {"player_id": active_player_id, "opponent_id": _other_player_id(active_player_id)})
		if game_state.has("prompts") and not game_state.prompts.is_empty():
			return
		if game_state.has("attack_hint"):
			game_state.erase("attack_hint")
	if current_phase == GamePhase.REROLL:
		_skill_logic().on_reroll_phase_end(active_player_id, game_state)
		_dispatch_timing(TimingPointRef.REROLL_END, {"player_id": active_player_id, "opponent_id": _other_player_id(active_player_id)})
		if game_state.has("prompts") and not game_state.prompts.is_empty():
			return
		if game_state.has("reroll_override_pending_player_id"):
			var override_player_id := int(game_state.get("reroll_override_pending_player_id", 0))
			game_state.erase("reroll_override_pending_player_id")
			if override_player_id != 0 and game_state.players.has(override_player_id):
				game_state["reroll_override_player_id"] = override_player_id
				game_state.players[override_player_id]["reroll_actions_left"] = _get_player_reroll_actions(override_player_id)
				_append_history("reroll_override_started", {"player_id": override_player_id, "source_player_id": active_player_id})
				return
	var next_phase: int = current_phase + 1
	if next_phase > GamePhase.END:
		if _queue_033_end_turn_prompt(active_player_id):
			return
		_dispatch_timing(TimingPointRef.TURN_END, {"player_id": active_player_id, "opponent_id": _other_player_id(active_player_id)})
		if game_state.has("prompts") and not game_state.prompts.is_empty():
			return
		next_phase = GamePhase.SUPPLY
		_skill_logic().on_end_turn(active_player_id, game_state)
		if game_state.has("disable_continuous_until_turn_end"):
			game_state.erase("disable_continuous_until_turn_end")
		var p_state: Dictionary = game_state.players[active_player_id]
		p_state["001_unblockable"] = false
		p_state["002_dmg_buff"] = 0
		p_state["008_dmg_buff"] = 0
		p_state["016_dmg_buff"] = 0
		p_state["023_dmg_buff"] = 0
		p_state["001_triggers_used"] = 0
		p_state["027_pending_attack_triggers"] = 0
		p_state["force_end_main"] = false
		if _get_player_artifact_clean_id(active_player_id, 3) == "027":
			p_state.artifacts[2]["stored_dice"] = []
		_switch_turns()
	_append_history("phase_changed", {"from": current_phase, "to": next_phase, "active_player_id": active_player_id})
	current_phase = next_phase
	if current_phase == GamePhase.SUPPLY:
		if turn_count > 2:
			_handle_supply_phase()
			current_phase = GamePhase.REROLL
			if game_state.has("attack_hint"):
				game_state.erase("attack_hint")
	if current_phase == GamePhase.REROLL and not game_state.has("opening_reroll_pending"):
		if turn_count > 2:
			var reroll_player_id := _get_current_reroll_controller_id()
			if game_state.players.has(reroll_player_id):
				game_state.players[reroll_player_id]["reroll_actions_left"] = _get_player_reroll_actions(reroll_player_id)
		else:
			current_phase = GamePhase.DUST_RISE
	if current_phase == GamePhase.MAIN:
		_skill_logic().on_main_phase_start(active_player_id, game_state)
		_dispatch_timing(TimingPointRef.MAIN_PHASE_START, {"player_id": active_player_id, "opponent_id": _other_player_id(active_player_id)})

func _insert_attacker_settlement_step():
	if not game_state.has("pending_attacker_settlements"):
		return
	if game_state.pending_attacker_settlements.is_empty():
		game_state.erase("pending_attacker_settlements")
		return
	var step: Dictionary = game_state.pending_attacker_settlements.pop_front()
	if step.get("type", "") == "raincut_move":
		var prompt := RulesReducerRef.build_prompt(
			"raincut_move",
			int(step.get("player", 0)),
			"raincut_move",
			"001",
			[
				{"id": "defense", "label": "移至防御区"},
				{"id": "meditation", "label": "移至冥想区"},
				{"id": "skip", "label": "跳过"},
			],
			0,
			1,
			true,
			{"die_val": int(step.get("die_val", 0))}
		)
		prompt["die_val"] = int(step.get("die_val", 0))
		_enqueue_prompt(prompt)
	_append_history("insert_attacker_settlement", {"step": step.duplicate(true)})
	if game_state.pending_attacker_settlements.is_empty():
		game_state.erase("pending_attacker_settlements")

func check_game_over() -> bool:
	if dust_fall_count >= 10:
		var p1_life := int(game_state.players[first_player_id].life)
		var p2_life := int(game_state.players[second_player_id].life)
		winner_id = 0
		if p1_life > p2_life:
			winner_id = first_player_id
		elif p2_life > p1_life:
			winner_id = second_player_id
		return true
	var p1_dead := int(game_state.players[first_player_id].life) <= 0
	var p2_dead := int(game_state.players[second_player_id].life) <= 0
	if p1_dead and p2_dead:
		winner_id = 0
		return true
	if p1_dead:
		winner_id = second_player_id
		return true
	if p2_dead:
		winner_id = first_player_id
		return true
	winner_id = -1
	return false

func _queue_cancel_damage_prompt(attacker_id: int, defender_id: int, damage: int, current_attack: Dictionary, blocked: bool) -> bool:
	if damage <= 0:
		return false
	var def_state: Dictionary = game_state.players[defender_id]
	var card_id := _get_player_artifact_clean_id(defender_id, 2)
	var side := str(def_state.artifacts[1].get("state", "inactive"))
	if side == "inactive":
		return false
	if card_id != "020" and card_id != "A04":
		return false
	var stacks := int(def_state.artifacts[1].get("stacks", 0))
	if card_id == "020":
		if stacks <= 0:
			return false
		var effect_id_020 := _enqueue_pending_effect({
			"kind": "cancel_damage_choice",
			"resolution_kind": "attack_damage",
			"attacker_id": attacker_id,
			"defender_id": defender_id,
			"damage": damage,
			"blocked": blocked,
			"die_val": int(current_attack.get("die_val", damage)),
			"attack": current_attack.duplicate(true),
		})
		_enqueue_prompt({
			"id": "cancel_damage_choice",
			"player_id": attacker_id,
			"player": attacker_id,
			"kind": "cancel_damage_choice",
			"source_card": card_id,
			"options": [
				{"id": "cancel", "label": "取消本次伤害"},
				{"id": "take", "label": "承受伤害"},
			],
			"min_select": 1,
			"max_select": 1,
			"can_skip": false,
			"context": {
				"effect_id": effect_id_020,
				"damage": damage,
				"stacks": stacks,
				"source_card": card_id,
			},
			"label": "020：是否取消 %d 点伤害，并使防守方层数减少 1？" % damage,
		})
		return true
	if card_id == "A04":
		if stacks < 2:
			return false
		var effect_id_a04 := _enqueue_pending_effect({
			"kind": "cancel_damage_choice",
			"resolution_kind": "attack_damage",
			"attacker_id": attacker_id,
			"defender_id": defender_id,
			"damage": damage,
			"blocked": blocked,
			"die_val": int(current_attack.get("die_val", damage)),
			"attack": current_attack.duplicate(true),
		})
		_enqueue_prompt({
			"id": "cancel_damage_choice",
			"player_id": defender_id,
			"player": defender_id,
			"kind": "cancel_damage_choice",
			"source_card": card_id,
			"options": [
				{"id": "cancel", "label": "取消本次攻击伤害"},
				{"id": "take", "label": "承受伤害"},
			],
			"min_select": 1,
			"max_select": 1,
			"can_skip": false,
			"context": {
				"effect_id": effect_id_a04,
				"damage": damage,
				"stacks": stacks,
				"source_card": card_id,
			},
			"label": "A04：是否取消 %d 点攻击伤害，并使此神器层数减少 1？" % damage,
		})
		return true
	if stacks <= 0:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "cancel_damage_choice",
		"resolution_kind": "attack_damage",
		"attacker_id": attacker_id,
		"defender_id": defender_id,
		"damage": damage,
		"blocked": blocked,
		"die_val": int(current_attack.get("die_val", damage)),
		"attack": current_attack.duplicate(true),
	})
	var prompt := RulesReducerRef.build_prompt(
		"cancel_damage_choice",
		defender_id,
		"cancel_damage_choice",
		card_id,
		[
			{"id": "cancel", "label": "取消本次伤害"},
			{"id": "take", "label": "承受伤害"},
		],
		1,
		1,
		false,
		{
			"effect_id": effect_id,
			"damage": damage,
			"stacks": stacks,
			"source_card": card_id,
		}
	)
	prompt["label"] = "%s：是否消耗 1 层计数取消这次 %d 点伤害？" % [card_id, damage]
	_enqueue_prompt(prompt)
	return true

func _queue_non_attack_cancel_damage_prompt(source_id: int, target_id: int, damage: int, damage_kind: String = "true_damage") -> bool:
	if damage <= 0 or source_id == target_id:
		return false
	if not game_state.players.has(target_id):
		return false
	var target_state: Dictionary = game_state.players[target_id]
	var card_id := _get_player_artifact_clean_id(target_id, 2)
	var side := str(target_state.artifacts[1].get("state", "inactive"))
	if side == "inactive" or card_id != "020":
		return false
	var stacks := int(target_state.artifacts[1].get("stacks", 0))
	if stacks <= 0:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "cancel_damage_choice",
		"resolution_kind": "direct_damage",
		"source_id": source_id,
		"defender_id": target_id,
		"damage": damage,
		"damage_kind": damage_kind,
	})
	_enqueue_prompt({
		"id": "cancel_damage_choice",
		"player_id": source_id,
		"player": source_id,
		"kind": "cancel_damage_choice",
		"source_card": card_id,
		"options": [
			{"id": "cancel", "label": "取消本次伤害"},
			{"id": "take", "label": "承受伤害"},
		],
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {
			"effect_id": effect_id,
			"damage": damage,
			"stacks": stacks,
			"source_card": card_id,
		},
		"label": "020：是否取消这次 %d 点%s，并使防守方层数减少 1？" % [damage, "真实伤害" if damage_kind == "true_damage" else "伤害"],
	})
	return true

func _queue_009_true_damage_prompt(target_id: int, source_id: int, damage: int) -> bool:
	if damage <= 0 or source_id == target_id:
		return false
	if not game_state.players.has(target_id):
		return false
	var p_state: Dictionary = game_state.players[target_id]
	if _get_player_artifact_clean_id(target_id, 3) != "009" or not bool(p_state.artifacts[2].get("active", false)):
		return false
	var options: Array = [{"id": "skip", "label": "不发动"}]
	for die_obj_variant in p_state.dice.defense:
		var die_obj: Dictionary = die_obj_variant
		options.append({
			"id": "009_defense:%d" % int(die_obj.get("id", 0)),
			"label": "消耗防御区 %d 点骰子 (ID:%d) 取消伤害" % [int(die_obj.get("val", 0)), int(die_obj.get("id", 0))],
		})
	if options.size() <= 1:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "009_true_damage_choice",
		"source_id": source_id,
		"target_id": target_id,
		"damage": damage,
	})
	var prompt := RulesReducerRef.build_prompt(
		"009_true_damage_choice",
		target_id,
		"009_true_damage_choice",
		"009",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "孤王[高塔铁幕]：是否消耗 1 枚防御骰，取消这次 %d 点真实伤害？" % damage
	_enqueue_prompt(prompt)
	return true

func _apply_direct_damage_now(source_id: int, target_id: int, damage: int, damage_kind: String = "true_damage") -> Array:
	var events: Array = []
	if damage <= 0 or not game_state.players.has(target_id):
		return events
	game_state.players[target_id]["life"] = int(game_state.players[target_id].get("life", 0)) - damage
	_append_history("direct_damage", {
		"source_id": source_id,
		"target_id": target_id,
		"damage": damage,
		"damage_kind": damage_kind,
	})
	check_game_over()
	events.append(RulesReducerRef.make_event("direct_damage_applied", {
		"source_id": source_id,
		"target_id": target_id,
		"damage": damage,
		"damage_kind": damage_kind,
	}))
	return events

func _queue_or_apply_true_damage_from(source_id: int, target_id: int, amount: int, allow_020: bool = true, allow_009: bool = true) -> Array:
	var events: Array = []
	if amount <= 0:
		return events
	if source_id != target_id and allow_020 and _queue_non_attack_cancel_damage_prompt(source_id, target_id, amount, "true_damage"):
		events.append(RulesReducerRef.make_event("prompt_requested", {
			"kind": "cancel_damage_choice",
			"player_id": source_id,
		}))
		return events
	if source_id != target_id and allow_009:
		events.append_array(_dispatch_timing(TimingPointRef.TRUE_DAMAGE_BEFORE, {
			"player_id": target_id,
			"opponent_id": source_id,
			"source_id": source_id,
			"target_id": target_id,
			"damage": amount,
			"damage_kind": "true_damage",
		}))
		if game_state.has("prompts") and not game_state.prompts.is_empty():
			return events
	events.append_array(_apply_direct_damage_now(source_id, target_id, amount, "true_damage"))
	return events

func _queue_024_die_prompt(player_id: int) -> bool:
	# 024 充能先选“哪一枚骰子”，再进入“移动到哪个区域”的第二段 prompt。
	var options := _collect_all_dice_options("024_die")
	if options.is_empty():
		return false
	var prompt := RulesReducerRef.build_prompt(
		"select_die_then_zone",
		player_id,
		"select_die_then_zone",
		"024",
		options,
		1,
		1,
		false,
		{
			"stage": "choose_die",
		}
	)
	prompt["label"] = "024：选择任意玩家的 1 枚能力骰"
	_enqueue_prompt(prompt)
	return true

func _queue_024_zone_prompt(owner_id: int, target_player_id: int, origin_zone: String, die_id: int, die_val: int):
	var options: Array = []
	for zone in ["defense", "attack", "meditation"]:
		if zone == origin_zone:
			continue
		var zone_label: String = str({"defense": "防御区", "attack": "攻击区", "meditation": "冥想区"}.get(zone, zone))
		options.append({
			"id": "024_zone:%d:%s:%d" % [target_player_id, zone, die_id],
			"label": "移动到%s" % zone_label,
		})
	var prompt := RulesReducerRef.build_prompt(
		"select_die_then_zone",
		owner_id,
		"select_die_then_zone",
		"024",
		options,
		1,
		1,
		false,
		{
			"stage": "choose_zone",
			"target_player_id": target_player_id,
			"origin_zone": origin_zone,
			"die_id": die_id,
			"die_val": die_val,
		}
	)
	prompt["label"] = "024：为点数 %d 的能力骰选择目标区域" % die_val
	_enqueue_prompt(prompt)

func _get_024_region_key(player_id: int, zone: String) -> String:
	return "%d|%s" % [player_id, zone]

func _get_024_rotation_ring(player_id: int) -> Array:
	# 024 必杀的环形顺序固定为：自己防御 -> 自己攻击 -> 自己冥想 -> 对手防御 -> 对手攻击 -> 对手冥想。
	var opponent_id := _other_player_id(player_id)
	return [
		{"player_id": player_id, "zone": "defense"},
		{"player_id": player_id, "zone": "attack"},
		{"player_id": player_id, "zone": "meditation"},
		{"player_id": opponent_id, "zone": "defense"},
		{"player_id": opponent_id, "zone": "attack"},
		{"player_id": opponent_id, "zone": "meditation"},
	]

func _get_024_ultimate_required_by_region(player_id: int) -> Dictionary:
	var required := {}
	for region_variant in _get_024_rotation_ring(player_id):
		var region: Dictionary = Dictionary(region_variant)
		var region_player_id := int(region.get("player_id", 0))
		var region_zone := str(region.get("zone", ""))
		if not game_state.players.has(region_player_id):
			continue
		var count: int = min(3, int(game_state.players[region_player_id].dice[region_zone].size()))
		if count > 0:
			required[_get_024_region_key(region_player_id, region_zone)] = count
	return required

func _get_024_ultimate_total_required(required_by_region: Dictionary) -> int:
	var total := 0
	for count_variant in required_by_region.values():
		total += int(count_variant)
	return total

func _get_024_ultimate_region_counts(chosen_entries: Array) -> Dictionary:
	var region_counts := {}
	for entry_variant in chosen_entries:
		var entry: Dictionary = Dictionary(entry_variant)
		var region_key := _get_024_region_key(int(entry.get("player_id", 0)), str(entry.get("zone", "")))
		region_counts[region_key] = int(region_counts.get(region_key, 0)) + 1
	return region_counts

func _get_024_ultimate_selected_lookup(chosen_entries: Array) -> Dictionary:
	var selected_lookup := {}
	for entry_variant in chosen_entries:
		var entry: Dictionary = Dictionary(entry_variant)
		var entry_key := "%d|%d" % [int(entry.get("player_id", 0)), int(entry.get("die_id", 0))]
		selected_lookup[entry_key] = true
	return selected_lookup

func _is_024_ultimate_selection_valid(player_id: int, chosen_entries: Array, required_by_region: Dictionary, require_complete: bool = true) -> bool:
	var seen := {}
	var region_counts := {}
	for entry_variant in chosen_entries:
		var entry: Dictionary = Dictionary(entry_variant)
		var target_player_id := int(entry.get("player_id", 0))
		var zone := str(entry.get("zone", ""))
		var die_id := int(entry.get("die_id", 0))
		var unique_key := "%d|%d" % [target_player_id, die_id]
		if target_player_id <= 0 or die_id <= 0 or seen.has(unique_key):
			return false
		seen[unique_key] = true
		var region_key := _get_024_region_key(target_player_id, zone)
		var required_count := int(required_by_region.get(region_key, 0))
		if required_count <= 0:
			return false
		var die_entry := _find_die_entry(target_player_id, die_id)
		if die_entry.is_empty() or str(die_entry.get("zone", "")) != zone:
			return false
		region_counts[region_key] = int(region_counts.get(region_key, 0)) + 1
		if int(region_counts.get(region_key, 0)) > required_count:
			return false
	if require_complete:
		for region_key_variant in required_by_region.keys():
			var region_key: String = str(region_key_variant)
			if int(region_counts.get(region_key, 0)) != int(required_by_region.get(region_key, 0)):
				return false
	return true

func _format_024_remaining_summary(player_id: int, required_by_region: Dictionary, chosen_entries: Array) -> String:
	var region_counts := _get_024_ultimate_region_counts(chosen_entries)
	var parts: Array = []
	for region_variant in _get_024_rotation_ring(player_id):
		var region: Dictionary = Dictionary(region_variant)
		var region_player_id := int(region.get("player_id", 0))
		var region_zone := str(region.get("zone", ""))
		var region_key := _get_024_region_key(region_player_id, region_zone)
		var required_count := int(required_by_region.get(region_key, 0))
		if required_count <= 0:
			continue
		var remaining := required_count - int(region_counts.get(region_key, 0))
		parts.append("P%d%s%d" % [region_player_id, _zone_label_cn(region_zone), remaining])
	if parts.is_empty():
		return ""
	return "；剩余：" + " / ".join(parts)

func _collect_024_ultimate_candidates(player_id: int, direction: String, chosen_entries: Array, required_by_region: Dictionary) -> Array:
	var candidates: Array = []
	var selected_lookup := _get_024_ultimate_selected_lookup(chosen_entries)
	var region_counts := _get_024_ultimate_region_counts(chosen_entries)
	var ring := _get_024_rotation_ring(player_id)
	for i in range(ring.size()):
		var region: Dictionary = Dictionary(ring[i])
		var region_player_id := int(region.get("player_id", 0))
		var region_zone := str(region.get("zone", ""))
		var region_key := _get_024_region_key(region_player_id, region_zone)
		var required_count := int(required_by_region.get(region_key, 0))
		if required_count <= 0 or int(region_counts.get(region_key, 0)) >= required_count:
			continue
		var destination_index := (i + 1) % ring.size()
		if direction != "clockwise":
			destination_index = (i - 1 + ring.size()) % ring.size()
		var destination: Dictionary = Dictionary(ring[destination_index])
		for die_obj_variant in game_state.players[region_player_id].dice[region_zone]:
			var die_obj: Dictionary = Dictionary(die_obj_variant)
			var die_id := int(die_obj.get("id", 0))
			var unique_key := "%d|%d" % [region_player_id, die_id]
			if selected_lookup.has(unique_key):
				continue
			candidates.append({
				"player_id": region_player_id,
				"zone": region_zone,
				"die_id": die_id,
				"val": int(die_obj.get("val", 0)),
				"target_player_id": int(destination.get("player_id", 0)),
				"target_zone": str(destination.get("zone", "")),
			})
	return candidates

func _queue_024_ultimate_direction_prompt(player_id: int, required_by_region: Dictionary = {}, chosen_entries: Array = []) -> bool:
	# 非法输入或中断后会重新进入这个 prompt，所以这里允许带着已有上下文重建选择状态。
	var effective_required_by_region: Dictionary = required_by_region.duplicate(true)
	if effective_required_by_region.is_empty():
		effective_required_by_region = _get_024_ultimate_required_by_region(player_id)
	var effect_id := _enqueue_pending_effect({
		"kind": "024_ultimate_rotation",
		"player_id": player_id,
		"required_by_region": effective_required_by_region,
		"chosen_entries": chosen_entries.duplicate(true),
	})
	var prompt := RulesReducerRef.build_prompt(
		"024_ultimate_direction",
		player_id,
		"024_ultimate_direction",
		"024",
		[
			{"id": "024_dir:clockwise", "label": "顺时针"},
			{"id": "024_dir:counterclockwise", "label": "逆时针"},
		],
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "%s[凶弹业舞]：选择移动方向" % _get_card_display_name("024")
	_enqueue_prompt(prompt)
	return true

func _queue_024_ultimate_selection_prompt(player_id: int, direction: String, required_by_region: Dictionary, chosen_entries: Array = []) -> bool:
	var candidates := _collect_024_ultimate_candidates(player_id, direction, chosen_entries, required_by_region)
	if candidates.is_empty():
		return false
	var options: Array = []
	for candidate_variant in candidates:
		var candidate: Dictionary = Dictionary(candidate_variant)
		options.append({
			"id": "024_ult_pick:%d:%s:%d" % [
				int(candidate.get("player_id", 0)),
				str(candidate.get("zone", "")),
				int(candidate.get("die_id", 0)),
			],
			"label": "选择 P%d %s区 %d 点 (ID:%d) -> P%d %s区" % [
				int(candidate.get("player_id", 0)),
				_zone_label_cn(str(candidate.get("zone", ""))),
				int(candidate.get("val", 0)),
				int(candidate.get("die_id", 0)),
				int(candidate.get("target_player_id", 0)),
				_zone_label_cn(str(candidate.get("target_zone", ""))),
			],
		})
	var effect_id := _enqueue_pending_effect({
		"kind": "024_ultimate_rotation",
		"player_id": player_id,
		"direction": direction,
		"required_by_region": required_by_region.duplicate(true),
		"chosen_entries": chosen_entries.duplicate(true),
	})
	var prompt := RulesReducerRef.build_prompt(
		"024_ultimate_selection",
		player_id,
		"024_ultimate_selection",
		"024",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	var direction_label := "顺时针"
	if direction != "clockwise":
		direction_label = "逆时针"
	prompt["label"] = "%s[凶弹业舞]：按%s选择所有要移动的能力骰（已选 %d/%d）%s" % [
		_get_card_display_name("024"),
		direction_label,
		chosen_entries.size(),
		_get_024_ultimate_total_required(required_by_region),
		_format_024_remaining_summary(player_id, required_by_region, chosen_entries),
	]
	_enqueue_prompt(prompt)
	return true

func _finalize_024_ultimate_rotation(player_id: int, direction: String, chosen_entries: Array) -> Array:
	var events: Array = []
	var ring := _get_024_rotation_ring(player_id)
	var selected_by_region := {}
	for entry_variant in chosen_entries:
		var entry: Dictionary = Dictionary(entry_variant)
		var region_key := _get_024_region_key(int(entry.get("player_id", 0)), str(entry.get("zone", "")))
		if not selected_by_region.has(region_key):
			selected_by_region[region_key] = {}
		selected_by_region[region_key][int(entry.get("die_id", 0))] = true
	var moved_groups: Array = []
	for region_variant in ring:
		var region: Dictionary = Dictionary(region_variant)
		var region_player_id := int(region.get("player_id", 0))
		var region_zone := str(region.get("zone", ""))
		var region_key := _get_024_region_key(region_player_id, region_zone)
		var selected_lookup: Dictionary = Dictionary(selected_by_region.get(region_key, {}))
		var moved: Array = []
		var remaining: Array = []
		for die_obj_variant in game_state.players[region_player_id].dice[region_zone]:
			var die_obj: Dictionary = Dictionary(die_obj_variant).duplicate(true)
			if selected_lookup.has(int(die_obj.get("id", 0))):
				moved.append(die_obj)
			else:
				remaining.append(die_obj)
		game_state.players[region_player_id].dice[region_zone] = remaining
		moved_groups.append({
			"from": region.duplicate(true),
			"dice": moved,
		})
	var arrivals := {}
	# 先整体摘出被选中的骰子，再统一投递到目标区域，避免“边移动边读取”污染后续区域的选择结果。
	for pid_variant in game_state.players.keys():
		arrivals[int(pid_variant)] = []
	for i in range(moved_groups.size()):
		var destination_index := (i + 1) % moved_groups.size()
		if direction != "clockwise":
			destination_index = (i - 1 + moved_groups.size()) % moved_groups.size()
		var destination: Dictionary = Dictionary(ring[destination_index])
		var destination_player_id := int(destination.get("player_id", 0))
		var destination_zone := str(destination.get("zone", ""))
		for die_obj_variant in moved_groups[i].get("dice", []):
			var die_obj: Dictionary = Dictionary(die_obj_variant).duplicate(true)
			game_state.players[destination_player_id].dice[destination_zone].append(die_obj)
			arrivals[destination_player_id].append(int(die_obj.get("id", 0)))
	for pid_variant in game_state.players.keys():
		var pid := int(pid_variant)
		game_state.players[pid]["_last_new_dice"] = arrivals.get(pid, []).duplicate()
	_append_history("024_ultimate_rotation", {
		"player_id": player_id,
		"direction": direction,
		"selected_entries": chosen_entries.duplicate(true),
	})
	events.append(RulesReducerRef.make_event("prompt_resolved", {
		"kind": "024_ultimate_selection",
		"direction": direction,
		"moved_count": chosen_entries.size(),
	}))
	return events

func _queue_artifact_side_choice_prompt(player_id: int, col_idx: int, effect_id: String, source_card: String):
	var options := [
		{"id": "left", "label": "激活左式"},
		{"id": "right", "label": "激活右式"},
	]
	var prompt := RulesReducerRef.build_prompt(
		"artifact_side_choice",
		player_id,
		"artifact_side_choice",
		source_card,
		options,
		1,
		1,
		false,
		{
			"effect_id": effect_id,
			"col_idx": col_idx,
		}
	)
	prompt["label"] = "%s：选择要激活的能力面" % source_card
	_enqueue_prompt(prompt)

func _queue_artifact_side_choice_prompt_for_dust_mark(player_id: int, col_idx: int, effect_id: String, source_card: String):
	if not game_state.players.has(player_id):
		return
	var p_state: Dictionary = game_state.players[player_id]
	if p_state.artifacts.size() < col_idx:
		return
	var current_state := str(p_state.artifacts[col_idx - 1].get("state", "inactive"))
	var options: Array = []
	match current_state:
		"inactive":
			options = [
				{"id": "left", "label": "激活左式"},
				{"id": "right", "label": "激活右式"},
			]
		"left":
			options = [
				{"id": "right", "label": "切换到右式"},
			]
		"right":
			options = [
				{"id": "left", "label": "切换到左式"},
			]
	if options.is_empty():
		return
	var prompt := RulesReducerRef.build_prompt(
		"artifact_side_choice",
		player_id,
		"artifact_side_choice",
		source_card,
		options,
		1,
		1,
		false,
		{
			"effect_id": effect_id,
			"col_idx": col_idx,
		}
	)
	prompt["label"] = "尘印：选择第 %d 列要激活或切换到的能力面" % col_idx
	_enqueue_prompt(prompt)

func _can_free_charge_ultimate_in_dust_rise(player_id: int) -> bool:
	if not game_state.players.has(player_id):
		return false
	var p_state: Dictionary = game_state.players[player_id]
	if bool(p_state.get("ultimate_used", false)):
		return false
	if p_state.artifacts.size() < 3:
		return false
	var art_state: Dictionary = p_state.artifacts[2]
	var c3_id := _get_player_artifact_clean_id(player_id, 3)
	var was_active := bool(art_state.get("active", false))
	if was_active and c3_id != "021":
		return false
	if c3_id == "021" and was_active and int(art_state.get("stacks", 0)) >= 5:
		return false
	return true

func _queue_dust_mark_artifact_prompt(player_id: int) -> bool:
	if not game_state.players.has(player_id):
		return false
	var p_state: Dictionary = game_state.players[player_id]
	var options: Array = []
	for col_idx in [1, 2]:
		var card_id := _get_player_artifact_clean_id(player_id, col_idx)
		if card_id == "":
			continue
		var art_state: Dictionary = p_state.artifacts[col_idx - 1]
		var side_state := str(art_state.get("state", "inactive"))
		var suffix := "（选择左/右式）" if side_state == "inactive" else "（切换激活区域）"
		options.append({
			"id": "dust_mark_col:%d" % col_idx,
			"label": "第 %d 列 %s%s" % [col_idx, _get_card_display_name(card_id), suffix],
		})
	if _can_free_charge_ultimate_in_dust_rise(player_id):
		var c3_id := _get_player_artifact_clean_id(player_id, 3)
		options.append({
			"id": "dust_mark_col:3",
			"label": "第 3 列 %s（必杀充能）" % _get_card_display_name(c3_id),
		})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "dust_mark_artifact_choice",
		"player_id": player_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"dust_mark_artifact_choice",
		player_id,
		"dust_mark_artifact_choice",
		"尘印",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "尘印：选择本次免费尘起行动的目标神器"
	_enqueue_prompt(prompt)
	return true

func _queue_stored_die_choice_prompt(player_id: int, artifact_col: int, effect_id: String, source_card: String, store_vals: Array):
	var options: Array = []
	for i in range(store_vals.size()):
		options.append({
			"id": "stored_die:%d" % i,
			"label": "存骰 %d" % int(store_vals[i]),
		})
	var prompt := RulesReducerRef.build_prompt(
		"stored_die_choice",
		player_id,
		"stored_die_choice",
		source_card,
		options,
		1,
		1,
		false,
		{
			"effect_id": effect_id,
			"artifact_col": artifact_col,
		}
	)
	prompt["label"] = "%s：选择要消耗的存骰" % source_card
	_enqueue_prompt(prompt)

func _queue_034_cancel_prompt_cn(player_id: int, source_card: String, trigger_kind: String, trigger_value: int, resume_payload: Dictionary) -> bool:
	if not game_state.players.has(player_id):
		return false
	var store_vals: Array = game_state.players[player_id].get("034_store", [])
	var options: Array = [{"id": "skip", "label": "不发动"}]
	for i in range(store_vals.size()):
		if int(store_vals[i]) != trigger_value:
			continue
		options.append({
			"id": "034_cancel_store:%d" % i,
			"label": "移除存骰 %d，取消当前%s" % [trigger_value, "攻击" if trigger_kind == "attack" else "防御"],
		})
	if options.size() <= 1:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "034_cancel_choice",
		"player_id": player_id,
		"source_card": source_card,
		"trigger_kind": trigger_kind,
		"trigger_value": trigger_value,
		"resume_payload": resume_payload.duplicate(true),
	})
	var prompt := RulesReducerRef.build_prompt(
		"034_cancel_choice",
		player_id,
		"034_cancel_choice",
		source_card,
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	var target_label := "攻击骰" if trigger_kind == "attack" else "防御骰"
	prompt["label"] = "%s[不动菩提]：是否移除 1 枚同为 %d 点的存骰，取消当前%s效果？" % [_get_card_display_name(source_card), trigger_value, target_label]
	_enqueue_prompt(prompt)
	return true

func _queue_034_store_setup_prompt(player_id: int, card_id: String, side: String, chosen_values: Array = []) -> bool:
	if not game_state.players.has(player_id):
		return false
	var spec: Dictionary = _get_034_store_setup_spec(card_id, side)
	if spec.is_empty():
		return false
	if chosen_values.is_empty():
		_set_034_store_values(player_id, [])
	var chosen_lookup := {}
	for value_variant in chosen_values:
		chosen_lookup[int(value_variant)] = true
	var options: Array = []
	for die_val in range(1, 7):
		if bool(spec.get("distinct", false)) and chosen_lookup.has(die_val):
			continue
		options.append({
			"id": "034_store_value:%d" % die_val,
			"label": "存入 %d 点" % die_val,
		})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "034_store_setup",
		"player_id": player_id,
		"card_id": card_id,
		"side": side,
		"chosen_values": chosen_values.duplicate(),
	})
	var prompt := RulesReducerRef.build_prompt(
		"034_store_setup",
		player_id,
		"034_store_setup",
		card_id,
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	var target_count: int = int(spec.get("count", 0))
	var remaining: int = max(target_count - chosen_values.size(), 0)
	var chosen_parts: Array = []
	for value_variant in chosen_values:
		chosen_parts.append(str(int(value_variant)))
	var chosen_suffix := ""
	if not chosen_parts.is_empty():
		chosen_suffix = "；已选：" + "、".join(chosen_parts)
	prompt["label"] = "%s[%s]：请选择要存入的点数（还需 %d 个）%s" % [
		_get_card_display_name(card_id),
		str(spec.get("skill_name", "")),
		remaining,
		chosen_suffix,
	]
	_enqueue_prompt(prompt)
	return true

func _queue_005_shadow_drop_prompt(player_id: int, effect_id: String, die_id: int, current_val: int):
	var options: Array = []
	for drop in range(1, current_val):
		options.append({
			"id": "005_drop:%d" % drop,
			"label": "降低 %d 点，并视为以 %d 点发起虚拟攻击" % [drop, drop],
		})
	var prompt := RulesReducerRef.build_prompt(
		"005_shadow_strike",
		player_id,
		"005_shadow_strike",
		"005",
		options,
		1,
		1,
		false,
		{
			"effect_id": effect_id,
			"stage": "choose_drop",
			"die_id": die_id,
			"current_val": current_val,
		}
	)
	prompt["label"] = "影掠：选择要降低的点数。"
	_enqueue_prompt(prompt)

func _queue_018_reroll_prompt(player_id: int, max_select: int, chosen_ids: Array = []):
	var options: Array = []
	var chosen_lookup := {}
	for die_id in chosen_ids:
		chosen_lookup[int(die_id)] = true
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[player_id].dice[zone]:
			var die_id := int(die_obj.get("id", 0))
			if chosen_lookup.has(die_id):
				continue
			options.append({
				"id": "018_pick:%d" % die_id,
				"label": "重掷 %s 区 %d (ID:%d)" % [zone, int(die_obj.get("val", 0)), die_id],
			})
	options.append({
		"id": "018_finish",
		"label": "完成选择 (%d/%d)" % [chosen_ids.size(), max_select],
	})
	var prompt := RulesReducerRef.build_prompt(
		"reroll_selection",
		player_id,
		"reroll_selection",
		"018",
		options,
		0,
		1,
		true,
		{
			"max_select": max_select,
			"chosen_ids": chosen_ids.duplicate(),
		}
	)
	prompt["label"] = "018：选择最多 %d 枚能力骰进行重掷" % max_select
	_enqueue_prompt(prompt)

func _start_018_forced_ultimate(player_id: int) -> Array:
	var events: Array = []
	var p_state: Dictionary = game_state.players[player_id]
	if bool(p_state.get("ultimate_used", false)):
		return events
	var art_state: Dictionary = p_state.artifacts[2]
	var reroll_count := int(art_state.get("stacks", 0))
	art_state["active"] = false
	art_state["charge"] = 0
	p_state["ultimate_used"] = true
	var new_ids: Array = []
	for _i in range(reroll_count):
		var val := randi() % 6 + 1
		var die_obj: Dictionary = _skill_logic()._new_die(p_state, val)
		_skill_logic()._reassign_zone_by_value(p_state, die_obj)
		new_ids.append(int(die_obj.get("id", 0)))
	p_state["_last_new_dice"] = new_ids
	_queue_018_reroll_prompt(player_id, reroll_count, [])
	_append_history("018_forced_ultimate", {"player": player_id, "reroll_count": reroll_count})
	events.append(RulesReducerRef.make_event("018_forced_ultimate", {"player_id": player_id, "reroll_count": reroll_count}))
	return events

func _get_036_missing_values() -> Array:
	var seen := {}
	for pid_variant in game_state.players.keys():
		var pid := int(pid_variant)
		var p_state: Dictionary = game_state.players[pid]
		for zone in ["defense", "attack", "meditation"]:
			for die_obj in p_state.dice[zone]:
				seen[int(die_obj.get("val", 0))] = true
	var missing: Array = []
	for required in [1, 2, 3, 4, 5, 6]:
		if not seen.has(required):
			missing.append(required)
	return missing

func _can_start_036_ultimate() -> bool:
	return _get_036_missing_values().is_empty()

func _collect_036_keep_candidates(current_value: int, chosen_ids: Dictionary = {}) -> Array:
	var chosen_lookup := {}
	for key_variant in chosen_ids.keys():
		var key := int(key_variant)
		var chosen_entry: Dictionary = chosen_ids.get(key, {})
		chosen_lookup[int(chosen_entry.get("id", 0))] = true
	var candidates: Array = []
	for pid_variant in game_state.players.keys():
		var pid := int(pid_variant)
		var p_state: Dictionary = game_state.players[pid]
		for zone in ["defense", "attack", "meditation"]:
			for die_obj in p_state.dice[zone]:
				var die_id := int(die_obj.get("id", 0))
				if chosen_lookup.has(die_id):
					continue
				if int(die_obj.get("val", 0)) != current_value:
					continue
				candidates.append({
					"player_id": pid,
					"zone": zone,
					"id": die_id,
					"val": current_value,
				})
	return candidates

func _is_036_keep_choice_valid(current_value: int, die_id: int, chosen_ids: Dictionary = {}) -> bool:
	for candidate in _collect_036_keep_candidates(current_value, chosen_ids):
		if int(candidate.get("id", 0)) == die_id:
			return true
	return false

func _queue_036_keep_prompt(player_id: int, current_value: int = 1, chosen_ids: Dictionary = {}) -> bool:
	var candidates := _collect_036_keep_candidates(current_value, chosen_ids)
	if candidates.is_empty():
		return false
	var options: Array = []
	for candidate in candidates:
		options.append({
			"id": "036_keep:%d:%s:%d" % [int(candidate.get("player_id", 0)), str(candidate.get("zone", "")), int(candidate.get("id", 0))],
			"label": "保留 P%d %s区 %d 点骰子 (ID:%d)" % [
				int(candidate.get("player_id", 0)),
				_zone_label_cn(str(candidate.get("zone", ""))),
				int(candidate.get("val", 0)),
				int(candidate.get("id", 0)),
			],
		})
	var prompt := RulesReducerRef.build_prompt(
		"036_keep_choice",
		player_id,
		"036_keep_choice",
		"036",
		options,
		1,
		1,
		false,
		{
			"current_value": current_value,
			"chosen_ids": chosen_ids.duplicate(true),
		}
	)
	prompt["label"] = "无相[万象俱灭]：选择要保留的 %d 点能力骰" % current_value
	_enqueue_prompt(prompt)
	return true

func _queue_012_ultimate_die_prompt(player_id: int, moved_count: int = 0) -> bool:
	if not game_state.players.has(player_id):
		return false
	var options: Array = []
	for die_obj_variant in game_state.players[player_id].dice.meditation:
		var die_obj: Dictionary = Dictionary(die_obj_variant)
		options.append({
			"id": "012_die:%d" % int(die_obj.get("id", 0)),
			"label": "选择冥想区 %d 点 (ID:%d)" % [int(die_obj.get("val", 0)), int(die_obj.get("id", 0))],
		})
	options.append({
		"id": "012_finish",
		"label": "结束选择",
	})
	var prompt := RulesReducerRef.build_prompt(
		"012_ultimate_move",
		player_id,
		"012_ultimate_move",
		"012",
		options,
		1,
		1,
		false,
		{
			"stage": "choose_die",
			"moved_count": moved_count,
		}
	)
	prompt["label"] = "魔女[梦醒时分]：选择最多 3 枚冥想骰并逐枚决定去向（已移动 %d/3）" % moved_count
	_enqueue_prompt(prompt)
	return true

func _queue_012_ultimate_zone_prompt(player_id: int, die_id: int, moved_count: int) -> bool:
	var entry: Dictionary = _find_die_entry(player_id, die_id)
	if entry.is_empty() or str(entry.get("zone", "")) != "meditation":
		return false
	var die_val: int = int(entry.get("die", {}).get("val", 0))
	var prompt := RulesReducerRef.build_prompt(
		"012_ultimate_move",
		player_id,
		"012_ultimate_move",
		"012",
		[
			{"id": "012_zone:defense:%d" % die_id, "label": "移动到防御区"},
			{"id": "012_zone:attack:%d" % die_id, "label": "移动到攻击区"},
		],
		1,
		1,
		false,
		{
			"stage": "choose_zone",
			"die_id": die_id,
			"moved_count": moved_count,
			"die_val": die_val,
		}
	)
	prompt["label"] = "魔女[梦醒时分]：为 %d 点冥想骰选择目标区域" % die_val
	_enqueue_prompt(prompt)
	return true

func _queue_023_fear_response_prompt(owner_id: int, owner_die_value: int) -> bool:
	var opponent_id := _other_player_id(owner_id)
	var options: Array = _collect_player_dice_options(opponent_id, "023_fear_die", 1)
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "023_fear_response",
		"owner_id": owner_id,
		"opponent_id": opponent_id,
		"owner_die_value": owner_die_value,
	})
	var prompt := RulesReducerRef.build_prompt(
		"023_fear_response",
		opponent_id,
		"023_fear_response",
		"023",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "蛇蝎[畏惧]：请选择 1 枚能力骰与对方比较"
	_enqueue_prompt(prompt)
	return true

func _queue_023_resonance_die_prompt(player_id: int) -> bool:
	var options: Array = _collect_player_dice_options(player_id, "023_resonance_die", 1)
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "023_resonance_die",
		"player_id": player_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"023_resonance_die",
		player_id,
		"023_resonance_die",
		"023",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "蛇蝎[共振]：选择 1 枚自己的能力骰重掷"
	_enqueue_prompt(prompt)
	return true

func _queue_023_resonance_choice_prompt(player_id: int, target_zone: String) -> bool:
	var effect_id := _enqueue_pending_effect({
		"kind": "023_resonance_choice",
		"player_id": player_id,
		"target_zone": target_zone,
	})
	var zone_text := _zone_label(target_zone)
	var prompt := RulesReducerRef.build_prompt(
		"023_resonance_choice",
		player_id,
		"023_resonance_choice",
		"023",
		[
			{"id": "gain", "label": "双方各获得 2 个%s骰" % zone_text},
			{"id": "discard", "label": "双方各弃置 2 个%s骰" % zone_text},
		],
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "蛇蝎[共振]：选择%s区的共振效果" % zone_text
	_enqueue_prompt(prompt)
	return true

func _queue_023_resonance_discard_prompt(prompt_player_id: int, source_player_id: int, target_zone: String, required_count: int, stage: String, owner_removed: Array = []) -> bool:
	if required_count <= 0:
		return false
	var profile := {
		"allowed_zones": [target_zone],
		"min_count": required_count,
		"max_count": required_count,
		"exact_by_zone": {target_zone: required_count},
		"max_by_zone": {target_zone: required_count},
		"auto_finish_on_max": true,
	}
	return _queue_effect_cost_selection_prompt(
		prompt_player_id,
		"023",
		"蛇蝎[共振]：选择要弃置的%s区 %d 枚能力骰" % [_zone_label_cn(target_zone), required_count],
		profile,
		"023_resonance_discard",
		{
			"source_player_id": source_player_id,
			"owner_id": source_player_id,
			"opponent_id": _other_player_id(source_player_id),
			"target_zone": target_zone,
			"stage": stage,
			"owner_removed": owner_removed.duplicate(true),
		}
	)

func _finalize_023_resonance_discard(source_player_id: int, target_zone: String, owner_removed: Array, opponent_removed: Array) -> Array:
	return [RulesReducerRef.make_event("prompt_resolved", {
		"kind": "023_resonance_choice",
		"choice": "discard",
		"player_id": source_player_id,
		"zone": target_zone,
		"owner_removed": owner_removed.size(),
		"opponent_removed": opponent_removed.size(),
	})]

func _resume_023_resonance_discard_selection(prompt_player_id: int, effect: Dictionary, chosen_ids: Array) -> Array:
	var events: Array = []
	var resume_payload: Dictionary = effect.get("resume_payload", {}).duplicate(true)
	var source_player_id: int = int(resume_payload.get("source_player_id", 0))
	var opponent_id: int = int(resume_payload.get("opponent_id", _other_player_id(source_player_id)))
	var target_zone: String = str(resume_payload.get("target_zone", "defense"))
	var stage: String = str(resume_payload.get("stage", "owner"))
	var removed_now: Array = _remove_selected_dice_by_ids(prompt_player_id, chosen_ids, [target_zone])
	if stage == "owner":
		var owner_removed: Array = removed_now
		var opponent_required: int = 0
		if game_state.players.has(opponent_id):
			opponent_required = min(2, game_state.players[opponent_id].dice[target_zone].size())
		if opponent_required > 0 and _queue_023_resonance_discard_prompt(opponent_id, source_player_id, target_zone, opponent_required, "opponent", owner_removed):
			events.append({
				"type": "prompt_requested",
				"payload": {"kind": "effect_die_selection", "player_id": opponent_id}
			})
		else:
			events.append_array(_finalize_023_resonance_discard(source_player_id, target_zone, owner_removed, []))
	else:
		var prior_owner_removed: Array = resume_payload.get("owner_removed", []).duplicate(true)
		events.append_array(_finalize_023_resonance_discard(source_player_id, target_zone, prior_owner_removed, removed_now))
	return events

func _queue_026_reroll_end_prompt(owner_id: int) -> bool:
	var owner_state: Dictionary = game_state.players[owner_id]
	if int(owner_state.get("026_reroll_prompt_turn", -1)) == int(turn_count):
		return false
	var opponent_id := _other_player_id(owner_id)
	var chooser_id := opponent_id
	if int(owner_state.get("life", 0)) < int(game_state.players[opponent_id].get("life", 0)):
		chooser_id = owner_id
	var options: Array = _collect_player_dice_options(owner_id, "026_discard_die", 1)
	if options.is_empty():
		owner_state["026_reroll_prompt_turn"] = int(turn_count)
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "026_reroll_end",
		"owner_id": owner_id,
		"chooser_id": chooser_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"026_reroll_end",
		chooser_id,
		"026_reroll_end",
		"026",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "哀歌[陷阵]：选择 P%d 的 1 枚能力骰弃置" % owner_id
	owner_state["026_reroll_prompt_turn"] = int(turn_count)
	_enqueue_prompt(prompt)
	return true

func _queue_026_pressure_prompt(player_id: int) -> bool:
	var options: Array = _collect_all_dice_options("026_pressure_die")
	if options.is_empty():
		return false
	options.push_front({"id": "skip", "label": "不发动"})
	var effect_id := _enqueue_pending_effect({
		"kind": "026_pressure",
		"player_id": player_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"026_pressure",
		player_id,
		"026_pressure",
		"026",
		options,
		0,
		1,
		true,
		{"effect_id": effect_id}
	)
	prompt["label"] = "哀歌[威压]：是否将任意玩家 1 枚能力骰点数改为 4？"
	_enqueue_prompt(prompt)
	return true

func _queue_029_intervention_prompt(player_id: int, chosen_ids: Array = []) -> bool:
	var p_state: Dictionary = game_state.players[player_id]
	var chosen_lookup := {}
	for die_id in chosen_ids:
		chosen_lookup[int(die_id)] = true
	var options: Array = [{"id": "029_finish", "label": "完成并回复 3 点生命"}]
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in p_state.dice[zone]:
			var die_id := int(die_obj.get("id", 0))
			if chosen_lookup.has(die_id):
				continue
			options.append({
				"id": "029_die:%s:%d" % [zone, die_id],
				"label": "%s区 %d (ID:%d)" % [_zone_label(zone), int(die_obj.get("val", 0)), die_id],
			})
	var effect_id := _enqueue_pending_effect({
		"kind": "029_intervention",
		"player_id": player_id,
		"chosen_ids": chosen_ids.duplicate(true),
	})
	var prompt := RulesReducerRef.build_prompt(
		"029_intervention",
		player_id,
		"029_intervention",
		"029",
		options,
		0,
		1,
		true,
		{"effect_id": effect_id, "stage": "choose_die"}
	)
	prompt["label"] = "真言[神圣干涉]：选择最多 3 枚自己的能力骰改点"
	_enqueue_prompt(prompt)
	return true

func _queue_029_value_prompt(player_id: int, die_id: int, chosen_ids: Array) -> bool:
	var options: Array = []
	for value in range(1, 7):
		options.append({"id": "029_value:%d" % value, "label": "改为 %d 点" % value})
	var effect_id := _enqueue_pending_effect({
		"kind": "029_intervention_value",
		"player_id": player_id,
		"die_id": die_id,
		"chosen_ids": chosen_ids.duplicate(),
	})
	var prompt := RulesReducerRef.build_prompt(
		"029_intervention",
		player_id,
		"029_intervention",
		"029",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id, "stage": "choose_value", "die_id": die_id}
	)
	prompt["label"] = "真言[神圣干涉]：为 ID:%d 选择新点数" % die_id
	_enqueue_prompt(prompt)
	return true

func _get_014_activation_targets(player_id: int, side: String, chosen_ids: Array = []) -> Array:
	var target_player_id := player_id if side == "right" else _other_player_id(player_id)
	var target_value := 1 if side == "right" else 6
	var targets: Array = []
	var chosen_lookup := {}
	for die_id in chosen_ids:
		chosen_lookup[int(die_id)] = true
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[target_player_id].dice[zone]:
			var die_id := int(die_obj.get("id", 0))
			if chosen_lookup.has(die_id):
				continue
			if int(die_obj.get("val", 0)) != target_value:
				continue
			targets.append({
				"player_id": target_player_id,
				"zone": zone,
				"die_id": die_id,
				"value": int(die_obj.get("val", 0)),
			})
	return targets

func _is_014_activation_target(player_id: int, side: String, die_id: int, chosen_ids: Array = []) -> bool:
	for target in _get_014_activation_targets(player_id, side, chosen_ids):
		if int(target.get("die_id", 0)) == die_id:
			return true
	return false

func _queue_014_activation_prompt(player_id: int, side: String, chosen_ids: Array = []) -> bool:
	return _queue_014_activation_prompt_cn(player_id, side, chosen_ids)

func _queue_014_activation_prompt_cn(player_id: int, side: String, chosen_ids: Array = []) -> bool:
	var targets := _get_014_activation_targets(player_id, side, chosen_ids)
	var target_value := 1 if side == "right" else 6
	var options: Array = []
	for target in targets:
		options.append({
			"id": "014_pick:%d:%d" % [int(target.get("player_id", 0)), int(target.get("die_id", 0))],
			"label": "选择 P%d %s区 %d 点骰子 (ID:%d)" % [
				int(target.get("player_id", 0)),
				_zone_label_cn(str(target.get("zone", ""))),
				int(target.get("value", 0)),
				int(target.get("die_id", 0)),
			],
		})
	options.append({"id": "014_finish", "label": "完成选择"})
	if options.size() == 1 and chosen_ids.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "014_activation",
		"player_id": player_id,
		"side": side,
		"chosen_ids": chosen_ids.duplicate(),
	})
	var prompt := RulesReducerRef.build_prompt(
		"014_activation",
		player_id,
		"014_activation",
		"014",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "惩戒[%s]：选择至多 2 枚 %d 点能力骰" % ["净化" if side == "left" else "惩罚", target_value]
	_enqueue_prompt(prompt)
	return true

func _finalize_014_activation(player_id: int, side: String, chosen_ids: Array) -> Array:
	var events: Array = []
	var target_player_id := player_id if side == "right" else _other_player_id(player_id)
	var new_value := 6 if side == "right" else 1
	var changed := 0
	for die_id in chosen_ids:
		if _reassign_die_by_value(target_player_id, int(die_id), new_value):
			changed += 1
	if changed > 0:
		_skill_logic()._add_random_dice(game_state.players[player_id], "meditation", 2, game_state)
		_skill_logic()._deal_true_damage_from(player_id, player_id, 2, game_state)
	check_game_over()
	events.append(RulesReducerRef.make_event("prompt_resolved", {
		"kind": "014_activation",
		"side": side,
		"chosen_ids": chosen_ids.duplicate(),
		"changed": changed,
	}))
	return events

func _queue_016_activation_prompt(player_id: int) -> bool:
	var effect_id := _enqueue_pending_effect({
		"kind": "016_activation",
		"player_id": player_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"016_activation",
		player_id,
		"016_activation",
		"016",
		[
			{"id": "defense", "label": "选择防御骰区"},
			{"id": "attack", "label": "选择攻击骰区"},
			{"id": "meditation", "label": "选择冥想骰区"},
		],
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "虚臾[虚无形态]：选择要补满的能力骰类型"
	_enqueue_prompt(prompt)
	return true

func _queue_017_veil_prompt(player_id: int) -> bool:
	var opponent_id := _other_player_id(player_id)
	var options: Array = [{"id": "skip", "label": "不发动"}]
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[opponent_id].dice[zone]:
			options.append({
				"id": "017_discard:%d:%s:%d" % [opponent_id, zone, int(die_obj.get("id", 0))],
				"label": "弃置 P%d %s区 %d (ID:%d)" % [opponent_id, _zone_label(zone), int(die_obj.get("val", 0)), int(die_obj.get("id", 0))],
			})
	if options.size() <= 1:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "017_veil",
		"player_id": player_id,
		"opponent_id": opponent_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"017_veil",
		player_id,
		"017_veil",
		"017",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "幽冥[帷幕]：是否受到 2 点真实伤害并弃置对方 1 枚能力骰？"
	_enqueue_prompt(prompt)
	return true

func _build_019_choice_options(player_id: int) -> Array:
	var options: Array = []
	var opponent_id := _other_player_id(player_id)
	if game_state.players.has(opponent_id) and game_state.players[opponent_id].dice.defense.size() > 0:
		options.append({"id": "discard_defense", "label": "弃置对方 1 枚防御骰"})
	options.append({"id": "gain_attack", "label": "获得 1 枚 3 点攻击骰"})
	return options

func _queue_019_choice_prompt(player_id: int, remaining: int) -> bool:
	if remaining <= 0:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "019_choice",
		"player_id": player_id,
		"remaining": remaining,
	})
	var prompt := RulesReducerRef.build_prompt(
		"019_choice",
		player_id,
		"019_choice",
		"019",
		_build_019_choice_options(player_id),
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "尘哀[蛮王之牙]：还需选择 %d 项效果" % remaining
	_enqueue_prompt(prompt)
	return true

func _finalize_019_choice(player_id: int) -> Array:
	var events: Array = []
	if not game_state.players.has(player_id):
		return events
	var p_state: Dictionary = game_state.players[player_id]
	var art_state: Dictionary = p_state.artifacts[0]
	art_state["startup_used_turn"] = -1
	var current_side := str(art_state.get("state", "inactive"))
	if current_side == "left":
		art_state["state"] = "right"
	elif current_side == "right":
		art_state["state"] = "left"
	events.append(RulesReducerRef.make_event("prompt_resolved", {
		"kind": "019_choice",
		"state": str(art_state.get("state", "inactive")),
	}))
	return events

func _resume_019_choice_target_selection(player_id: int, effect: Dictionary, chosen_ids: Array) -> Array:
	var events: Array = []
	var resume_payload: Dictionary = effect.get("resume_payload", {}).duplicate(true)
	var remaining: int = int(resume_payload.get("remaining", 0))
	var target_player_id: int = int(effect.get("target_player_id", _other_player_id(player_id)))
	_remove_selected_dice_by_ids(target_player_id, chosen_ids, ["defense"])
	if remaining > 1 and _queue_019_choice_prompt_cn(player_id, remaining - 1):
		events.append(RulesReducerRef.make_event("prompt_resolved", {
			"kind": "019_choice",
			"choice": "discard_defense",
			"remaining": remaining - 1,
		}))
		events.append({
			"type": "prompt_requested",
			"payload": {"kind": "019_choice", "player_id": player_id}
		})
	else:
		events.append(RulesReducerRef.make_event("prompt_resolved", {
			"kind": "019_choice",
			"choice": "discard_defense",
			"remaining": 0,
		}))
		events.append_array(_finalize_019_choice(player_id))
	return events

func _queue_022_attack_choice_prompt(player_id: int, attack_index: int = 0) -> bool:
	if not game_state.players.has(player_id):
		return false
	if not game_state.has("pending_attacks") or game_state.pending_attacks.is_empty():
		return false
	if attack_index < 0 or attack_index >= game_state.pending_attacks.size():
		return false
	var p_state: Dictionary = game_state.players[player_id]
	if int(p_state.artifacts[0].get("stacks", 0)) <= 0:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "022_attack_choice",
		"player_id": player_id,
		"attack_index": attack_index,
	})
	var prompt := RulesReducerRef.build_prompt(
		"022_attack_choice",
		player_id,
		"022_attack_choice",
		"022",
		[
			{"id": "precise", "label": "伤害 +1 且不可抵挡"},
			{"id": "heavy", "label": "伤害 +5"},
		],
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "死焰[处刑通牒]：确认本次攻击的强化方式"
	_enqueue_prompt(prompt)
	return true
	return true

func _queue_025_block_prompt(player_id: int, attack_val: int) -> bool:
	var opponent_id := _other_player_id(player_id)
	var options: Array = [{"id": "skip", "label": "不发动"}]
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[opponent_id].dice[zone]:
			var die_val := int(die_obj.get("val", 0))
			if die_val >= attack_val:
				continue
			options.append({
				"id": "025_discard:%d:%s:%d" % [opponent_id, zone, int(die_obj.get("id", 0))],
				"label": "弃置 P%d %s区 %d (ID:%d)" % [opponent_id, _zone_label(zone), die_val, int(die_obj.get("id", 0))],
			})
	if options.size() <= 1:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "025_block",
		"player_id": player_id,
		"attack_val": attack_val,
	})
	var prompt := RulesReducerRef.build_prompt(
		"025_block",
		player_id,
		"025_block",
		"025",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "屠虎[横贯]：是否弃置对方 1 枚点数小于 %d 的能力骰？" % attack_val
	_enqueue_prompt(prompt)
	return true

func _queue_031_purge_prompt(player_id: int, total_required: int, chosen_ids: Array = []) -> bool:
	if total_required <= 0:
		return false
	var opponent_id := _other_player_id(player_id)
	var options: Array = []
	var chosen_lookup := {}
	for die_id in chosen_ids:
		chosen_lookup[int(die_id)] = true
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[opponent_id].dice[zone]:
			var die_id := int(die_obj.get("id", 0))
			if chosen_lookup.has(die_id):
				continue
			options.append({
				"id": "031_pick:%d:%s:%d" % [opponent_id, zone, die_id],
				"label": "选择 P%d %s区 %d (ID:%d)" % [opponent_id, _zone_label(zone), int(die_obj.get("val", 0)), die_id],
			})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "031_purge",
		"player_id": player_id,
		"total_required": total_required,
		"chosen_ids": chosen_ids.duplicate(),
	})
	var prompt := RulesReducerRef.build_prompt(
		"031_purge",
		player_id,
		"031_purge",
		"031",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "恶兆[清算]：还需选择 %d 枚对方能力骰弃置" % max(total_required - chosen_ids.size(), 0)
	_enqueue_prompt(prompt)
	return true

func _finalize_031_purge_prompt(player_id: int, total_required: int, chosen_ids: Array) -> Array:
	var events: Array = []
	var opponent_id := _other_player_id(player_id)
	var removed_count := 0
	for die_id in chosen_ids:
		var entry := _find_die_entry(opponent_id, int(die_id))
		if entry.is_empty():
			continue
		if not _remove_die_from_zone(opponent_id, str(entry.get("zone", "")), int(die_id)).is_empty():
			removed_count += 1
	var missing: int = max(total_required - removed_count, 0)
	if missing > 0:
		_skill_logic()._deal_true_damage_from(player_id, opponent_id, 3 * missing, game_state)
	check_game_over()
	events.append(RulesReducerRef.make_event("prompt_resolved", {
		"kind": "031_purge",
		"removed_count": removed_count,
		"missing": missing,
	}))
	return events

func _queue_035_burn_prompt(player_id: int, total_required: int, chosen_ids: Array = []) -> bool:
	if total_required <= 0:
		return false
	var options: Array = []
	var chosen_lookup := {}
	for die_id in chosen_ids:
		chosen_lookup[int(die_id)] = true
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[player_id].dice[zone]:
			var die_id := int(die_obj.get("id", 0))
			if chosen_lookup.has(die_id):
				continue
			options.append({
				"id": "035_burn:%d:%s:%d" % [player_id, zone, die_id],
				"label": "弃置 %s区 %d (ID:%d)" % [_zone_label(zone), int(die_obj.get("val", 0)), die_id],
			})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "035_burn",
		"player_id": player_id,
		"total_required": total_required,
		"chosen_ids": chosen_ids.duplicate(),
	})
	var prompt := RulesReducerRef.build_prompt(
		"035_burn",
		player_id,
		"035_burn",
		"035",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "千劫[万丈明光]：还需弃置 %d 枚自己的能力骰" % max(total_required - chosen_ids.size(), 0)
	_enqueue_prompt(prompt)
	return true

func _finalize_035_burn_prompt(player_id: int, chosen_ids: Array) -> Array:
	var events: Array = []
	var removed_count := 0
	for die_id in chosen_ids:
		var entry := _find_die_entry(player_id, int(die_id))
		if entry.is_empty():
			continue
		if not _remove_die_from_zone(player_id, str(entry.get("zone", "")), int(die_id)).is_empty():
			removed_count += 1
	events.append(RulesReducerRef.make_event("prompt_resolved", {
		"kind": "035_burn",
		"removed_count": removed_count,
	}))
	return events

func _queue_A02_supply_prompt(player_id: int) -> bool:
	var opponent_id := _other_player_id(player_id)
	var options: Array = [{"id": "skip", "label": "不发动"}]
	var defense_count := 0
	for die_obj in game_state.players[opponent_id].dice.defense:
		defense_count += 1
		options.append({
			"id": "A02_defense:%d" % int(die_obj.get("id", 0)),
			"label": "发动并弃置对方防御区 %d (ID:%d)" % [int(die_obj.get("val", 0)), int(die_obj.get("id", 0))],
		})
	if defense_count == 0:
		options.append({"id": "A02_confirm", "label": "发动并造成 2 点真实伤害"})
	var effect_id := _enqueue_pending_effect({
		"kind": "A02_supply",
		"player_id": player_id,
		"opponent_id": opponent_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"A02_supply",
		player_id,
		"A02_supply",
		"A02",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "深红[哀悼]：是否造成 2 点真实伤害，并弃置对方 1 枚防御骰？"
	_enqueue_prompt(prompt)
	return true

func _queue_016_activation_prompt_cn(player_id: int) -> bool:
	var effect_id := _enqueue_pending_effect({
		"kind": "016_activation",
		"player_id": player_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"016_activation",
		player_id,
		"016_activation",
		"016",
		[
			{"id": "defense", "label": "补满到防御区"},
			{"id": "attack", "label": "补满到攻击区"},
			{"id": "meditation", "label": "补满到冥想区"},
		],
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "虚臾[虚无形态]：选择要补满的能力骰区域"
	_enqueue_prompt(prompt)
	return true

func _queue_017_veil_prompt_cn(player_id: int) -> bool:
	var opponent_id := _other_player_id(player_id)
	var options: Array = [{"id": "skip", "label": "不发动"}]
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[opponent_id].dice[zone]:
			options.append({
				"id": "017_discard:%d:%s:%d" % [opponent_id, zone, int(die_obj.get("id", 0))],
				"label": "弃置 P%d %s区 %d 点骰子 (ID:%d)" % [opponent_id, _zone_label_cn(zone), int(die_obj.get("val", 0)), int(die_obj.get("id", 0))],
			})
	if options.size() <= 1:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "017_veil",
		"player_id": player_id,
		"opponent_id": opponent_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"017_veil",
		player_id,
		"017_veil",
		"017",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "帷幕：是否受到 2 点真实伤害，并弃置对方 1 枚能力骰？"
	_enqueue_prompt(prompt)
	return true

func _queue_019_choice_prompt_cn(player_id: int, remaining: int) -> bool:
	if remaining <= 0:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "019_choice",
		"player_id": player_id,
		"remaining": remaining,
	})
	var prompt := RulesReducerRef.build_prompt(
		"019_choice",
		player_id,
		"019_choice",
		"019",
		_build_019_choice_options(player_id),
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "尘哀[蛮王之牙]：还需选择 %d 项效果" % remaining
	_enqueue_prompt(prompt)
	return true

func _queue_025_block_prompt_cn(player_id: int, attack_val: int) -> bool:
	var opponent_id := _other_player_id(player_id)
	var options: Array = [{"id": "skip", "label": "不发动"}]
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[opponent_id].dice[zone]:
			var die_val := int(die_obj.get("val", 0))
			if die_val >= attack_val:
				continue
			options.append({
				"id": "025_discard:%d:%s:%d" % [opponent_id, zone, int(die_obj.get("id", 0))],
				"label": "弃置 P%d %s区 %d 点骰子 (ID:%d)" % [opponent_id, _zone_label_cn(zone), die_val, int(die_obj.get("id", 0))],
			})
	if options.size() <= 1:
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "025_block",
		"player_id": player_id,
		"attack_val": attack_val,
	})
	var prompt := RulesReducerRef.build_prompt(
		"025_block",
		player_id,
		"025_block",
		"025",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "屠虎[横贯]：是否弃置对方 1 枚点数小于 %d 的能力骰？" % attack_val
	_enqueue_prompt(prompt)
	return true

func _queue_031_purge_prompt_cn(player_id: int, total_required: int, chosen_ids: Array = []) -> bool:
	if total_required <= 0:
		return false
	var opponent_id := _other_player_id(player_id)
	var options: Array = []
	var chosen_lookup := {}
	for die_id in chosen_ids:
		chosen_lookup[int(die_id)] = true
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[opponent_id].dice[zone]:
			var die_id := int(die_obj.get("id", 0))
			if chosen_lookup.has(die_id):
				continue
			options.append({
				"id": "031_pick:%d:%s:%d" % [opponent_id, zone, die_id],
				"label": "选择 P%d %s区 %d 点骰子 (ID:%d)" % [opponent_id, _zone_label_cn(zone), int(die_obj.get("val", 0)), die_id],
			})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "031_purge",
		"player_id": player_id,
		"total_required": total_required,
		"chosen_ids": chosen_ids.duplicate(),
	})
	var prompt := RulesReducerRef.build_prompt(
		"031_purge",
		player_id,
		"031_purge",
		"031",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "恶兆[清算]：还需选择 %d 枚对方能力骰弃置" % max(total_required - chosen_ids.size(), 0)
	_enqueue_prompt(prompt)
	return true

func _queue_035_burn_prompt_cn(player_id: int, total_required: int, chosen_ids: Array = []) -> bool:
	if total_required <= 0:
		return false
	var options: Array = []
	var chosen_lookup := {}
	for die_id in chosen_ids:
		chosen_lookup[int(die_id)] = true
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in game_state.players[player_id].dice[zone]:
			var die_id := int(die_obj.get("id", 0))
			if chosen_lookup.has(die_id):
				continue
			options.append({
				"id": "035_burn:%d:%s:%d" % [player_id, zone, die_id],
				"label": "弃置 %s区 %d 点骰子 (ID:%d)" % [_zone_label_cn(zone), int(die_obj.get("val", 0)), die_id],
			})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "035_burn",
		"player_id": player_id,
		"total_required": total_required,
		"chosen_ids": chosen_ids.duplicate(),
	})
	var prompt := RulesReducerRef.build_prompt(
		"035_burn",
		player_id,
		"035_burn",
		"035",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "千劫[万丈明光]：还需弃置 %d 枚自己的能力骰" % max(total_required - chosen_ids.size(), 0)
	_enqueue_prompt(prompt)
	return true

func _queue_035_zone_reroll_prompt_cn(player_id: int) -> bool:
	if not game_state.players.has(player_id):
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "035_zone_reroll",
		"player_id": player_id,
	})
	var options: Array = []
	var opponent_id := _other_player_id(player_id)
	for pid in [player_id, opponent_id]:
		for zone in ["defense", "attack", "meditation"]:
			options.append({
				"id": "035_zone:%d:%s" % [pid, zone],
				"label": "重掷 P%d 的 %s区" % [pid, _zone_label(zone)],
			})
	if options.is_empty():
		return false
	var prompt := {
		"id": "035_zone_reroll",
		"player_id": player_id,
		"player": player_id,
		"kind": "035_zone_reroll",
		"source_card": "035",
		"options": options,
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {"effect_id": effect_id},
		"label": "千劫[超度]：选择任意玩家的 1 个区域进行重掷。",
	}
	_enqueue_prompt(prompt)
	return true

func _queue_A02_supply_prompt_cn(player_id: int) -> bool:
	var opponent_id := _other_player_id(player_id)
	var options: Array = [{"id": "skip", "label": "不发动"}]
	var defense_count := 0
	for die_obj in game_state.players[opponent_id].dice.defense:
		defense_count += 1
		options.append({
			"id": "A02_defense:%d" % int(die_obj.get("id", 0)),
			"label": "发动并弃置对方防御区 %d 点骰子 (ID:%d)" % [int(die_obj.get("val", 0)), int(die_obj.get("id", 0))],
		})
	if defense_count == 0:
		options.append({"id": "A02_confirm", "label": "发动并造成 2 点真实伤害"})
	var effect_id := _enqueue_pending_effect({
		"kind": "A02_supply",
		"player_id": player_id,
		"opponent_id": opponent_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"A02_supply",
		player_id,
		"A02_supply",
		"A02",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "深红[咆恸]：是否造成 2 点真实伤害，并弃置对方 1 枚防御骰？"
	_enqueue_prompt(prompt)
	return true

func _get_startup_cost_profile(card_id: String, side: String, player_id: int = 0) -> Dictionary:
	var p_state: Dictionary = {}
	if player_id != 0 and game_state.players.has(player_id):
		p_state = game_state.players[player_id]
	match "%s|%s" % [card_id, side]:
		"001|left":
			return {
				"label": "雨切[中央突破]：选择 1 至 3 枚冥想骰作为启动消耗",
				"min_count": 1,
				"max_count": 3,
				"allowed_zones": ["meditation"],
				"finish_after_min": true,
			}
		"002|right":
			return {
				"label": "游龙[龙腾万丈]：选择 3 枚冥想骰作为启动消耗",
				"min_count": 3,
				"max_count": 3,
				"allowed_zones": ["meditation"],
			}
		"004|left":
			if not p_state.is_empty() and int(p_state.artifacts[0].get("stacks", 0)) >= 3:
				return {}
			return {
				"label": "不详[淬炼]：选择 1 枚攻击骰作为启动消耗",
				"min_count": 1,
				"max_count": 1,
				"allowed_zones": ["attack"],
			}
		"005|right":
			return {
				"label": "影掠[潜行]：选择 2 枚攻击骰作为启动消耗",
				"min_count": 2,
				"max_count": 2,
				"allowed_zones": ["attack"],
			}
		"007|left":
			return {
				"label": "主宰[战争横扫]：依次选择 1 枚攻击骰、1 枚防御骰和 1 枚冥想骰作为启动消耗",
				"min_count": 3,
				"max_count": 3,
				"allowed_zones": ["defense", "attack", "meditation"],
				"distinct_zones": true,
				"required_zones": ["defense", "attack", "meditation"],
			}
		"007|right":
			return {
				"label": "主宰[震荡斩击]：选择 4 枚同一区域的能力骰作为启动消耗",
				"min_count": 4,
				"max_count": 4,
				"allowed_zones": ["defense", "attack", "meditation"],
				"same_zone": true,
			}
		"008|right":
			return {
				"label": "铁壁[王家之拳]：选择 2 枚冥想骰作为启动消耗",
				"min_count": 2,
				"max_count": 2,
				"allowed_zones": ["meditation"],
			}
		"011|left":
			return {
				"label": "顿悟[灵能屏障]：选择 1 至 3 枚防御骰作为启动消耗",
				"min_count": 1,
				"max_count": 3,
				"allowed_zones": ["defense"],
				"finish_after_min": true,
			}
		"011|right":
			return {
				"label": "顿悟[灵能脉冲]：选择 1 至 3 枚攻击骰作为启动消耗",
				"min_count": 1,
				"max_count": 3,
				"allowed_zones": ["attack"],
				"finish_after_min": true,
			}
		"017|right":
			return {
				"label": "幽冥[冥界行走]：选择 1 至 3 枚冥想骰作为启动消耗",
				"min_count": 1,
				"max_count": 3,
				"allowed_zones": ["meditation"],
				"finish_after_min": true,
			}
		"019|right":
			return {
				"label": "尘哀[蛮王之牙]：选择 1 至 3 枚种类各不相同的能力骰作为启动消耗",
				"min_count": 1,
				"max_count": 3,
				"allowed_zones": ["defense", "attack", "meditation"],
				"distinct_zones": true,
				"finish_after_min": true,
			}
		"022|left":
			var remaining_022 := 6
			if not p_state.is_empty():
				remaining_022 = max(6 - int(p_state.artifacts[0].get("stacks", 0)), 0)
			if remaining_022 <= 0:
				return {}
			return {
				"label": "死契[填弹]：选择 1 至 %d 枚能力骰作为启动消耗；若多于 1 枚则点数必须顺点" % remaining_022,
				"min_count": 1,
				"max_count": remaining_022,
				"allowed_zones": ["defense", "attack", "meditation"],
				"sequential_values": true,
				"finish_after_min": true,
			}
		"023|left":
			return {
				"label": "蛇蝎[畏惧]：选择 1 枚自己的能力骰作为启动消耗",
				"min_count": 1,
				"max_count": 1,
				"allowed_zones": ["defense", "attack", "meditation"],
			}
		"032|right":
			return {
				"label": "梦魇[恶意]：选择 1 枚攻击骰作为启动消耗",
				"min_count": 1,
				"max_count": 1,
				"allowed_zones": ["attack"],
			}
		"035|right":
			return {
				"label": "千劫[超度]：选择 2 枚点数相同的冥想骰作为启动消耗",
				"min_count": 2,
				"max_count": 2,
				"allowed_zones": ["meditation"],
				"same_value": true,
			}
		_:
			return {}

func _get_startup_cost_entries(player_id: int, chosen_ids: Array) -> Array:
	return _build_cost_selection_entries(player_id, chosen_ids)

func _startup_values_are_sequential(entries: Array) -> bool:
	if entries.size() <= 1:
		return true
	var values: Array = []
	for entry_variant in entries:
		var entry: Dictionary = entry_variant
		values.append(int(entry.get("die", {}).get("val", 0)))
	values.sort()
	for i in range(1, values.size()):
		if int(values[i]) != int(values[i - 1]) + 1:
			return false
	return true

func _startup_cost_selection_is_valid(player_id: int, chosen_ids: Array, profile: Dictionary, require_minimum: bool = true) -> bool:
	var min_count := int(profile.get("min_count", 0))
	var max_count := int(profile.get("max_count", min_count))
	if chosen_ids.size() > max_count:
		return false
	if require_minimum and chosen_ids.size() < min_count:
		return false
	var allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
	var entries: Array = _get_startup_cost_entries(player_id, chosen_ids)
	if entries.size() != chosen_ids.size():
		return false
	var zones_seen := {}
	var first_zone := ""
	var first_value := -1
	for entry_variant in entries:
		var entry: Dictionary = entry_variant
		var zone := str(entry.get("zone", ""))
		var value := int(entry.get("die", {}).get("val", 0))
		if not allowed_zones.is_empty() and not allowed_zones.has(zone):
			return false
		if bool(profile.get("same_zone", false)):
			if first_zone == "":
				first_zone = zone
			elif zone != first_zone:
				return false
		if bool(profile.get("distinct_zones", false)):
			if zones_seen.has(zone):
				return false
			zones_seen[zone] = true
		if bool(profile.get("same_value", false)):
			if first_value == -1:
				first_value = value
			elif value != first_value:
				return false
	if profile.has("required_zones"):
		var required_zones: Array = profile.get("required_zones", []).duplicate()
		if require_minimum or chosen_ids.size() >= required_zones.size():
			for required_zone_variant in required_zones:
				if not zones_seen.has(str(required_zone_variant)):
					return false
		else:
			for zone_variant in zones_seen.keys():
				if not required_zones.has(str(zone_variant)):
					return false
	if bool(profile.get("sequential_values", false)) and chosen_ids.size() > 1 and not _startup_values_are_sequential(entries):
		return false
	return true

func _queue_startup_cost_prompt(player_id: int, artifact_col: int, card_id: String, side: String, chosen_ids: Array = []) -> bool:
	var profile_ui: Dictionary = _get_startup_cost_profile(card_id, side, player_id)
	if profile_ui.is_empty():
		return false
	var allowed_zones_ui: Array = profile_ui.get("allowed_zones", []).duplicate()
	var zone_labels_ui := {"defense": "防御", "attack": "攻击", "meditation": "冥想"}
	var options_ui: Array = []
	for zone_variant_ui in allowed_zones_ui:
		var zone_ui := str(zone_variant_ui)
		for die_obj_variant_ui in game_state.players[player_id].dice[zone_ui]:
			var die_obj_ui: Dictionary = die_obj_variant_ui
			var die_id_ui := int(die_obj_ui.get("id", 0))
			if _selection_uses_source_die(chosen_ids, die_id_ui):
				continue
			var tentative_ids_ui: Array = chosen_ids.duplicate(true)
			tentative_ids_ui.append(die_id_ui)
			if not _startup_cost_selection_is_valid(player_id, tentative_ids_ui, profile_ui, false):
				continue
			options_ui.append({
				"id": "startup_cost:%s:%d" % [zone_ui, die_id_ui],
				"label": "选择%s区 %d 点 (ID:%d)" % [str(zone_labels_ui.get(zone_ui, zone_ui)), int(die_obj_ui.get("val", 0)), die_id_ui],
			})
	if _can_use_stored_034_dice(player_id):
		var store_vals_ui: Array = game_state.players[player_id].get("034_store", [])
		for store_index_ui in range(store_vals_ui.size()):
			if _selection_uses_store_index(chosen_ids, store_index_ui):
				continue
			var stored_selection_ui: Dictionary = _make_stored_die_selection(player_id, store_index_ui)
			if stored_selection_ui.is_empty():
				continue
			var tentative_store_ui: Array = chosen_ids.duplicate(true)
			tentative_store_ui.append(stored_selection_ui)
			if not _startup_cost_selection_is_valid(player_id, tentative_store_ui, profile_ui, false):
				continue
			var store_zone_ui := str(stored_selection_ui.get("zone", ""))
			var store_val_ui := int(stored_selection_ui.get("val", 0))
			options_ui.append({
				"id": "startup_cost_store:%d" % store_index_ui,
				"label": "使用存放骰 %d 点（视为%s骰）" % [store_val_ui, str(zone_labels_ui.get(store_zone_ui, store_zone_ui))],
			})
	if (int(profile_ui.get("max_count", 0)) <= 0 or chosen_ids.size() < int(profile_ui.get("max_count", 0))) and _can_begin_true_sword(player_id, chosen_ids):
		options_ui.append({
			"id": "startup_cost_true_sword",
			"label": "启动真实之剑",
		})
	if bool(profile_ui.get("finish_after_min", false)) and chosen_ids.size() >= int(profile_ui.get("min_count", 0)):
		options_ui.append({"id": "startup_cost_finish", "label": "完成选择"})
	if options_ui.is_empty():
		return false
	var effect_id_ui := _enqueue_pending_effect({
		"kind": "startup_cost_selection",
		"player_id": player_id,
		"artifact_col": artifact_col,
		"card_id": card_id,
		"side": side,
		"chosen_ids": chosen_ids.duplicate(true),
	})
	var prompt_ui := RulesReducerRef.build_prompt(
		"startup_cost_selection",
		player_id,
		"startup_cost_selection",
		card_id,
		options_ui,
		1,
		1,
		false,
		{"effect_id": effect_id_ui}
	)
	var remaining_ui: int = max(int(profile_ui.get("max_count", 0)) - chosen_ids.size(), 0)
	prompt_ui["label"] = "%s（还需选择 %d 枚）" % [str(profile_ui.get("label", "请选择启动消耗")), remaining_ui]
	_enqueue_prompt(prompt_ui)
	return true
	var profile: Dictionary = _get_startup_cost_profile(card_id, side, player_id)
	if profile.is_empty():
		return false
	var allowed_zones: Array = profile.get("allowed_zones", []).duplicate()
	var options: Array = []
	for zone_variant in allowed_zones:
		var zone := str(zone_variant)
		for die_obj_variant in game_state.players[player_id].dice[zone]:
			var die_obj: Dictionary = die_obj_variant
			var die_id := int(die_obj.get("id", 0))
			if _selection_uses_source_die(chosen_ids, die_id):
				continue
			var tentative_ids: Array = chosen_ids.duplicate(true)
			tentative_ids.append(die_id)
			if not _startup_cost_selection_is_valid(player_id, tentative_ids, profile, false):
				continue
			options.append({
				"id": "startup_cost:%s:%d" % [zone, die_id],
				"label": "选择%s区 %d 点骰子 (ID:%d)" % [_zone_label_cn(zone), int(die_obj.get("val", 0)), die_id],
			})
	if (int(profile.get("max_count", 0)) <= 0 or chosen_ids.size() < int(profile.get("max_count", 0))) and _can_begin_true_sword(player_id, chosen_ids):
		options.append({
			"id": "startup_cost_true_sword",
			"label": "启动真实之剑",
		})
	if bool(profile.get("finish_after_min", false)) and chosen_ids.size() >= int(profile.get("min_count", 0)):
		options.append({"id": "startup_cost_finish", "label": "完成选择"})
	if options.is_empty():
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "startup_cost_selection",
		"player_id": player_id,
		"artifact_col": artifact_col,
		"card_id": card_id,
		"side": side,
		"chosen_ids": chosen_ids.duplicate(),
	})
	var prompt := RulesReducerRef.build_prompt(
		"startup_cost_selection",
		player_id,
		"startup_cost_selection",
		card_id,
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	var remaining: int = max(int(profile.get("max_count", 0)) - chosen_ids.size(), 0)
	prompt["label"] = "%s（还需选择 %d 枚）" % [str(profile.get("label", "请选择启动消耗")), remaining]
	_enqueue_prompt(prompt)
	return true

func _queue_or_finalize_startup_cost_prompt(player_id: int, artifact_col: int, card_id: String, side: String, chosen_ids: Array) -> Array:
	var events: Array = []
	var profile: Dictionary = _get_startup_cost_profile(card_id, side, player_id)
	if profile.is_empty():
		return events
	var max_count := int(profile.get("max_count", 0))
	var min_count := int(profile.get("min_count", 0))
	var should_finish := chosen_ids.size() >= max_count
	if not should_finish and chosen_ids.size() >= min_count and bool(profile.get("finish_after_min", false)):
		var can_continue := _queue_startup_cost_prompt(player_id, artifact_col, card_id, side, chosen_ids)
		if can_continue:
			events.append(RulesReducerRef.make_event("prompt_resolved", {
				"kind": "startup_cost_selection",
				"artifact_col": artifact_col,
				"chosen_count": chosen_ids.size(),
			}))
			return events
		should_finish = true
	elif not should_finish:
		if _queue_startup_cost_prompt(player_id, artifact_col, card_id, side, chosen_ids):
			events.append(RulesReducerRef.make_event("prompt_resolved", {
				"kind": "startup_cost_selection",
				"artifact_col": artifact_col,
				"chosen_count": chosen_ids.size(),
			}))
			return events
		should_finish = chosen_ids.size() >= min_count
	if should_finish and _startup_cost_selection_is_valid(player_id, chosen_ids, profile, true):
		events.append_array(_resolve_skill_use(player_id, artifact_col, chosen_ids))
	return events

func _queue_033_end_turn_prompt(player_id: int, force: bool = false) -> bool:
	if _get_player_artifact_clean_id(player_id, 3) != "033":
		return false
	var p_state: Dictionary = game_state.players[player_id]
	if not force and int(p_state.get("033_end_turn_prompt_turn", -1)) == int(turn_count):
		return false
	var values := {}
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in p_state.dice[zone]:
			values[int(die_obj.get("val", 0))] = true
	if values.is_empty():
		p_state["033_end_turn_prompt_turn"] = int(turn_count)
		return false
	var options: Array = [{"id": "diff", "label": "弃置至点数全都不同"}]
	var sorted_values: Array = values.keys()
	sorted_values.sort()
	for value in sorted_values:
		options.append({"id": "same:%d" % int(value), "label": "弃置至只保留 %d 点" % int(value)})
	var effect_id := _enqueue_pending_effect({
		"kind": "033_end_turn",
		"player_id": player_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"033_end_turn",
		player_id,
		"033_end_turn",
		"033",
		options,
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "凋零[死亡亦逝]：选择回合结束弃骰方式"
	p_state["033_end_turn_prompt_turn"] = int(turn_count)
	_enqueue_prompt(prompt)
	return true

func _is_033_end_turn_choice_valid(player_id: int, choice: String) -> bool:
	if choice == "diff":
		return true
	if not choice.begins_with("same:"):
		return false
	var parts := choice.split(":")
	if parts.size() != 2:
		return false
	var keep_value := int(parts[1])
	var p_state: Dictionary = game_state.players[player_id]
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in p_state.dice[zone]:
			if int(die_obj.get("val", 0)) == keep_value:
				return true
	return false

func _queue_032_declare_zone_prompt(player_id: int, force: bool = false) -> bool:
	if _get_player_artifact_clean_id(player_id, 2) != "032":
		return false
	var p_state: Dictionary = game_state.players[player_id]
	if str(p_state.artifacts[1].get("state", "inactive")) != "left":
		return false
	if not force and int(p_state.get("032_main_end_prompt_turn", -1)) == int(turn_count):
		return false
	var effect_id := _enqueue_pending_effect({
		"kind": "032_declare_zone",
		"player_id": player_id,
	})
	var prompt := RulesReducerRef.build_prompt(
		"032_declare_zone",
		player_id,
		"032_declare_zone",
		"032",
		[
			{"id": "defense", "label": "宣称防御区"},
			{"id": "attack", "label": "宣称攻击区"},
			{"id": "meditation", "label": "宣称冥想区"},
		],
		1,
		1,
		false,
		{"effect_id": effect_id}
	)
	prompt["label"] = "梦魇[低语]：宣称一个能力骰类型"
	p_state["032_main_end_prompt_turn"] = int(turn_count)
	_enqueue_prompt(prompt)
	return true

func _resolve_032_declared_zone(player_id: int, declared_zone: String) -> Dictionary:
	if not ["defense", "attack", "meditation"].has(declared_zone):
		return {}
	var p_state: Dictionary = game_state.players[player_id]
	var new_val := randi() % 6 + 1
	var die_obj: Dictionary = _skill_logic()._new_die(p_state, new_val)
	p_state.dice[declared_zone].append(die_obj)
	p_state["_last_new_dice"] = [int(die_obj.get("id", 0))]
	var expected_zone := str(_skill_logic()._zone_by_val(p_state, new_val))
	var dust_fall_added := expected_zone != declared_zone
	if dust_fall_added:
		game_state.dust_fall_count = int(game_state.get("dust_fall_count", 0)) + 1
	return {
		"zone": declared_zone,
		"value": new_val,
		"die_id": int(die_obj.get("id", 0)),
		"dust_fall_added": dust_fall_added,
	}

func _finalize_attack_resolution(attacker_id: int, defender_id: int, current_attack: Dictionary, damage: int, blocked: bool) -> Array:
	var events: Array = []
	var p_state: Dictionary = game_state.players[defender_id]
	events.append_array(_dispatch_timing(TimingPointRef.DAMAGE_BEFORE, {
		"player_id": attacker_id,
		"opponent_id": defender_id,
		"attack": current_attack.duplicate(true),
		"damage": damage,
		"blocked": blocked,
	}))
	if damage > 0:
		p_state.life -= damage
	_append_history("attack_resolved", {"attacker": attacker_id, "defender": defender_id, "damage": damage})
	if bool(current_attack.get("force_end_main", false)) and game_state.players.has(attacker_id):
		game_state.players[attacker_id]["force_end_main"] = true
	if game_state.has("pending_attacks") and not game_state.pending_attacks.is_empty():
		game_state.pending_attacks.pop_front()
	_skill_logic().on_attack_resolved(attacker_id, defender_id, damage, blocked, int(current_attack.get("die_val", damage)), game_state)
	events.append_array(_dispatch_timing(TimingPointRef.DAMAGE_AFTER, {
		"player_id": attacker_id,
		"opponent_id": defender_id,
		"attack": current_attack.duplicate(true),
		"damage": damage,
		"blocked": blocked,
		"die_val": int(current_attack.get("die_val", damage)),
	}))
	if bool(game_state.players[defender_id].get("018_force_ultimate_pending", false)):
		game_state.players[defender_id]["018_force_ultimate_pending"] = false
		events.append_array(_start_018_forced_ultimate(defender_id))
	_insert_attacker_settlement_step()
	if game_state.has("pending_attacks") and game_state.pending_attacks.is_empty():
		game_state.erase("pending_attacks")
		if game_state.has("attack_hint"):
			game_state.erase("attack_hint")
	check_game_over()
	events.append(RulesReducerRef.make_event("attack_resolved", {"attacker": attacker_id, "defender": defender_id, "damage": damage}))
	return events

func _resolve_defense_after_check(player_id: int, current_attack: Dictionary, defend_selection = -1, defense_effect_canceled: bool = false) -> Array:
	var events: Array = []
	var p_state: Dictionary = game_state.players[player_id]
	var dmg := int(current_attack.damage)
	var atk_id := int(current_attack.attacker)
	var blocked_by_defense := false
	if bool(current_attack.get("011_halved", false)):
		dmg = int(floor(float(dmg) / 2.0))
	var defense_zone := str(current_attack.get("defense_zone", "defense"))
	var selected_entries: Array = []
	if _has_explicit_die_selection(defend_selection):
		selected_entries = _build_defense_use_entries(player_id, [defend_selection], defense_zone)
	if selected_entries.size() == 1 and not bool(current_attack.get("unblockable", false)):
		var removed_entries: Array = _consume_selected_cost_entries(player_id, [defend_selection], [defense_zone])
		if removed_entries.size() == 1:
			if not defense_effect_canceled:
				dmg = 0
				blocked_by_defense = true
				var atk_state: Dictionary = game_state.players[atk_id]
				var atk_c3 := _get_player_artifact_clean_id(atk_id, 3)
				if atk_c3 == "021" and int(atk_state.artifacts[2].get("stacks", 0)) >= 5:
					dmg = int(floor(float(int(current_attack.damage)) / 2.0))
	if dmg > 0:
		var pre: Dictionary = _skill_logic().before_receive_attack(atk_id, player_id, dmg, game_state)
		dmg = int(pre.get("damage", dmg))
	var blocked := dmg == 0
	if blocked_by_defense:
		events.append_array(_dispatch_timing(TimingPointRef.ATTACK_BLOCKED, {
			"player_id": atk_id,
			"opponent_id": player_id,
			"attack": current_attack.duplicate(true),
			"base_damage": int(current_attack.get("damage", 0)),
			"defense_zone": defense_zone,
		}))
		if game_state.has("prompts") and not game_state.prompts.is_empty():
			return events
	if dmg > 0 and _queue_cancel_damage_prompt(atk_id, player_id, dmg, current_attack, blocked):
		var prompt_player_id := player_id
		if game_state.has("prompts") and not game_state.prompts.is_empty():
			prompt_player_id = int(game_state.prompts[0].get("player_id", game_state.prompts[0].get("player", player_id)))
		events.append(RulesReducerRef.make_event("prompt_requested", {
			"kind": "cancel_damage_choice",
			"player_id": prompt_player_id,
		}))
		return events
	events.append_array(_finalize_attack_resolution(atk_id, player_id, current_attack, dmg, blocked))
	return events

func _resolve_skill_use(player_id: int, artifact_col: int, consumed_dice_ids: Array, extra_consumed_vals: Array = []) -> Array:
	var events: Array = []
	_set_current_timing(TimingPointRef.SKILL_DECLARE if artifact_col != 3 else TimingPointRef.ULTIMATE_DECLARE)
	var p_state: Dictionary = game_state.players[player_id]
	var clean_id := str(p_state.loadout[artifact_col - 1])
	var active_side := str(p_state.artifacts[artifact_col - 1].get("state", "inactive"))
	if artifact_col != 3:
		var startup_cost_profile: Dictionary = _get_startup_cost_profile(clean_id, active_side, player_id)
		if extra_consumed_vals.is_empty() and startup_cost_profile.is_empty() and ["004|left", "022|left"].has("%s|%s" % [clean_id, active_side]):
			return events
		if not startup_cost_profile.is_empty() and extra_consumed_vals.is_empty():
			if consumed_dice_ids.is_empty():
				if _queue_startup_cost_prompt(player_id, artifact_col, clean_id, active_side, []):
					events.append(RulesReducerRef.make_event("prompt_requested", {
						"kind": "startup_cost_selection",
						"player_id": player_id,
						"artifact_col": artifact_col,
					}))
				return events
			if not _startup_cost_selection_is_valid(player_id, consumed_dice_ids, startup_cost_profile, true):
				if _queue_startup_cost_prompt(player_id, artifact_col, clean_id, active_side, []):
					events.append(RulesReducerRef.make_event("prompt_requested", {
						"kind": "startup_cost_selection",
						"player_id": player_id,
						"artifact_col": artifact_col,
					}))
				return events
	var skip_direct_consumption := (artifact_col == 1 and clean_id == "005" and active_side == "left") or (artifact_col == 2 and clean_id == "023" and active_side == "right")
	var consumed_entries: Array = _build_cost_selection_entries(player_id, consumed_dice_ids)
	var consumed_vals: Array = extra_consumed_vals.duplicate()
	var consumed_by_zone := {"defense": 0, "attack": 0, "meditation": 0}
	var stored_consumption_indices: Array = []
	if not skip_direct_consumption and consumed_entries.size() != consumed_dice_ids.size():
		return events
	if not skip_direct_consumption:
		for consumed_entry_variant in consumed_entries:
			var consumed_entry: Dictionary = consumed_entry_variant
			var cost_zone := str(consumed_entry.get("zone", ""))
			consumed_vals.append(int(consumed_entry.get("die", {}).get("val", 0)))
			consumed_by_zone[cost_zone] = int(consumed_by_zone.get(cost_zone, 0)) + 1
			if str(consumed_entry.get("kind", "")) == "stored":
				stored_consumption_indices.append(int(consumed_entry.get("store_index", -1)))
				continue
			for source_entry_variant in consumed_entry.get("source_entries", []):
				var source_entry: Dictionary = source_entry_variant
				var source_zone := str(source_entry.get("zone", ""))
				var source_id := int(source_entry.get("die", {}).get("id", 0))
				if _remove_die_from_zone(player_id, source_zone, source_id).is_empty():
					return events
		stored_consumption_indices.sort()
		stored_consumption_indices.reverse()
		for store_index_variant in stored_consumption_indices:
			if _consume_034_store_index(player_id, int(store_index_variant)) < 0:
				return events
	var col1_id := _get_player_artifact_clean_id(player_id, 1)
	if consumed_vals.is_empty() and extra_consumed_vals.is_empty() and _can_use_stored_034_dice(player_id):
		# Stored dice must be explicitly chosen (no implicit pop).
		if p_state.has("034_store") and p_state["034_store"].size() > 0:
			var clean_for_prompt := str(p_state.loadout[0])
			var effect_id := _enqueue_pending_effect({
				"kind": "stored_die_choice",
				"player_id": player_id,
				"artifact_col": artifact_col,
				"consumed_dice_ids": consumed_dice_ids.duplicate(),
				"source_card": clean_for_prompt,
			})
			_queue_stored_die_choice_prompt(player_id, artifact_col, effect_id, clean_for_prompt, p_state["034_store"].duplicate())
			events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "stored_die_choice", "player_id": player_id}))
			return events
	if artifact_col == 3:
		if bool(p_state.get("ultimate_used", false)):
			return events
		if not bool(p_state.artifacts[2].get("active", false)):
			return events
		if bool(p_state.artifacts[2].get("active", false)):
			var ultimate_was_used := bool(p_state.get("ultimate_used", false))
			events.append_array(_resolver().resolve_ultimate(self, player_id, clean_id, consumed_vals))
			if not ultimate_was_used and bool(p_state.get("ultimate_used", false)):
				events.append(RulesReducerRef.make_event("ultimate_executed", {"player_id": player_id, "card_id": clean_id}))
	else:
		_mark_startup_used_this_turn(player_id, artifact_col)
		events.append_array(_resolver().resolve_startup(self, player_id, clean_id, active_side, consumed_vals, {
			"artifact_col": artifact_col,
			"consumed_by_zone": consumed_by_zone.duplicate(true),
			"consumed_count": consumed_vals.size(),
		}))
		if col1_id == "034" or col1_id == "A03":
			_sync_034_store_to_artifact(player_id)
		events.append(RulesReducerRef.make_event("skill_used", {"player_id": player_id, "card_id": clean_id, "side": active_side}))
	if int(consumed_by_zone["defense"]) > 0:
		_skill_logic().on_zone_dice_consumed(player_id, "defense", int(consumed_by_zone["defense"]), game_state)
	if int(consumed_by_zone["meditation"]) > 0:
		_skill_logic().on_zone_dice_consumed(player_id, "meditation", int(consumed_by_zone["meditation"]), game_state)
	events.append_array(_dispatch_timing(TimingPointRef.SKILL_COST_PAID, {
		"player_id": player_id,
		"opponent_id": _other_player_id(player_id),
		"artifact_col": artifact_col,
		"consumed_count": consumed_vals.size(),
		"consumed_vals": consumed_vals.duplicate(),
	}))
	var col2_id := _get_player_artifact_clean_id(player_id, 2)
	var col2_side := str(p_state.artifacts[1].get("state", "inactive"))
	if col2_id == "026" and col2_side == "right" and consumed_vals.size() > 0:
		if (not game_state.has("prompts") or game_state.prompts.is_empty()) and _queue_026_pressure_prompt(player_id):
			events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "026_pressure", "player_id": player_id}))
	_append_history("use_skill", {"player": player_id, "artifact_col": artifact_col, "consumed_vals": consumed_vals.duplicate()})
	check_game_over()
	return events

func _action_advance_phase(player_id: int) -> Array:
	var events: Array = []
	if current_phase == GamePhase.INIT and not bool(game_state.get("_init_done", false)):
		_handle_init_phase()
		events.append(RulesReducerRef.make_event("init_completed"))
		return events
	if current_phase == GamePhase.REROLL and game_state.has("opening_reroll_pending"):
		if game_state.opening_reroll_pending.has(player_id):
			game_state.opening_reroll_pending.erase(player_id)
			if game_state.opening_reroll_pending.is_empty():
				game_state.erase("opening_reroll_pending")
				current_phase = GamePhase.DUST_RISE
			events.append(RulesReducerRef.make_event("opening_reroll_finished", {"player_id": player_id}))
		return events
	var reroll_controller_id := _get_current_reroll_controller_id()
	if current_phase == GamePhase.REROLL and reroll_controller_id != 0:
		if player_id != reroll_controller_id:
			return events
	elif player_id != active_player_id:
		return events
	if game_state.has("pending_attacks") and not game_state.pending_attacks.is_empty():
		return events
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return events
	if current_phase == GamePhase.DUST_RISE and game_state.players.has(player_id):
		game_state.players[player_id]["dust_mark_manual_end_pending"] = false
	_advance_phase_internal()
	events.append(RulesReducerRef.make_event("phase_advanced", {"phase": current_phase}))
	return events

func _action_reroll(player_id: int, dice_ids: Array) -> Array:
	var events: Array = []
	if current_phase != GamePhase.REROLL:
		return events
	if game_state.has("pending_attacks") and not game_state.pending_attacks.is_empty():
		return events
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return events
	if not game_state.players.has(player_id):
		return events
	var p_state: Dictionary = game_state.players[player_id]
	var opening_mode := game_state.has("opening_reroll_pending")
	var override_mode := game_state.has("reroll_override_player_id")
	var actions_left := int(p_state.get("reroll_actions_left", 0))
	var can_advance := false
	if opening_mode:
		if not game_state.opening_reroll_pending.has(player_id):
			return events
	else:
		var reroll_controller_id := _get_current_reroll_controller_id()
		if player_id != reroll_controller_id or actions_left <= 0:
			return events
	var reroll_ids: Array = []
	var seen_ids := {}
	for did in dice_ids:
		var parsed_id := int(did)
		if seen_ids.has(parsed_id):
			continue
		seen_ids[parsed_id] = true
		reroll_ids.append(parsed_id)
	var max_dice_per_action := _get_player_reroll_max_dice(player_id, opening_mode)
	if max_dice_per_action >= 0 and reroll_ids.size() > max_dice_per_action:
		_append_history("reroll_rejected", {
			"player": player_id,
			"reason": "over_speed_limit",
			"selected_count": reroll_ids.size(),
			"max_count": max_dice_per_action,
		})
		events.append(RulesReducerRef.make_event("reroll_rejected", {
			"player_id": player_id,
			"reason": "over_speed_limit",
			"selected_count": reroll_ids.size(),
			"max_count": max_dice_per_action,
		}))
		return events
	var rerolled: Array = []
	for did in reroll_ids:
		if _reroll_die_and_reassign(player_id, int(did)):
			rerolled.append(int(did))
	p_state["_last_rerolled_dice"] = rerolled
	if _get_player_artifact_clean_id(player_id, 2) == "029" and str(p_state.artifacts[1].get("state", "inactive")) == "left":
		_rebuild_zone_distribution_029(player_id)
	var punish_until := int(game_state.get("027_reroll_punish_until", 0))
	if punish_until > 0 and turn_count <= punish_until and rerolled.size() > 0:
		p_state.life -= rerolled.size()
	if opening_mode:
		game_state.opening_reroll_pending.erase(player_id)
		if game_state.opening_reroll_pending.is_empty():
			game_state.erase("opening_reroll_pending")
			can_advance = true
	else:
		p_state["reroll_actions_left"] = actions_left - 1
		if int(p_state["reroll_actions_left"]) <= 0:
			can_advance = true
	_append_history("reroll_done", {"player": player_id, "rerolled_ids": rerolled.duplicate()})
	events.append(RulesReducerRef.make_event("reroll_done", {"player_id": player_id, "rerolled_ids": rerolled.duplicate()}))
	if can_advance:
		if current_phase == GamePhase.REROLL and not opening_mode and override_mode:
			game_state.erase("reroll_override_player_id")
			if game_state.has("attack_hint"):
				game_state.erase("attack_hint")
			current_phase = GamePhase.DUST_RISE
		elif current_phase == GamePhase.REROLL and not opening_mode:
			_advance_phase_internal()
		elif current_phase == GamePhase.REROLL and not game_state.has("opening_reroll_pending"):
			current_phase = GamePhase.DUST_RISE
	return events

func _action_finish_reroll(player_id: int) -> Array:
	if current_phase == GamePhase.REROLL and game_state.has("reroll_override_player_id") and int(game_state.get("reroll_override_player_id", 0)) == player_id:
		game_state.erase("reroll_override_player_id")
		current_phase = GamePhase.DUST_RISE
		return [RulesReducerRef.make_event("phase_advanced", {"phase": current_phase})]
	return _action_advance_phase(player_id)

func _get_paid_dust_rise_action_source(p_state: Dictionary) -> String:
	if not bool(p_state.get("_dust_rise_done_this_turn", false)):
		return "normal_paid"
	if int(p_state.get("extra_dust_rise", 0)) > 0:
		return "extra_paid"
	return ""

func _consume_meditation_for_dust_rise(player_id: int, p_state: Dictionary, consumed_dice_ids: Array) -> String:
	if int(p_state.get("free_dust_rise", 0)) > 0 and consumed_dice_ids.is_empty():
		p_state["free_dust_rise"] = int(p_state.get("free_dust_rise", 0)) - 1
		return "free"
	var action_source := _get_paid_dust_rise_action_source(p_state)
	if action_source == "":
		return ""
	var payment_profile := {
		"allowed_zones": ["meditation"],
		"min_count": 1,
		"max_count": 1,
		"exact_by_zone": {"meditation": 1},
		"max_by_zone": {"meditation": 1},
		"auto_finish_on_max": true,
	}
	if not _effect_cost_selection_is_valid(player_id, consumed_dice_ids, payment_profile, true):
		return ""
	if _consume_selected_cost_entries(player_id, consumed_dice_ids, ["meditation"]).size() != 1:
		return ""
	return action_source

func _can_take_dust_rise_action(p_state: Dictionary) -> bool:
	if not bool(p_state.get("_dust_rise_done_this_turn", false)):
		return true
	if int(p_state.get("extra_dust_rise", 0)) > 0:
		return true
	return int(p_state.get("free_dust_rise", 0)) > 0

func _queue_dust_rise_payment_prompt(player_id: int, source_card: String, prompt_label: String, resume_payload: Dictionary, chosen_ids: Array = []) -> bool:
	return _queue_effect_cost_selection_prompt(
		player_id,
		source_card,
		prompt_label,
		{
			"allowed_zones": ["meditation"],
			"min_count": 1,
			"max_count": 1,
			"exact_by_zone": {"meditation": 1},
			"max_by_zone": {"meditation": 1},
			"auto_finish_on_max": true,
			"allow_true_sword": true,
			"allow_stored_dice": true,
		},
		"dust_rise_action",
		resume_payload.duplicate(true),
		chosen_ids
	)

func _perform_dust_rise_activate_after_payment(player_id: int, col_idx: int, side: String, action_source: String) -> Array:
	var events: Array = []
	if not game_state.players.has(player_id) or col_idx < 1 or col_idx > 2:
		return events
	var p_state: Dictionary = game_state.players[player_id]
	var art_state: Dictionary = p_state.artifacts[col_idx - 1]
	if side == "choose" and str(art_state.get("state", "inactive")) == "inactive":
		var effect_id := _enqueue_pending_effect({
			"kind": "artifact_side_choice",
			"player_id": player_id,
			"col_idx": col_idx,
			"action_source": action_source,
		})
		var source_card := _get_player_artifact_clean_id(player_id, col_idx)
		_queue_artifact_side_choice_prompt(player_id, col_idx, effect_id, source_card)
		events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "artifact_side_choice", "player_id": player_id, "col_idx": col_idx}))
		return events
	if str(art_state.get("state", "inactive")) == "inactive":
		art_state["state"] = side
	else:
		if side == "toggle" or side == "":
			art_state["state"] = "right" if str(art_state["state"]) == "left" else "left"
		else:
			art_state["state"] = side
	_skill_logic().on_artifact_activated(player_id, col_idx, str(art_state["state"]), game_state)
	events.append_array(_dispatch_timing(TimingPointRef.DUST_RISE_ACTIVATE, {
		"player_id": player_id,
		"opponent_id": _other_player_id(player_id),
		"artifact_col": col_idx,
	}))
	_finalize_or_defer_dust_rise_action(player_id, {
		"kind": "activate",
		"col_idx": col_idx,
		"side": str(art_state["state"]),
		"action_source": action_source,
	}, events)
	return events

func _perform_dust_rise_charge_after_payment(player_id: int, action_source: String) -> Array:
	var events: Array = []
	if not game_state.players.has(player_id):
		return events
	var p_state: Dictionary = game_state.players[player_id]
	var art_state: Dictionary = p_state.artifacts[2]
	var c3_id := _get_player_artifact_clean_id(player_id, 3)
	var was_active := bool(art_state.get("active", false))
	# 021 是第三列里的特例：active 后继续尘起不会再推进 charge，而是交给 resolver 处理 stacks。
	var is_021_stack_charge := c3_id == "021" and was_active
	if not is_021_stack_charge:
		art_state["charge"] = int(art_state.get("charge", 0)) + 1
	if not bool(art_state.get("active", false)) and int(art_state["charge"]) >= int(art_state.get("req", 0)):
		art_state["active"] = true
	events.append_array(_resolver().resolve_charge(self, player_id, c3_id, was_active))
	_finalize_or_defer_dust_rise_action(player_id, {
		"kind": "charge",
		"charge": int(art_state["charge"]),
		"action_source": action_source,
	}, events)
	return events

func _resume_dust_rise_with_selected_payment(player_id: int, resume_payload: Dictionary, chosen_ids: Array) -> Array:
	var events: Array = []
	if not game_state.players.has(player_id):
		return events
	var p_state: Dictionary = game_state.players[player_id]
	var action_source := _consume_meditation_for_dust_rise(player_id, p_state, chosen_ids)
	if action_source == "":
		return events
	match str(resume_payload.get("action_kind", "")):
		"activate":
			events.append_array(_perform_dust_rise_activate_after_payment(
				player_id,
				int(resume_payload.get("col_idx", 0)),
				str(resume_payload.get("side", "inactive")),
				action_source
			))
		"charge":
			events.append_array(_perform_dust_rise_charge_after_payment(
				player_id,
				action_source
			))
	return events

func _finalize_dust_rise_action_progress(p_state: Dictionary, action_source: String):
	if action_source == "extra_paid" or action_source == "dust_mark":
		p_state["extra_dust_rise"] = max(int(p_state.get("extra_dust_rise", 0)) - 1, 0)
	if bool(p_state.get("dust_mark_manual_end_pending", false)) or bool(p_state.get("has_dust_mark", false)):
		return
	if int(p_state.get("extra_dust_rise", 0)) > 0 or int(p_state.get("free_dust_rise", 0)) > 0:
		return
	if int(p_state.get("extra_dust_rise", 0)) <= 0:
		current_phase = GamePhase.MAIN

func _complete_dust_rise_action(player_id: int, payload: Dictionary, events: Array):
	if not game_state.players.has(player_id):
		return
	var p_state: Dictionary = game_state.players[player_id]
	var action_source := str(payload.get("action_source", "normal_paid"))
	if action_source == "normal_paid":
		p_state["_dust_rise_done_this_turn"] = true
	match str(payload.get("kind", "")):
		"activate":
			var col_idx := int(payload.get("col_idx", 0))
			var side := str(payload.get("side", "inactive"))
			_append_history("dust_rise_activate", {"player": player_id, "col_idx": col_idx, "side": side})
			events.append(RulesReducerRef.make_event("dust_rise_activate", {"player_id": player_id, "col_idx": col_idx, "side": side}))
		"charge":
			var charge := int(payload.get("charge", p_state.artifacts[2].get("charge", 0)))
			_append_history("dust_rise_charge", {"player": player_id, "charge": charge})
			events.append(RulesReducerRef.make_event("dust_rise_charge", {"player_id": player_id, "charge": charge}))
	_finalize_dust_rise_action_progress(p_state, action_source)
	p_state.erase("_pending_dust_rise_finalize")
	check_game_over()

func _finalize_or_defer_dust_rise_action(player_id: int, payload: Dictionary, events: Array):
	var finalize_payload: Dictionary = payload.duplicate(true)
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		game_state.players[player_id]["_pending_dust_rise_finalize"] = finalize_payload
		return
	_complete_dust_rise_action(player_id, finalize_payload, events)

func _flush_pending_dust_rise_finalize(events: Array):
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return
	for pid_variant in game_state.players.keys():
		var pid := int(pid_variant)
		var p_state: Dictionary = game_state.players[pid]
		if not p_state.has("_pending_dust_rise_finalize"):
			continue
		var finalize_payload: Dictionary = p_state.get("_pending_dust_rise_finalize", {}).duplicate(true)
		if finalize_payload.is_empty():
			p_state.erase("_pending_dust_rise_finalize")
			continue
		_complete_dust_rise_action(pid, finalize_payload, events)

func _action_dust_rise_activate_side(player_id: int, col_idx: int, side: String, consumed_dice_ids: Array) -> Array:
	var events: Array = []
	_set_current_timing(TimingPointRef.DUST_RISE_ACTIVATE)
	if col_idx == 3:
		return _action_dust_rise_charge(player_id, consumed_dice_ids)
	if player_id != active_player_id or current_phase != GamePhase.DUST_RISE:
		return events
	var p_state: Dictionary = game_state.players[player_id]
	if not _can_take_dust_rise_action(p_state):
		return events
	var action_source := _consume_meditation_for_dust_rise(player_id, p_state, consumed_dice_ids)
	if action_source != "":
		return _perform_dust_rise_activate_after_payment(player_id, col_idx, side, action_source)
	var source_card := _get_player_artifact_clean_id(player_id, col_idx)
	if _queue_dust_rise_payment_prompt(
		player_id,
		source_card,
		"尘起：选择 1 枚冥想骰支付本次行动",
		{
			"player_id": player_id,
			"action_kind": "activate",
			"col_idx": col_idx,
			"side": side,
		},
		consumed_dice_ids.duplicate(true)
	):
		events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "effect_die_selection", "player_id": player_id}))
		return events
	return events

func _action_dust_rise_charge(player_id: int, consumed_dice_ids: Array) -> Array:
	var events: Array = []
	_set_current_timing(TimingPointRef.DUST_RISE_CHARGE)
	if player_id != active_player_id or current_phase != GamePhase.DUST_RISE:
		return events
	var p_state: Dictionary = game_state.players[player_id]
	if not _can_take_dust_rise_action(p_state):
		return events
	if bool(p_state.get("ultimate_used", false)):
		return events
	var art_state: Dictionary = p_state.artifacts[2]
	var c3_id := _get_player_artifact_clean_id(player_id, 3)
	var was_active := bool(art_state.get("active", false))
	if bool(art_state.get("active", false)) and c3_id != "021":
		return events
	if c3_id == "021" and was_active and int(art_state.get("stacks", 0)) >= 5:
		return events
	var action_source := _consume_meditation_for_dust_rise(player_id, p_state, consumed_dice_ids)
	if action_source != "":
		return _perform_dust_rise_charge_after_payment(player_id, action_source)
	if _queue_dust_rise_payment_prompt(
		player_id,
		c3_id,
		"尘起：选择 1 枚冥想骰为必杀式充能",
		{
			"player_id": player_id,
			"action_kind": "charge",
		},
		consumed_dice_ids.duplicate(true)
	):
		events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "effect_die_selection", "player_id": player_id}))
		return events
	return events

func _action_dust_rise_skip(player_id: int) -> Array:
	var events: Array = []
	_set_current_timing(TimingPointRef.DUST_RISE_SKIP)
	if player_id != active_player_id or current_phase != GamePhase.DUST_RISE:
		return events
	if game_state.players.has(player_id):
		game_state.players[player_id]["dust_mark_manual_end_pending"] = false
	dust_fall_count += 1
	current_phase = GamePhase.MAIN
	_dispatch_timing(TimingPointRef.DUST_RISE_SKIP, {"player_id": player_id, "opponent_id": _other_player_id(player_id)})
	events.append(RulesReducerRef.make_event("dust_rise_skip", {"player_id": player_id, "dust_fall": dust_fall_count}))
	_append_history("dust_rise_skip", {"player": player_id, "dust_fall_count": dust_fall_count})
	check_game_over()
	return events

func _action_use_dust_mark(player_id: int) -> Array:
	var events: Array = []
	if player_id != active_player_id or current_phase != GamePhase.DUST_RISE:
		return events
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return events
	var p_state: Dictionary = game_state.players[player_id]
	if bool(p_state.get("has_dust_mark", false)):
		p_state["has_dust_mark"] = false
		p_state["extra_dust_rise"] = int(p_state.get("extra_dust_rise", 0)) + 1
		p_state["dust_mark_manual_end_pending"] = true
		events.append(RulesReducerRef.make_event("dust_mark_used", {"player_id": player_id}))
		if _queue_dust_mark_artifact_prompt(player_id):
			events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "dust_mark_artifact_choice", "player_id": player_id}))
	return events

func _action_use_skill(player_id: int, artifact_col: int, consumed_dice_ids: Array) -> Array:
	var events: Array = []
	if player_id != active_player_id or current_phase != GamePhase.MAIN:
		return events
	if game_state.has("pending_attacks") and not game_state.pending_attacks.is_empty():
		return events
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return events
	if not game_state.players.has(player_id):
		return events
	if artifact_col < 1 or artifact_col > 3:
		return events
	var p_state: Dictionary = game_state.players[player_id]
	if artifact_col == 3:
		if bool(p_state.get("ultimate_used", false)):
			return events
	else:
		if _is_startup_used_this_turn(player_id, artifact_col):
			return events
	return _resolve_skill_use(player_id, artifact_col, consumed_dice_ids)

func _resolve_attack_with_selected_entries(player_id: int, attack_dice_ids: Array) -> Array:
	var events: Array = []
	if player_id != active_player_id or current_phase != GamePhase.MAIN:
		return events
	if game_state.has("pending_attacks") and not game_state.pending_attacks.is_empty():
		return events
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return events
	var p_state: Dictionary = game_state.players[player_id]
	events.append_array(_dispatch_timing(TimingPointRef.ATTACK_DECLARE, {"player_id": player_id, "opponent_id": _other_player_id(player_id), "attack_dice_ids": attack_dice_ids.duplicate(true)}))
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return events
	var attacks_to_add: Array = []
	var attack_entries: Array = _build_attack_use_entries(player_id, attack_dice_ids)
	if attack_entries.size() != attack_dice_ids.size():
		return events
	for attack_entry_variant in attack_entries:
		var attack_entry: Dictionary = attack_entry_variant
		attacks_to_add.append({
			"id": int(attack_entry.get("die", {}).get("id", -1)),
			"val": int(attack_entry.get("die", {}).get("val", 0)),
			"zone": str(attack_entry.get("zone", "")),
			"is_virtual": str(attack_entry.get("kind", "")) == "virtual",
		})
	if attacks_to_add.is_empty() and not bool(p_state.get("allow_attack_without_dice", false)):
		return events
	var removed_entries: Array = _consume_selected_cost_entries(player_id, attack_dice_ids)
	if removed_entries.size() != attack_dice_ids.size():
		return events
	if not game_state.has("pending_attacks"):
		game_state["pending_attacks"] = []
	var hint_texts: Array = _skill_logic().collect_attack_damage_hints(player_id, game_state)
	var base_buff := int(_skill_logic().compute_attack_damage_bonus(player_id, game_state))
	var def_mode: String = str(_skill_logic().allow_defense_zone_for_attack(player_id, game_state))
	var physical_attack_count := 0
	for entry in attacks_to_add:
		var raw_val := int(entry["val"])
		var use_val := int(_skill_logic().modify_attack_value(player_id, raw_val, game_state))
		var dmg := use_val + base_buff
		var mod: Dictionary = _skill_logic().on_attack_created(player_id, dmg, use_val, game_state)
		if str(mod.get("hint", "")) != "":
			hint_texts.append(str(mod.get("hint", "")))
		game_state.pending_attacks.append({
			"attacker": player_id,
			"damage": int(mod.get("damage", dmg)),
			"unblockable": bool(mod.get("unblockable", false)),
			"die_val": int(mod.get("die_val", use_val)),
			"defense_zone": def_mode,
			"die_id": int(entry.get("id", -1)),
			"is_virtual": bool(entry.get("is_virtual", false)),
		})
		if not bool(entry.get("is_virtual", false)):
			physical_attack_count += 1
		var attack_index: int = game_state.pending_attacks.size() - 1
		events.append_array(_dispatch_timing(TimingPointRef.ATTACK_CREATED, {
			"player_id": player_id,
			"opponent_id": _other_player_id(player_id),
			"count": attacks_to_add.size(),
			"attack_index": attack_index,
			"attack": game_state.pending_attacks[attack_index].duplicate(true),
			"die_id": int(entry.get("id", -1)),
			"die_val": int(mod.get("die_val", use_val)),
		}))
	if physical_attack_count > 0 and _get_player_artifact_clean_id(player_id, 3) == "027" and not _get_027_stored_dice(player_id).is_empty():
		p_state["027_pending_attack_triggers"] = int(p_state.get("027_pending_attack_triggers", 0)) + physical_attack_count
	if hint_texts.size() > 0:
		game_state["attack_hint"] = {"player": player_id, "text": " | ".join(hint_texts)}
	elif game_state.has("attack_hint"):
		game_state.erase("attack_hint")
	_append_history("attack_created", {"player": player_id, "count": attacks_to_add.size(), "defense_zone": def_mode})
	events.append(RulesReducerRef.make_event("attack_created", {"player_id": player_id, "count": attacks_to_add.size()}))
	return events

func _action_attack(player_id: int, attack_dice_ids: Array) -> Array:
	var events: Array = []
	if player_id != active_player_id or current_phase != GamePhase.MAIN:
		return events
	if game_state.has("pending_attacks") and not game_state.pending_attacks.is_empty():
		return events
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return events
	if _can_begin_true_sword(player_id, attack_dice_ids) or _can_use_stored_034_dice(player_id):
		if _queue_attack_use_prompt(player_id, attack_dice_ids.duplicate(true)):
			events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "attack_use_selection", "player_id": player_id}))
			return events
	return _resolve_attack_with_selected_entries(player_id, attack_dice_ids)

func _resolve_defense_with_selection(player_id: int, current_attack: Dictionary, defend_selection = -1) -> Array:
	var events: Array = []
	var atk_id := int(current_attack.get("attacker", 0))
	var defense_zone := str(current_attack.get("defense_zone", "defense"))
	if _has_explicit_die_selection(defend_selection) and not bool(current_attack.get("unblockable", false)):
		var selected_entries: Array = _build_defense_use_entries(player_id, [defend_selection], defense_zone)
		if selected_entries.size() == 1:
			var selected_entry: Dictionary = selected_entries[0]
			events.append_array(_dispatch_timing(TimingPointRef.DEFENSE_CHECK, {
				"player_id": player_id,
				"opponent_id": atk_id,
				"attack": current_attack.duplicate(true),
				"defend_dice_id": int(selected_entry.get("die", {}).get("id", -1)),
				"defend_die_val": int(selected_entry.get("die", {}).get("val", 0)),
				"defense_zone": defense_zone,
				"defend_selection": defend_selection if not (defend_selection is Dictionary) else defend_selection.duplicate(true),
			}))
			if game_state.has("prompts") and not game_state.prompts.is_empty():
				return events
	events.append_array(_resolve_defense_after_check(player_id, current_attack, defend_selection))
	return events

func _action_defend(player_id: int, defend_dice_id: int) -> Array:
	var events: Array = []
	if not game_state.has("pending_attacks") or game_state.pending_attacks.is_empty():
		return events
	if game_state.has("prompts") and not game_state.prompts.is_empty():
		return events
	var current_attack: Dictionary = game_state.pending_attacks[0]
	if player_id == int(current_attack.attacker):
		return events
	if defend_dice_id == -1 and not bool(current_attack.get("unblockable", false)) and (_can_begin_true_sword(player_id, []) or _can_use_stored_034_dice(player_id)):
		if _queue_defense_use_prompt(player_id, current_attack, []):
			events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "defense_use_selection", "player_id": player_id}))
			return events
	return _resolve_defense_with_selection(player_id, current_attack, defend_dice_id)

func _action_prompt_response(player_id: int, choice, selection: Array) -> Array:
	var events: Array = []
	if not game_state.has("prompts") or game_state.prompts.is_empty():
		return events
	var prompt: Dictionary = game_state.prompts[0]
	if int(prompt.get("player_id", prompt.get("player", 0))) != player_id:
		return events
	prompt = _pop_prompt()
	var should_insert_attacker_settlement := false
	match str(prompt.get("kind", "")):
		"raincut_move":
			var p_state: Dictionary = game_state.players[player_id]
			var val := int(prompt.get("context", {}).get("die_val", prompt.get("die_val", 0)))
			if choice == "defense" or choice == "meditation":
				p_state.dice_id_counter += 1
				p_state.dice[String(choice)].append({"id": p_state.dice_id_counter, "val": val})
				p_state["_last_new_dice"] = [p_state.dice_id_counter]
				events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "raincut_move", "choice": choice}))
			should_insert_attacker_settlement = true
		"dust_mark_artifact_choice":
			var context_dust_mark: Dictionary = prompt.get("context", {})
			var effect_id_dust_mark := str(context_dust_mark.get("effect_id", ""))
			var effect_dust_mark := _take_pending_effect(effect_id_dust_mark)
			if not effect_dust_mark.is_empty():
				var parts_dust_mark := str(choice).split(":")
				if parts_dust_mark.size() == 2 and parts_dust_mark[0] == "dust_mark_col":
					var col_idx_dust_mark := int(parts_dust_mark[1])
					if col_idx_dust_mark == 3:
						if _can_free_charge_ultimate_in_dust_rise(player_id):
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "dust_mark_artifact_choice",
								"choice": choice,
							}))
							events.append_array(_perform_dust_rise_charge_after_payment(player_id, "dust_mark"))
						elif _queue_dust_mark_artifact_prompt(player_id):
							events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "dust_mark_artifact_choice", "player_id": player_id}))
					elif col_idx_dust_mark == 1 or col_idx_dust_mark == 2:
						var source_card_dust_mark := _get_player_artifact_clean_id(player_id, col_idx_dust_mark)
						var side_effect_id_dust_mark := _enqueue_pending_effect({
							"kind": "artifact_side_choice",
							"player_id": player_id,
							"col_idx": col_idx_dust_mark,
							"action_source": "dust_mark",
						})
						_queue_artifact_side_choice_prompt_for_dust_mark(player_id, col_idx_dust_mark, side_effect_id_dust_mark, source_card_dust_mark)
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "dust_mark_artifact_choice",
							"choice": choice,
						}))
						events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "artifact_side_choice", "player_id": player_id, "col_idx": col_idx_dust_mark}))
					elif _queue_dust_mark_artifact_prompt(player_id):
						events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "dust_mark_artifact_choice", "player_id": player_id}))
				elif _queue_dust_mark_artifact_prompt(player_id):
					events.append(RulesReducerRef.make_event("prompt_requested", {"kind": "dust_mark_artifact_choice", "player_id": player_id}))
		"artifact_side_choice":
			var context: Dictionary = prompt.get("context", {})
			var effect_id := str(context.get("effect_id", ""))
			var effect := _take_pending_effect(effect_id)
			if not effect.is_empty():
				var col_idx := int(effect.get("col_idx", int(context.get("col_idx", 0))))
				var p_state: Dictionary = game_state.players[player_id]
				var art_state: Dictionary = p_state.artifacts[col_idx - 1]
				if choice == "left" or choice == "right":
					art_state["state"] = str(choice)
					_skill_logic().on_artifact_activated(player_id, col_idx, str(art_state["state"]), game_state)
					events.append_array(_dispatch_timing(TimingPointRef.DUST_RISE_ACTIVATE, {
						"player_id": player_id,
						"opponent_id": _other_player_id(player_id),
						"artifact_col": col_idx,
					}))
					_finalize_or_defer_dust_rise_action(player_id, {
						"kind": "activate",
						"col_idx": col_idx,
						"side": str(art_state["state"]),
						"action_source": str(effect.get("action_source", "normal_paid")),
					}, events)
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "artifact_side_choice", "choice": choice}))
		"effect_confirmation":
			var context_confirm: Dictionary = prompt.get("context", {})
			var effect_id_confirm := str(context_confirm.get("effect_id", ""))
			var effect_confirm := _take_pending_effect(effect_id_confirm)
			if not effect_confirm.is_empty():
				var resume_kind := str(effect_confirm.get("resume_kind", ""))
				var resume_payload: Dictionary = effect_confirm.get("resume_payload", {}).duplicate(true)
				if choice == "confirm":
					match resume_kind:
						"timing_effect":
							var effect_spec_confirm: Dictionary = resume_payload.get("effect_spec", {}).duplicate(true)
							var effect_context_confirm: Dictionary = resume_payload.get("context", {}).duplicate(true)
							effect_context_confirm["confirmed"] = true
							events.append_array(_resolver().resolve_effect(self, effect_spec_confirm, effect_context_confirm))
						"startup":
							var startup_context_confirm: Dictionary = resume_payload.get("context", {}).duplicate(true)
							startup_context_confirm["confirmed"] = true
							events.append_array(_resolver().resolve_startup(
								self,
								int(effect_confirm.get("player_id", player_id)),
								str(effect_confirm.get("card_id", "")),
								str(effect_confirm.get("slot", "")),
								resume_payload.get("consumed_vals", []).duplicate(),
								startup_context_confirm
							))
						"charge":
							var charge_context_confirm: Dictionary = resume_payload.get("context", {}).duplicate(true)
							charge_context_confirm["confirmed"] = true
							events.append_array(_resolver().resolve_charge(
								self,
								int(effect_confirm.get("player_id", player_id)),
								str(effect_confirm.get("card_id", "")),
								bool(resume_payload.get("was_active", false)),
								charge_context_confirm
							))
						"ultimate":
							var ultimate_context_confirm: Dictionary = resume_payload.get("context", {}).duplicate(true)
							ultimate_context_confirm["confirmed"] = true
							events.append_array(_resolver().resolve_ultimate(
								self,
								int(effect_confirm.get("player_id", player_id)),
								str(effect_confirm.get("card_id", "")),
								resume_payload.get("consumed_vals", []).duplicate(),
								ultimate_context_confirm
							))
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "effect_confirmation",
						"effect_kind": str(effect_confirm.get("effect_kind", "")),
						"card_id": str(effect_confirm.get("card_id", "")),
						"choice": "confirm",
					}))
				else:
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "effect_confirmation",
						"effect_kind": str(effect_confirm.get("effect_kind", "")),
						"card_id": str(effect_confirm.get("card_id", "")),
						"choice": "skip",
					}))
		"effect_die_selection":
			var context_cost_select: Dictionary = prompt.get("context", {})
			var effect_id_cost_select := str(context_cost_select.get("effect_id", ""))
			var effect_cost_select := _take_pending_effect(effect_id_cost_select)
			if not effect_cost_select.is_empty():
				var chosen_ids_cost_select: Array = effect_cost_select.get("chosen_ids", []).duplicate(true)
				var selection_profile: Dictionary = effect_cost_select.get("selection_profile", {}).duplicate(true)
				if choice == "effect_cost_finish":
					if _effect_cost_selection_is_valid(player_id, chosen_ids_cost_select, selection_profile, true):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "effect_die_selection",
							"choice": "finish",
							"chosen_count": chosen_ids_cost_select.size(),
						}))
						events.append_array(_resume_effect_with_selected_dice(player_id, effect_cost_select, chosen_ids_cost_select))
				elif choice == "effect_cost_true_sword":
					if _queue_true_sword_prompt(
						player_id,
						str(effect_cost_select.get("source_card", "")),
						"effect_die_selection",
						effect_cost_select.duplicate(true),
						chosen_ids_cost_select,
						selection_profile
					):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "effect_die_selection",
							"choice": choice,
							"chosen_count": chosen_ids_cost_select.size(),
						}))
				else:
					var parts_cost_select := str(choice).split(":")
					if parts_cost_select.size() == 3 and parts_cost_select[0] == "effect_cost":
						var zone_cost_select: String = str(parts_cost_select[1])
						var die_id_cost_select: int = int(parts_cost_select[2])
						var die_entry_cost_select: Dictionary = _find_die_entry(player_id, die_id_cost_select)
						if not die_entry_cost_select.is_empty() and str(die_entry_cost_select.get("zone", "")) == zone_cost_select and not _selection_uses_source_die(chosen_ids_cost_select, die_id_cost_select):
							chosen_ids_cost_select.append(die_id_cost_select)
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "effect_die_selection",
								"choice": choice,
								"chosen_count": chosen_ids_cost_select.size(),
							}))
							events.append_array(_queue_or_finalize_effect_cost_prompt(
								player_id,
								effect_cost_select,
								chosen_ids_cost_select
							))
					elif parts_cost_select.size() == 2 and parts_cost_select[0] == "effect_cost_store":
						var store_index_cost_select := int(parts_cost_select[1])
						if not _selection_uses_store_index(chosen_ids_cost_select, store_index_cost_select):
							var stored_selection_cost_select: Dictionary = _make_stored_die_selection(player_id, store_index_cost_select)
							if not stored_selection_cost_select.is_empty():
								chosen_ids_cost_select.append(stored_selection_cost_select)
								events.append(RulesReducerRef.make_event("prompt_resolved", {
									"kind": "effect_die_selection",
									"choice": choice,
									"chosen_count": chosen_ids_cost_select.size(),
								}))
								events.append_array(_queue_or_finalize_effect_cost_prompt(
									player_id,
									effect_cost_select,
									chosen_ids_cost_select
								))
		"effect_target_selection":
			var context_target_select: Dictionary = prompt.get("context", {})
			var effect_id_target_select := str(context_target_select.get("effect_id", ""))
			var effect_target_select := _take_pending_effect(effect_id_target_select)
			if not effect_target_select.is_empty():
				var chosen_ids_target_select: Array = effect_target_select.get("chosen_ids", []).duplicate()
				var selection_profile_target: Dictionary = effect_target_select.get("selection_profile", {}).duplicate(true)
				var target_player_id_target: int = int(effect_target_select.get("target_player_id", 0))
				if choice == "effect_target_finish":
					if _effect_target_selection_is_valid(target_player_id_target, chosen_ids_target_select, selection_profile_target, true):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "effect_target_selection",
							"choice": "finish",
							"chosen_count": chosen_ids_target_select.size(),
						}))
						events.append_array(_resume_effect_with_selected_dice(player_id, effect_target_select, chosen_ids_target_select))
					else:
						_queue_effect_target_selection_prompt(
							player_id,
							target_player_id_target,
							str(effect_target_select.get("source_card", "")),
							str(effect_target_select.get("prompt_label", "")),
							selection_profile_target,
							str(effect_target_select.get("resume_kind", "")),
							effect_target_select.get("resume_payload", {}).duplicate(true),
							chosen_ids_target_select
						)
				else:
					var parts_target_select := str(choice).split(":")
					if parts_target_select.size() == 3 and parts_target_select[0] == "effect_target":
						var zone_target_select: String = str(parts_target_select[1])
						var die_id_target_select: int = int(parts_target_select[2])
						var die_entry_target_select: Dictionary = _find_die_entry(target_player_id_target, die_id_target_select)
						if not die_entry_target_select.is_empty() and str(die_entry_target_select.get("zone", "")) == zone_target_select and not chosen_ids_target_select.has(die_id_target_select):
							var tentative_ids_target_select: Array = chosen_ids_target_select.duplicate(true)
							tentative_ids_target_select.append(die_id_target_select)
							if not _effect_target_selection_is_valid(target_player_id_target, tentative_ids_target_select, selection_profile_target, false):
								_queue_effect_target_selection_prompt(
									player_id,
									target_player_id_target,
									str(effect_target_select.get("source_card", "")),
									str(effect_target_select.get("prompt_label", "")),
									selection_profile_target,
									str(effect_target_select.get("resume_kind", "")),
									effect_target_select.get("resume_payload", {}).duplicate(true),
									chosen_ids_target_select
								)
							else:
								chosen_ids_target_select = tentative_ids_target_select
								var should_auto_finish_target: bool = bool(selection_profile_target.get("auto_finish_on_max", true))
								var reached_max_target: bool = chosen_ids_target_select.size() >= int(selection_profile_target.get("max_count", chosen_ids_target_select.size()))
								if should_auto_finish_target and reached_max_target and _effect_target_selection_is_valid(target_player_id_target, chosen_ids_target_select, selection_profile_target, true):
									events.append(RulesReducerRef.make_event("prompt_resolved", {
										"kind": "effect_target_selection",
										"choice": choice,
										"chosen_count": chosen_ids_target_select.size(),
									}))
									events.append_array(_resume_effect_with_selected_dice(player_id, effect_target_select, chosen_ids_target_select))
								elif _queue_effect_target_selection_prompt(
									player_id,
									target_player_id_target,
									str(effect_target_select.get("source_card", "")),
									str(effect_target_select.get("prompt_label", "")),
									selection_profile_target,
									str(effect_target_select.get("resume_kind", "")),
									effect_target_select.get("resume_payload", {}).duplicate(true),
									chosen_ids_target_select
								):
									events.append(RulesReducerRef.make_event("prompt_resolved", {
										"kind": "effect_target_selection",
										"choice": choice,
										"chosen_count": chosen_ids_target_select.size(),
									}))
								elif _effect_target_selection_is_valid(target_player_id_target, chosen_ids_target_select, selection_profile_target, true):
									events.append(RulesReducerRef.make_event("prompt_resolved", {
										"kind": "effect_target_selection",
										"choice": choice,
										"chosen_count": chosen_ids_target_select.size(),
									}))
									events.append_array(_resume_effect_with_selected_dice(player_id, effect_target_select, chosen_ids_target_select))
						else:
							_queue_effect_target_selection_prompt(
								player_id,
								target_player_id_target,
								str(effect_target_select.get("source_card", "")),
								str(effect_target_select.get("prompt_label", "")),
								selection_profile_target,
								str(effect_target_select.get("resume_kind", "")),
								effect_target_select.get("resume_payload", {}).duplicate(true),
								chosen_ids_target_select
							)
					else:
						_queue_effect_target_selection_prompt(
							player_id,
							target_player_id_target,
							str(effect_target_select.get("source_card", "")),
							str(effect_target_select.get("prompt_label", "")),
							selection_profile_target,
							str(effect_target_select.get("resume_kind", "")),
							effect_target_select.get("resume_payload", {}).duplicate(true),
							chosen_ids_target_select
						)
		"startup_cost_selection":
			var context_cost: Dictionary = prompt.get("context", {})
			var effect_id_cost := str(context_cost.get("effect_id", ""))
			var effect_cost := _take_pending_effect(effect_id_cost)
			if not effect_cost.is_empty():
				var artifact_col_cost := int(effect_cost.get("artifact_col", 0))
				var card_id_cost := str(effect_cost.get("card_id", ""))
				var side_cost := str(effect_cost.get("side", ""))
				var chosen_ids_cost: Array = effect_cost.get("chosen_ids", []).duplicate(true)
				if choice == "startup_cost_finish":
					var finish_profile: Dictionary = _get_startup_cost_profile(card_id_cost, side_cost, player_id)
					if _startup_cost_selection_is_valid(player_id, chosen_ids_cost, finish_profile, true):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "startup_cost_selection",
							"artifact_col": artifact_col_cost,
							"chosen_count": chosen_ids_cost.size(),
						}))
						events.append_array(_resolve_skill_use(player_id, artifact_col_cost, chosen_ids_cost))
				elif choice == "startup_cost_true_sword":
					var startup_profile: Dictionary = _get_startup_cost_profile(card_id_cost, side_cost, player_id)
					if _queue_true_sword_prompt(
						player_id,
						card_id_cost,
						"startup_cost_selection",
						effect_cost.duplicate(true),
						chosen_ids_cost,
						startup_profile
					):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "startup_cost_selection",
							"artifact_col": artifact_col_cost,
							"choice": choice,
							"chosen_count": chosen_ids_cost.size(),
						}))
				else:
					var parts_cost := str(choice).split(":")
					if parts_cost.size() == 3 and parts_cost[0] == "startup_cost":
						var zone_cost := str(parts_cost[1])
						var die_id_cost := int(parts_cost[2])
						var die_entry_cost: Dictionary = _find_die_entry(player_id, die_id_cost)
						if not die_entry_cost.is_empty() and str(die_entry_cost.get("zone", "")) == zone_cost and not _selection_uses_source_die(chosen_ids_cost, die_id_cost):
							chosen_ids_cost.append(die_id_cost)
							events.append_array(_queue_or_finalize_startup_cost_prompt(
								player_id,
								artifact_col_cost,
								card_id_cost,
								side_cost,
								chosen_ids_cost
							))
					elif parts_cost.size() == 2 and parts_cost[0] == "startup_cost_store":
						var store_index_cost := int(parts_cost[1])
						if not _selection_uses_store_index(chosen_ids_cost, store_index_cost):
							var stored_selection_cost: Dictionary = _make_stored_die_selection(player_id, store_index_cost)
							if not stored_selection_cost.is_empty():
								chosen_ids_cost.append(stored_selection_cost)
								events.append_array(_queue_or_finalize_startup_cost_prompt(
									player_id,
									artifact_col_cost,
									card_id_cost,
									side_cost,
									chosen_ids_cost
								))
		"attack_use_selection":
			var context_attack_use: Dictionary = prompt.get("context", {})
			var effect_id_attack_use := str(context_attack_use.get("effect_id", ""))
			var effect_attack_use := _take_pending_effect(effect_id_attack_use)
			if not effect_attack_use.is_empty():
				var chosen_ids_attack_use: Array = effect_attack_use.get("chosen_ids", []).duplicate(true)
				if choice == "attack_use_cancel":
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "attack_use_selection",
						"choice": "cancel",
					}))
				elif choice == "attack_use_finish":
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "attack_use_selection",
						"choice": "finish",
						"chosen_count": chosen_ids_attack_use.size(),
					}))
					events.append_array(_resolve_attack_with_selected_entries(player_id, chosen_ids_attack_use))
				elif choice == "attack_use_true_sword":
					if _queue_true_sword_prompt(
						player_id,
						_get_player_artifact_clean_id(player_id, 1),
						"attack_use_selection",
						effect_attack_use.duplicate(true),
						chosen_ids_attack_use,
						{"allowed_zones": ["attack"], "min_count": 1, "max_count": 1}
					):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "attack_use_selection",
							"choice": choice,
							"chosen_count": chosen_ids_attack_use.size(),
						}))
				else:
					var parts_attack_use := str(choice).split(":")
					if parts_attack_use.size() == 3 and parts_attack_use[0] == "attack_use":
						var zone_attack_use := str(parts_attack_use[1])
						var die_id_attack_use := int(parts_attack_use[2])
						var die_entry_attack_use: Dictionary = _find_die_entry(player_id, die_id_attack_use)
						if not die_entry_attack_use.is_empty() and str(die_entry_attack_use.get("zone", "")) == zone_attack_use and not _selection_uses_source_die(chosen_ids_attack_use, die_id_attack_use):
							chosen_ids_attack_use.append(die_id_attack_use)
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "attack_use_selection",
								"choice": choice,
								"chosen_count": chosen_ids_attack_use.size(),
							}))
							events.append_array(_queue_or_finalize_attack_use_prompt(
								player_id,
								effect_attack_use,
								chosen_ids_attack_use
							))
					elif parts_attack_use.size() == 2 and parts_attack_use[0] == "attack_use_store":
						var store_index_attack_use := int(parts_attack_use[1])
						if not _selection_uses_store_index(chosen_ids_attack_use, store_index_attack_use):
							var stored_selection_attack_use: Dictionary = _make_stored_die_selection(player_id, store_index_attack_use)
							if not stored_selection_attack_use.is_empty():
								chosen_ids_attack_use.append(stored_selection_attack_use)
								events.append(RulesReducerRef.make_event("prompt_resolved", {
									"kind": "attack_use_selection",
									"choice": choice,
									"chosen_count": chosen_ids_attack_use.size(),
								}))
								events.append_array(_queue_or_finalize_attack_use_prompt(
									player_id,
									effect_attack_use,
									chosen_ids_attack_use
								))
		"defense_use_selection":
			var context_defense_use: Dictionary = prompt.get("context", {})
			var effect_id_defense_use := str(context_defense_use.get("effect_id", ""))
			var effect_defense_use := _take_pending_effect(effect_id_defense_use)
			if not effect_defense_use.is_empty():
				var chosen_ids_defense_use: Array = effect_defense_use.get("chosen_ids", []).duplicate(true)
				if choice == "defense_use_skip":
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "defense_use_selection",
						"choice": "skip",
					}))
					events.append_array(_resolve_defense_with_selection(
						player_id,
						effect_defense_use.get("attack", {}).duplicate(true),
						-1
					))
				elif choice == "defense_use_true_sword":
					if _queue_true_sword_prompt(
						player_id,
						_get_player_artifact_clean_id(player_id, 1),
						"defense_use_selection",
						effect_defense_use.duplicate(true),
						chosen_ids_defense_use,
						{"allowed_zones": [str(effect_defense_use.get("defense_zone", "defense"))], "min_count": 1, "max_count": 1}
					):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "defense_use_selection",
							"choice": choice,
						}))
				else:
					var parts_defense_use := str(choice).split(":")
					if parts_defense_use.size() == 3 and parts_defense_use[0] == "defense_use":
						var zone_defense_use := str(parts_defense_use[1])
						var die_id_defense_use := int(parts_defense_use[2])
						var die_entry_defense_use: Dictionary = _find_die_entry(player_id, die_id_defense_use)
						if not die_entry_defense_use.is_empty() and str(die_entry_defense_use.get("zone", "")) == zone_defense_use:
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "defense_use_selection",
								"choice": choice,
							}))
							events.append_array(_resolve_defense_with_selection(
								player_id,
								effect_defense_use.get("attack", {}).duplicate(true),
								die_id_defense_use
							))
					elif parts_defense_use.size() == 2 and parts_defense_use[0] == "defense_use_store":
						var store_index_defense_use := int(parts_defense_use[1])
						var stored_selection_defense_use: Dictionary = _make_stored_die_selection(player_id, store_index_defense_use)
						if not stored_selection_defense_use.is_empty():
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "defense_use_selection",
								"choice": choice,
							}))
							events.append_array(_resolve_defense_with_selection(
								player_id,
								effect_defense_use.get("attack", {}).duplicate(true),
								stored_selection_defense_use
							))
		"true_sword_selection":
			var context_true_sword: Dictionary = prompt.get("context", {})
			var effect_id_true_sword := str(context_true_sword.get("effect_id", ""))
			var effect_true_sword := _take_pending_effect(effect_id_true_sword)
			if not effect_true_sword.is_empty():
				var selection_kind_true := str(effect_true_sword.get("selection_kind", ""))
				var parent_effect_true: Dictionary = effect_true_sword.get("parent_effect", {}).duplicate(true)
				var chosen_ids_true: Array = effect_true_sword.get("chosen_ids", []).duplicate(true)
				var selection_profile_true: Dictionary = effect_true_sword.get("selection_profile", {}).duplicate(true)
				var source_ids_true: Array = effect_true_sword.get("source_ids", []).duplicate()
				if choice == "true_sword_cancel":
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "true_sword_selection",
						"choice": "cancel",
					}))
					events.append_array(_continue_true_sword_parent_selection(
						player_id,
						selection_kind_true,
						parent_effect_true,
						chosen_ids_true
					))
				else:
					var parts_true_sword := str(choice).split(":")
					if parts_true_sword.size() == 2 and parts_true_sword[0] == "true_sword_source":
						var source_id_true := int(parts_true_sword[1])
						if not _selection_uses_source_die(chosen_ids_true, source_id_true) and not source_ids_true.has(source_id_true):
							var source_entry_true: Dictionary = _find_die_entry(player_id, source_id_true)
							if not source_entry_true.is_empty():
								source_ids_true.append(source_id_true)
								events.append(RulesReducerRef.make_event("prompt_resolved", {
									"kind": "true_sword_selection",
									"choice": choice,
									"chosen_count": source_ids_true.size(),
								}))
								if not _queue_true_sword_prompt(
									player_id,
									str(effect_true_sword.get("source_card", "")),
									selection_kind_true,
									parent_effect_true,
									chosen_ids_true,
									selection_profile_true,
									source_ids_true
								):
									events.append_array(_continue_true_sword_parent_selection(
										player_id,
										selection_kind_true,
										parent_effect_true,
										chosen_ids_true
									))
					elif parts_true_sword.size() == 2 and parts_true_sword[0] == "true_sword_zone":
						var zone_true := str(parts_true_sword[1])
						if _can_add_true_sword_zone(player_id, chosen_ids_true, selection_profile_true, zone_true, source_ids_true, selection_kind_true):
							chosen_ids_true.append(_make_true_sword_virtual_entry(source_ids_true, zone_true))
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "true_sword_selection",
								"choice": choice,
								"chosen_count": chosen_ids_true.size(),
							}))
							events.append_array(_continue_true_sword_parent_selection(
								player_id,
								selection_kind_true,
								parent_effect_true,
								chosen_ids_true
							))
		"014_activation":
			var context_014: Dictionary = prompt.get("context", {})
			var effect_id_014 := str(context_014.get("effect_id", ""))
			var effect_014 := _take_pending_effect(effect_id_014)
			if not effect_014.is_empty():
				var side_014 := str(effect_014.get("side", "left"))
				var chosen_ids_014: Array = effect_014.get("chosen_ids", []).duplicate()
				var parts_014 := str(choice).split(":")
				if choice == "014_finish":
					events.append_array(_finalize_014_activation(player_id, side_014, chosen_ids_014))
				elif parts_014.size() == 3 and parts_014[0] == "014_pick":
					var die_id_014 := int(parts_014[2])
					if _is_014_activation_target(player_id, side_014, die_id_014, chosen_ids_014):
						chosen_ids_014.append(die_id_014)
					if chosen_ids_014.size() >= 2 or not _queue_014_activation_prompt_cn(player_id, side_014, chosen_ids_014):
						events.append_array(_finalize_014_activation(player_id, side_014, chosen_ids_014))
					else:
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "014_activation",
							"choice": choice,
							"chosen_count": chosen_ids_014.size(),
						}))
		"016_activation":
			var context_016_activation: Dictionary = prompt.get("context", {})
			var effect_id_016_activation := str(context_016_activation.get("effect_id", ""))
			var effect_016_activation := _take_pending_effect(effect_id_016_activation)
			var target_zone_016 := str(choice)
			if not effect_016_activation.is_empty() and ["defense", "attack", "meditation"].has(target_zone_016):
				_skill_logic()._deal_true_damage_from(player_id, player_id, 10, game_state)
				if not check_game_over():
					while _skill_logic()._dice_total_count(game_state.players[player_id]) < _get_player_will(player_id):
						_skill_logic()._add_die_to_zone(game_state.players[player_id], target_zone_016, 3, game_state)
				events.append(RulesReducerRef.make_event("prompt_resolved", {
					"kind": "016_activation",
					"zone": target_zone_016,
				}))
		"017_veil":
			var context_017: Dictionary = prompt.get("context", {})
			var effect_id_017 := str(context_017.get("effect_id", ""))
			var effect_017 := _take_pending_effect(effect_id_017)
			if not effect_017.is_empty():
				if choice == "skip":
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "017_veil", "choice": "skip"}))
				else:
					var parts_017 := str(choice).split(":")
					if parts_017.size() == 4 and parts_017[0] == "017_discard":
						var opponent_id_017 := int(effect_017.get("opponent_id", _other_player_id(player_id)))
						var zone_017 := str(parts_017[2])
						var die_id_017 := int(parts_017[3])
						_skill_logic()._deal_true_damage_from(player_id, player_id, 2, game_state)
						if not check_game_over():
							_remove_die_from_zone(opponent_id_017, zone_017, die_id_017)
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "017_veil",
							"choice": choice,
							"die_id": die_id_017,
						}))
		"019_choice":
			var context_019: Dictionary = prompt.get("context", {})
			var effect_id_019 := str(context_019.get("effect_id", ""))
			var effect_019 := _take_pending_effect(effect_id_019)
			if not effect_019.is_empty():
				var remaining_019 := int(effect_019.get("remaining", 0))
				var resolved_019 := false
				var valid_019_choices: Array = []
				for option_019 in _build_019_choice_options(player_id):
					valid_019_choices.append(str(option_019.get("id", "")))
				if not valid_019_choices.has(str(choice)):
					if _queue_019_choice_prompt_cn(player_id, remaining_019):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "019_choice", "player_id": player_id}
						})
					else:
						events.append_array(_finalize_019_choice(player_id))
				elif choice == "discard_defense":
					var opponent_id_019 := _other_player_id(player_id)
					if game_state.players.has(opponent_id_019) and game_state.players[opponent_id_019].dice.defense.size() > 0:
						var profile_019 := {
							"allowed_zones": ["defense"],
							"min_count": 1,
							"max_count": 1,
							"exact_by_zone": {"defense": 1},
							"max_by_zone": {"defense": 1},
							"auto_finish_on_max": true,
						}
						if _queue_effect_target_selection_prompt(
							player_id,
							opponent_id_019,
							"019",
							"尘哀[蛮王之牙]：选择对方要弃置的 1 枚防御骰",
							profile_019,
							"019_choice_target",
							{
								"player_id": player_id,
								"remaining": remaining_019,
							}
						):
							events.append({
								"type": "prompt_requested",
								"payload": {"kind": "effect_target_selection", "player_id": player_id}
							})
						else:
							resolved_019 = true
					else:
						resolved_019 = true
				elif choice == "gain_attack":
					_skill_logic()._add_die_to_zone(game_state.players[player_id], "attack", 3, game_state)
					resolved_019 = true
				if resolved_019:
					if remaining_019 > 1 and _queue_019_choice_prompt_cn(player_id, remaining_019 - 1):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "019_choice",
							"choice": choice,
							"remaining": remaining_019 - 1,
						}))
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "019_choice", "player_id": player_id}
						})
					else:
						events.append_array(_finalize_019_choice(player_id))
		"022_attack_choice":
			var context_022: Dictionary = prompt.get("context", {})
			var effect_id_022 := str(context_022.get("effect_id", ""))
			var effect_022 := _take_pending_effect(effect_id_022)
			if not effect_022.is_empty():
				var attack_index_022 := int(effect_022.get("attack_index", 0))
				if game_state.has("pending_attacks") and attack_index_022 >= 0 and attack_index_022 < game_state.pending_attacks.size():
					var art_state_022: Dictionary = game_state.players[player_id].artifacts[0]
					if int(art_state_022.get("stacks", 0)) > 0:
						art_state_022["stacks"] = max(int(art_state_022.get("stacks", 0)) - 1, 0)
						var attack_022: Dictionary = game_state.pending_attacks[attack_index_022]
						match str(choice):
							"precise":
								attack_022["damage"] = int(attack_022.get("damage", 0)) + 1
								attack_022["unblockable"] = true
							"heavy":
								attack_022["damage"] = int(attack_022.get("damage", 0)) + 5
						game_state.pending_attacks[attack_index_022] = attack_022
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "022_attack_choice",
							"choice": choice,
							"attack_index": attack_index_022,
						}))
		"025_block":
			var context_025: Dictionary = prompt.get("context", {})
			var effect_id_025 := str(context_025.get("effect_id", ""))
			var effect_025 := _take_pending_effect(effect_id_025)
			if not effect_025.is_empty():
				var current_attack_025: Dictionary = {}
				if game_state.has("pending_attacks") and not game_state.pending_attacks.is_empty():
					current_attack_025 = game_state.pending_attacks[0].duplicate(true)
				var defender_id_025 := _other_player_id(player_id)
				if choice == "skip":
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "025_block", "choice": "skip"}))
				else:
					var parts_025 := str(choice).split(":")
					if parts_025.size() == 4 and parts_025[0] == "025_discard":
						var opponent_id_025 := int(parts_025[1])
						var zone_025 := str(parts_025[2])
						var die_id_025 := int(parts_025[3])
						var die_entry_025 := _find_die_entry(opponent_id_025, die_id_025)
						if not die_entry_025.is_empty() and int(die_entry_025.get("die", {}).get("val", 0)) < int(effect_025.get("attack_val", 0)):
							_remove_die_from_zone(opponent_id_025, zone_025, die_id_025)
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "025_block",
								"choice": choice,
								"die_id": die_id_025,
							}))
				if not current_attack_025.is_empty():
					events.append_array(_finalize_attack_resolution(player_id, defender_id_025, current_attack_025, 0, true))
		"031_purge":
			var context_031: Dictionary = prompt.get("context", {})
			var effect_id_031 := str(context_031.get("effect_id", ""))
			var effect_031 := _take_pending_effect(effect_id_031)
			if not effect_031.is_empty():
				var total_required_031 := int(effect_031.get("total_required", 0))
				var chosen_ids_031: Array = effect_031.get("chosen_ids", []).duplicate()
				var parts_031 := str(choice).split(":")
				if parts_031.size() == 4 and parts_031[0] == "031_pick":
					var opponent_id_031 := int(parts_031[1])
					var expected_opponent_031 := _other_player_id(player_id)
					var die_id_031 := int(parts_031[3])
					if opponent_id_031 == expected_opponent_031 and not _find_die_entry(opponent_id_031, die_id_031).is_empty() and not chosen_ids_031.has(die_id_031):
						chosen_ids_031.append(die_id_031)
					if chosen_ids_031.size() >= total_required_031 or not _queue_031_purge_prompt_cn(player_id, total_required_031, chosen_ids_031):
						events.append_array(_finalize_031_purge_prompt(player_id, total_required_031, chosen_ids_031))
					else:
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "031_purge",
							"choice": choice,
							"chosen_count": chosen_ids_031.size(),
						}))
				else:
					_queue_031_purge_prompt_cn(player_id, total_required_031, chosen_ids_031)
		"035_burn":
			var context_035_burn: Dictionary = prompt.get("context", {})
			var effect_id_035_burn := str(context_035_burn.get("effect_id", ""))
			var effect_035_burn := _take_pending_effect(effect_id_035_burn)
			if not effect_035_burn.is_empty():
				var total_required_035 := int(effect_035_burn.get("total_required", 0))
				var chosen_ids_035: Array = effect_035_burn.get("chosen_ids", []).duplicate()
				var parts_035_burn := str(choice).split(":")
				if parts_035_burn.size() == 4 and parts_035_burn[0] == "035_burn":
					var die_id_035 := int(parts_035_burn[3])
					if not _find_die_entry(player_id, die_id_035).is_empty() and not chosen_ids_035.has(die_id_035):
						chosen_ids_035.append(die_id_035)
					if chosen_ids_035.size() >= total_required_035 or not _queue_035_burn_prompt_cn(player_id, total_required_035, chosen_ids_035):
						events.append_array(_finalize_035_burn_prompt(player_id, chosen_ids_035))
					else:
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "035_burn",
							"choice": choice,
							"chosen_count": chosen_ids_035.size(),
						}))
				else:
					_queue_035_burn_prompt_cn(player_id, total_required_035, chosen_ids_035)
		"A02_supply":
			var context_A02: Dictionary = prompt.get("context", {})
			var effect_id_A02 := str(context_A02.get("effect_id", ""))
			var effect_A02 := _take_pending_effect(effect_id_A02)
			if not effect_A02.is_empty():
				var opponent_id_A02 := int(effect_A02.get("opponent_id", _other_player_id(player_id)))
				if choice == "skip":
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "A02_supply", "choice": "skip"}))
				elif choice == "A02_confirm":
					_skill_logic()._deal_true_damage_from(player_id, opponent_id_A02, 2, game_state)
					check_game_over()
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "A02_supply", "choice": "confirm"}))
				else:
					var parts_A02 := str(choice).split(":")
					if parts_A02.size() == 2 and parts_A02[0] == "A02_defense":
						var die_id_A02 := int(parts_A02[1])
						_remove_die_from_zone(opponent_id_A02, "defense", die_id_A02)
						_skill_logic()._deal_true_damage_from(player_id, opponent_id_A02, 2, game_state)
						check_game_over()
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "A02_supply",
							"choice": choice,
							"die_id": die_id_A02,
						}))
		"034_store_setup":
			var context_034_setup: Dictionary = prompt.get("context", {})
			var effect_id_034_setup := str(context_034_setup.get("effect_id", ""))
			var effect_034_setup := _take_pending_effect(effect_id_034_setup)
			if not effect_034_setup.is_empty():
				var card_id_034_setup := str(effect_034_setup.get("card_id", ""))
				var side_034_setup := str(effect_034_setup.get("side", "left"))
				var spec_034_setup: Dictionary = _get_034_store_setup_spec(card_id_034_setup, side_034_setup)
				var chosen_values_034_setup: Array = effect_034_setup.get("chosen_values", []).duplicate()
				var parts_034_setup := str(choice).split(":")
				if parts_034_setup.size() == 2 and parts_034_setup[0] == "034_store_value" and not spec_034_setup.is_empty():
					var chosen_value_034_setup := int(parts_034_setup[1])
					var distinct_034_setup := bool(spec_034_setup.get("distinct", false))
					if chosen_value_034_setup >= 1 and chosen_value_034_setup <= 6 and (not distinct_034_setup or not chosen_values_034_setup.has(chosen_value_034_setup)):
						chosen_values_034_setup.append(chosen_value_034_setup)
						if chosen_values_034_setup.size() >= int(spec_034_setup.get("count", 0)):
							_set_034_store_values(player_id, chosen_values_034_setup)
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "034_store_setup",
								"card_id": card_id_034_setup,
								"side": side_034_setup,
								"values": chosen_values_034_setup.duplicate(),
							}))
						elif _queue_034_store_setup_prompt(player_id, card_id_034_setup, side_034_setup, chosen_values_034_setup):
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "034_store_setup",
								"card_id": card_id_034_setup,
								"side": side_034_setup,
								"choice": choice,
								"chosen_count": chosen_values_034_setup.size(),
							}))
		"stored_die_choice":
			var context: Dictionary = prompt.get("context", {})
			var effect_id := str(context.get("effect_id", ""))
			var effect := _take_pending_effect(effect_id)
			if not effect.is_empty():
				var parts := str(choice).split(":")
				if parts.size() == 2 and parts[0] == "stored_die":
					var idx := int(parts[1])
					var p_state: Dictionary = game_state.players[player_id]
					var store_vals: Array = p_state.get("034_store", [])
					if idx >= 0 and idx < store_vals.size():
						var val := int(store_vals[idx])
						store_vals.remove_at(idx)
						p_state["034_store"] = store_vals
						_sync_034_store_to_artifact(player_id)
						var artifact_col := int(effect.get("artifact_col", int(context.get("artifact_col", 0))))
						var consumed_ids: Array = effect.get("consumed_dice_ids", []).duplicate()
						events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "stored_die_choice", "val": val}))
						events.append_array(_resolve_skill_use(player_id, artifact_col, consumed_ids, [val]))
		"034_cancel_choice":
			var context_034_cancel: Dictionary = prompt.get("context", {})
			var effect_id_034_cancel := str(context_034_cancel.get("effect_id", ""))
			var effect_034_cancel := _take_pending_effect(effect_id_034_cancel)
			if not effect_034_cancel.is_empty():
				var trigger_kind_034 := str(effect_034_cancel.get("trigger_kind", ""))
				var resume_payload_034: Dictionary = effect_034_cancel.get("resume_payload", {}).duplicate(true)
				if choice == "skip":
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "034_cancel_choice", "choice": "skip"}))
					if trigger_kind_034 == "defense":
						events.append_array(_resolve_defense_after_check(
							int(resume_payload_034.get("defender_id", 0)),
							resume_payload_034.get("attack", {}).duplicate(true),
							resume_payload_034.get("defend_selection", resume_payload_034.get("defend_dice_id", -1)),
							false
						))
				else:
					var parts_034_cancel := str(choice).split(":")
					if parts_034_cancel.size() == 2 and parts_034_cancel[0] == "034_cancel_store":
						var store_index_034 := int(parts_034_cancel[1])
						var removed_val_034 := _consume_034_store_index(player_id, store_index_034)
						if removed_val_034 != -1:
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "034_cancel_choice",
								"choice": choice,
								"removed_val": removed_val_034,
							}))
							if trigger_kind_034 == "attack":
								var attack_034: Dictionary = resume_payload_034.get("attack", {}).duplicate(true)
								events.append_array(_finalize_attack_resolution(
									int(attack_034.get("attacker", 0)),
									player_id,
									attack_034,
									0,
									false
								))
							elif trigger_kind_034 == "defense":
								events.append_array(_resolve_defense_after_check(
									int(resume_payload_034.get("defender_id", 0)),
									resume_payload_034.get("attack", {}).duplicate(true),
									resume_payload_034.get("defend_selection", resume_payload_034.get("defend_dice_id", -1)),
									true
								))
		"009_true_damage_choice":
			var context_009: Dictionary = prompt.get("context", {})
			var effect_id_009 := str(context_009.get("effect_id", ""))
			var effect_009 := _take_pending_effect(effect_id_009)
			if not effect_009.is_empty():
				var source_id_009 := int(effect_009.get("source_id", 0))
				var target_id_009 := int(effect_009.get("target_id", player_id))
				var damage_009 := int(effect_009.get("damage", 0))
				if choice == "skip":
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "009_true_damage_choice", "choice": "skip"}))
					events.append_array(_apply_direct_damage_now(source_id_009, target_id_009, damage_009, "true_damage"))
				else:
					var parts_009 := str(choice).split(":")
					if parts_009.size() == 2 and parts_009[0] == "009_defense":
						var die_id_009 := int(parts_009[1])
						var removed_009 := _remove_die_from_zone(target_id_009, "defense", die_id_009)
						if not removed_009.is_empty():
							_skill_logic().on_zone_dice_consumed(target_id_009, "defense", 1, game_state)
							events.append(RulesReducerRef.make_event("prompt_resolved", {
								"kind": "009_true_damage_choice",
								"choice": choice,
								"die_id": die_id_009,
							}))
		"cancel_damage_choice":
			var context: Dictionary = prompt.get("context", {})
			var effect_id := str(context.get("effect_id", ""))
			var effect := _take_pending_effect(effect_id)
			if not effect.is_empty():
				var defender_id := int(effect.get("defender_id", player_id))
				var resolution_kind := str(effect.get("resolution_kind", "attack_damage"))
				if choice == "cancel":
					var art_state: Dictionary = game_state.players[defender_id].artifacts[1]
					art_state["stacks"] = max(int(art_state.get("stacks", 0)) - 1, 0)
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "cancel_damage_choice", "choice": choice}))
					if resolution_kind == "attack_damage":
						events.append_array(_finalize_attack_resolution(
							int(effect.get("attacker_id", effect.get("source_id", 0))),
							defender_id,
							effect.get("attack", {}).duplicate(true),
							0,
							bool(effect.get("blocked", false))
						))
				else:
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "cancel_damage_choice", "choice": choice}))
					if resolution_kind == "attack_damage":
						events.append_array(_finalize_attack_resolution(
							int(effect.get("attacker_id", effect.get("source_id", 0))),
							defender_id,
							effect.get("attack", {}).duplicate(true),
							int(effect.get("damage", 0)),
							bool(effect.get("blocked", false))
						))
					else:
						var source_id_direct := int(effect.get("source_id", effect.get("attacker_id", 0)))
						var damage_kind_direct := str(effect.get("damage_kind", "true_damage"))
						if damage_kind_direct == "true_damage":
							events.append_array(_queue_or_apply_true_damage_from(source_id_direct, defender_id, int(effect.get("damage", 0)), false, true))
						else:
							events.append_array(_apply_direct_damage_now(source_id_direct, defender_id, int(effect.get("damage", 0)), damage_kind_direct))
		"select_die_then_zone":
			var context: Dictionary = prompt.get("context", {})
			var stage := str(context.get("stage", "choose_die"))
			var parts := str(choice).split(":")
			if stage == "choose_die" and parts.size() == 4 and parts[0] == "024_die":
				var target_player_id := int(parts[1])
				var origin_zone := str(parts[2])
				var die_id := int(parts[3])
				var die_entry := _find_die_entry(target_player_id, die_id)
				if not die_entry.is_empty():
					_queue_024_zone_prompt(
						player_id,
						target_player_id,
						origin_zone,
						die_id,
						int(die_entry.get("die", {}).get("val", 0))
					)
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "select_die_then_zone",
						"stage": stage,
						"die_id": die_id,
					}))
				else:
					# 非法选骰时不吞流程，直接回到第一段 prompt 让玩家重新选。
					_queue_024_die_prompt(player_id)
			elif stage == "choose_die":
				_queue_024_die_prompt(player_id)
			elif stage == "choose_zone" and parts.size() == 4 and parts[0] == "024_zone":
				var target_player_id := int(parts[1])
				var target_zone := str(parts[2])
				var die_id := int(parts[3])
				if _move_die_to_zone(target_player_id, die_id, target_zone):
					game_state.players[target_player_id]["_last_new_dice"] = [die_id]
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "select_die_then_zone",
						"stage": stage,
						"die_id": die_id,
						"target_zone": target_zone,
					}))
				else:
					# 第二段目标区域不合法时，保留原上下文重新出 prompt。
					_queue_024_zone_prompt(
						player_id,
						int(context.get("target_player_id", target_player_id)),
						str(context.get("origin_zone", "")),
						int(context.get("die_id", die_id)),
						int(context.get("die_val", 0))
					)
			elif stage == "choose_zone":
				_queue_024_zone_prompt(
					player_id,
					int(context.get("target_player_id", 0)),
					str(context.get("origin_zone", "")),
					int(context.get("die_id", 0)),
					int(context.get("die_val", 0))
				)
		"024_ultimate_direction":
			var context_024_direction: Dictionary = prompt.get("context", {})
			var effect_id_024_direction := str(context_024_direction.get("effect_id", ""))
			var effect_024_direction := _take_pending_effect(effect_id_024_direction)
			if not effect_024_direction.is_empty():
				var direction_024 := ""
				if choice == "024_dir:clockwise":
					direction_024 = "clockwise"
				elif choice == "024_dir:counterclockwise":
					direction_024 = "counterclockwise"
				var required_by_region_024: Dictionary = effect_024_direction.get("required_by_region", {}).duplicate(true)
				var chosen_entries_024: Array = effect_024_direction.get("chosen_entries", []).duplicate(true)
				if direction_024 != "":
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "024_ultimate_direction",
						"direction": direction_024,
					}))
					if _is_024_ultimate_selection_valid(player_id, chosen_entries_024, required_by_region_024, true) or _get_024_ultimate_total_required(required_by_region_024) <= 0:
						events.append_array(_finalize_024_ultimate_rotation(player_id, direction_024, chosen_entries_024))
					else:
						_queue_024_ultimate_selection_prompt(player_id, direction_024, required_by_region_024, chosen_entries_024)
				else:
					# 非法方向输入时，重建同一个方向 prompt，不让必杀流程丢失。
					_queue_024_ultimate_direction_prompt(player_id, required_by_region_024, chosen_entries_024)
		"024_ultimate_selection":
			var context_024_selection: Dictionary = prompt.get("context", {})
			var effect_id_024_selection := str(context_024_selection.get("effect_id", ""))
			var effect_024_selection := _take_pending_effect(effect_id_024_selection)
			if not effect_024_selection.is_empty():
				var direction_024_selection := str(effect_024_selection.get("direction", "clockwise"))
				var required_by_region_024_selection: Dictionary = effect_024_selection.get("required_by_region", {}).duplicate(true)
				var chosen_entries_024_selection: Array = effect_024_selection.get("chosen_entries", []).duplicate(true)
				var parts_024_selection := str(choice).split(":")
				if parts_024_selection.size() == 4 and parts_024_selection[0] == "024_ult_pick":
					var target_player_id_024 := int(parts_024_selection[1])
					var target_zone_024 := str(parts_024_selection[2])
					var die_id_024 := int(parts_024_selection[3])
					var tentative_entry_024 := {
						"player_id": target_player_id_024,
						"zone": target_zone_024,
						"die_id": die_id_024,
					}
					var tentative_entries_024: Array = chosen_entries_024_selection.duplicate(true)
					tentative_entries_024.append(tentative_entry_024)
					if _is_024_ultimate_selection_valid(player_id, tentative_entries_024, required_by_region_024_selection, false):
						chosen_entries_024_selection = tentative_entries_024
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "024_ultimate_selection",
							"choice": choice,
							"chosen_count": chosen_entries_024_selection.size(),
						}))
						if _is_024_ultimate_selection_valid(player_id, chosen_entries_024_selection, required_by_region_024_selection, true):
							events.append_array(_finalize_024_ultimate_rotation(player_id, direction_024_selection, chosen_entries_024_selection))
						else:
							_queue_024_ultimate_selection_prompt(player_id, direction_024_selection, required_by_region_024_selection, chosen_entries_024_selection)
					else:
						# 非法选骰时维持当前已选集合，重新出选择 prompt。
						_queue_024_ultimate_selection_prompt(player_id, direction_024_selection, required_by_region_024_selection, chosen_entries_024_selection)
				else:
					_queue_024_ultimate_selection_prompt(player_id, direction_024_selection, required_by_region_024_selection, chosen_entries_024_selection)
		"012_ultimate_move":
			var context_012: Dictionary = prompt.get("context", {})
			var stage_012: String = str(context_012.get("stage", "choose_die"))
			var moved_count_012: int = int(context_012.get("moved_count", 0))
			var parts_012 := str(choice).split(":")
			if stage_012 == "choose_die":
				if choice == "012_finish":
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "012_ultimate_move",
						"stage": "finish",
						"moved_count": moved_count_012,
					}))
				elif parts_012.size() == 2 and parts_012[0] == "012_die":
					var die_id_012 := int(parts_012[1])
					if _queue_012_ultimate_zone_prompt(player_id, die_id_012, moved_count_012):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "012_ultimate_move",
							"stage": "choose_die",
							"die_id": die_id_012,
							"moved_count": moved_count_012,
						}))
			elif stage_012 == "choose_zone" and parts_012.size() == 3 and parts_012[0] == "012_zone":
				var target_zone_012: String = str(parts_012[1])
				var die_id_zone_012: int = int(parts_012[2])
				if ["defense", "attack"].has(target_zone_012) and _move_die_to_zone(player_id, die_id_zone_012, target_zone_012):
					game_state.players[player_id]["_last_new_dice"] = [die_id_zone_012]
					var next_moved_count_012: int = moved_count_012 + 1
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "012_ultimate_move",
						"stage": "choose_zone",
						"die_id": die_id_zone_012,
						"target_zone": target_zone_012,
						"moved_count": next_moved_count_012,
					}))
					if next_moved_count_012 < 3 and not game_state.players[player_id].dice.meditation.is_empty():
						_queue_012_ultimate_die_prompt(player_id, next_moved_count_012)
		"reroll_selection":
			var context: Dictionary = prompt.get("context", {})
			var max_select := int(context.get("max_select", 0))
			var chosen_ids: Array = context.get("chosen_ids", []).duplicate()
			var parts := str(choice).split(":")
			if parts.size() == 2 and parts[0] == "018_pick":
				var die_id := int(parts[1])
				if not chosen_ids.has(die_id):
					chosen_ids.append(die_id)
				if chosen_ids.size() >= max_select:
					events.append_array(_finalize_018_reroll_prompt(player_id, chosen_ids))
				else:
					_queue_018_reroll_prompt(player_id, max_select, chosen_ids)
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "reroll_selection",
						"choice": choice,
						"chosen_count": chosen_ids.size(),
					}))
			else:
				events.append_array(_finalize_018_reroll_prompt(player_id, chosen_ids))
		"036_keep_choice":
			var context: Dictionary = prompt.get("context", {})
			var current_value := int(context.get("current_value", 1))
			var chosen_ids: Dictionary = context.get("chosen_ids", {}).duplicate(true)
			var parts := str(choice).split(":")
			if parts.size() == 4 and parts[0] == "036_keep":
				var target_player_id := int(parts[1])
				var target_zone := str(parts[2])
				var die_id := int(parts[3])
				var die_entry := _find_die_entry(target_player_id, die_id)
				if _is_036_keep_choice_valid(current_value, die_id, chosen_ids) and not die_entry.is_empty():
					chosen_ids[current_value] = {
						"player_id": target_player_id,
						"zone": target_zone,
						"id": die_id,
						"val": int(die_entry.get("die", {}).get("val", 0)),
					}
					if current_value >= 6:
						events.append_array(_finalize_036_keep_prompt(player_id, chosen_ids))
					else:
						_queue_036_keep_prompt(player_id, current_value + 1, chosen_ids)
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "036_keep_choice",
							"value": current_value,
							"die_id": die_id,
						}))
				elif _queue_036_keep_prompt(player_id, current_value, chosen_ids):
					events.append({
						"type": "prompt_requested",
						"payload": {"kind": "036_keep_choice", "player_id": player_id}
					})
			elif _queue_036_keep_prompt(player_id, current_value, chosen_ids):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "036_keep_choice", "player_id": player_id}
				})
		"023_fear_response":
			var context_023_fear: Dictionary = prompt.get("context", {})
			var effect_id_023_fear := str(context_023_fear.get("effect_id", ""))
			var effect_023_fear := _take_pending_effect(effect_id_023_fear)
			var parts_023_fear := str(choice).split(":")
			if not effect_023_fear.is_empty() and parts_023_fear.size() == 4 and parts_023_fear[0] == "023_fear_die":
				var owner_id_023 := int(effect_023_fear.get("owner_id", 0))
				var opponent_id_023 := int(effect_023_fear.get("opponent_id", player_id))
				var target_zone_023 := str(parts_023_fear[2])
				var die_id_023 := int(parts_023_fear[3])
				var die_entry_023 := _find_die_entry(opponent_id_023, die_id_023)
				if not die_entry_023.is_empty():
					var opponent_val_023 := int(die_entry_023.get("die", {}).get("val", 0))
					_remove_die_from_zone(opponent_id_023, target_zone_023, die_id_023)
					var owner_val_023 := int(effect_023_fear.get("owner_die_value", 1))
					var compare_023: int = int(_skill_logic()._compare_fear(owner_val_023, opponent_val_023))
					if compare_023 > 0:
						game_state.players[owner_id_023]["023_dmg_buff"] = int(game_state.players[owner_id_023].get("023_dmg_buff", 0)) + 1
					elif compare_023 < 0:
						game_state.players[opponent_id_023]["fear_half_next_turn"] = true
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "023_fear_response",
						"owner_value": owner_val_023,
						"opponent_value": opponent_val_023,
						"compare": compare_023,
					}))
		"023_resonance_die":
			var context_023_res_die: Dictionary = prompt.get("context", {})
			var effect_id_023_res_die := str(context_023_res_die.get("effect_id", ""))
			var effect_023_res_die := _take_pending_effect(effect_id_023_res_die)
			var parts_023_res_die := str(choice).split(":")
			if not effect_023_res_die.is_empty() and parts_023_res_die.size() == 4 and parts_023_res_die[0] == "023_resonance_die":
				var die_id_023_res := int(parts_023_res_die[3])
				if _reroll_die_and_reassign(player_id, die_id_023_res):
					var new_entry_023_res := _find_die_entry(player_id, die_id_023_res)
					var new_zone_023_res := str(new_entry_023_res.get("zone", "defense"))
					_queue_023_resonance_choice_prompt(player_id, new_zone_023_res)
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "023_resonance_die",
						"die_id": die_id_023_res,
						"zone": new_zone_023_res,
					}))
		"023_resonance_choice":
			var context_023_res_choice: Dictionary = prompt.get("context", {})
			var effect_id_023_res_choice := str(context_023_res_choice.get("effect_id", ""))
			var effect_023_res_choice := _take_pending_effect(effect_id_023_res_choice)
			if not effect_023_res_choice.is_empty():
				var target_zone_023_res := str(effect_023_res_choice.get("target_zone", "defense"))
				var opponent_id_023_res := _other_player_id(player_id)
				if choice == "gain":
					_skill_logic()._add_random_dice(game_state.players[player_id], target_zone_023_res, 2, game_state)
					_skill_logic()._add_random_dice(game_state.players[opponent_id_023_res], target_zone_023_res, 2, game_state)
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "023_resonance_choice",
						"choice": choice,
						"zone": target_zone_023_res,
					}))
				elif choice == "discard":
					var owner_required_023_res: int = min(2, game_state.players[player_id].dice[target_zone_023_res].size())
					var opponent_required_023_res: int = min(2, game_state.players[opponent_id_023_res].dice[target_zone_023_res].size())
					if owner_required_023_res > 0 and _queue_023_resonance_discard_prompt(player_id, player_id, target_zone_023_res, owner_required_023_res, "owner"):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_die_selection", "player_id": player_id}
						})
					elif opponent_required_023_res > 0 and _queue_023_resonance_discard_prompt(opponent_id_023_res, player_id, target_zone_023_res, opponent_required_023_res, "opponent"):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_die_selection", "player_id": opponent_id_023_res}
						})
					else:
						events.append_array(_finalize_023_resonance_discard(player_id, target_zone_023_res, [], []))
		"026_reroll_end":
			var context_026_end: Dictionary = prompt.get("context", {})
			var effect_id_026_end := str(context_026_end.get("effect_id", ""))
			var effect_026_end := _take_pending_effect(effect_id_026_end)
			var parts_026_end := str(choice).split(":")
			if not effect_026_end.is_empty() and parts_026_end.size() == 4 and parts_026_end[0] == "026_discard_die":
				var owner_id_026 := int(effect_026_end.get("owner_id", 0))
				var zone_026 := str(parts_026_end[2])
				var die_id_026 := int(parts_026_end[3])
				if not _remove_die_from_zone(owner_id_026, zone_026, die_id_026).is_empty():
					for gain_zone_026 in ["defense", "attack", "meditation"]:
						if gain_zone_026 != zone_026:
							_skill_logic()._add_random_dice(game_state.players[owner_id_026], gain_zone_026, 1, game_state)
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "026_reroll_end",
						"owner_id": owner_id_026,
						"discarded_zone": zone_026,
						"die_id": die_id_026,
					}))
		"026_pressure":
			var context_026_pressure: Dictionary = prompt.get("context", {})
			var effect_id_026_pressure := str(context_026_pressure.get("effect_id", ""))
			var effect_026_pressure := _take_pending_effect(effect_id_026_pressure)
			var parts_026_pressure := str(choice).split(":")
			if not effect_026_pressure.is_empty():
				if choice == "skip":
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "026_pressure", "choice": "skip"}))
				elif parts_026_pressure.size() == 4 and parts_026_pressure[0] == "026_pressure_die":
					var target_player_026 := int(parts_026_pressure[1])
					var die_id_pressure_026 := int(parts_026_pressure[3])
					if _set_die_value_keep_zone(target_player_026, die_id_pressure_026, 4):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "026_pressure",
							"player_id": target_player_026,
							"die_id": die_id_pressure_026,
						}))
		"029_intervention":
			var context_029: Dictionary = prompt.get("context", {})
			var effect_id_029 := str(context_029.get("effect_id", ""))
			var effect_029 := _take_pending_effect(effect_id_029)
			if not effect_029.is_empty():
				var stage_029 := str(context_029.get("stage", "choose_die"))
				var chosen_ids_029: Array = effect_029.get("chosen_ids", []).duplicate()
				var parts_029 := str(choice).split(":")
				if choice == "029_finish":
					_skill_logic()._heal(player_id, 3, game_state)
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "029_intervention", "choice": "finish"}))
				elif stage_029 == "choose_die" and parts_029.size() == 3 and parts_029[0] == "029_die":
					var die_id_029 := int(parts_029[2])
					if not chosen_ids_029.has(die_id_029):
						_queue_029_value_prompt(player_id, die_id_029, chosen_ids_029)
						events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "029_intervention", "stage": "choose_die", "die_id": die_id_029}))
				elif stage_029 == "choose_value" and parts_029.size() == 2 and parts_029[0] == "029_value":
					var die_id_value_029 := int(effect_029.get("die_id", int(context_029.get("die_id", 0))))
					var new_value_029 := int(parts_029[1])
					if _reassign_die_by_value(player_id, die_id_value_029, new_value_029):
						chosen_ids_029.append(die_id_value_029)
						if chosen_ids_029.size() >= 3:
							_skill_logic()._heal(player_id, 3, game_state)
						else:
							_queue_029_intervention_prompt(player_id, chosen_ids_029)
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "029_intervention",
							"stage": "choose_value",
							"die_id": die_id_value_029,
							"value": new_value_029,
						}))
		"033_end_turn":
			var context_033: Dictionary = prompt.get("context", {})
			var effect_id_033 := str(context_033.get("effect_id", ""))
			var effect_033 := _take_pending_effect(effect_id_033)
			if not effect_033.is_empty():
				if _is_033_end_turn_choice_valid(player_id, str(choice)):
					_resolve_033_end_turn_choice(player_id, str(choice))
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "033_end_turn", "choice": choice}))
				elif _queue_033_end_turn_prompt(player_id, true):
					events.append({
						"type": "prompt_requested",
						"payload": {"kind": "033_end_turn", "player_id": player_id}
					})
		"032_declare_zone":
			var context_032: Dictionary = prompt.get("context", {})
			var effect_id_032 := str(context_032.get("effect_id", ""))
			var effect_032 := _take_pending_effect(effect_id_032)
			if not effect_032.is_empty():
				var resolved_032 := _resolve_032_declared_zone(player_id, str(choice))
				if not resolved_032.is_empty():
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "032_declare_zone",
						"zone": str(resolved_032.get("zone", "")),
						"value": int(resolved_032.get("value", 0)),
						"die_id": int(resolved_032.get("die_id", 0)),
						"dust_fall_added": bool(resolved_032.get("dust_fall_added", false)),
					}))
				elif _queue_032_declare_zone_prompt(player_id, true):
					events.append({
						"type": "prompt_requested",
						"payload": {"kind": "032_declare_zone", "player_id": player_id}
					})
		"004_block_cancel_choice":
			var context: Dictionary = prompt.get("context", {})
			var effect_id := str(context.get("effect_id", ""))
			var effect := _take_pending_effect(effect_id)
			if not effect.is_empty():
				var attacker_id := int(effect.get("attacker_id", player_id))
				var defender_id := int(effect.get("defender_id", 0))
				var atk_state: Dictionary = game_state.players[attacker_id]
				if choice == "cancel_block" and not atk_state.dice.attack.is_empty() and not atk_state.dice.meditation.is_empty():
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "004_block_cancel_choice", "choice": choice}))
					_queue_effect_cost_selection_prompt(
						attacker_id,
						"004",
						"不详[锋芒]：选择 1 枚攻击骰与 1 枚冥想骰作为本次触发消耗",
						{
							"allowed_zones": ["attack", "meditation"],
							"min_count": 2,
							"max_count": 2,
							"exact_by_zone": {"attack": 1, "meditation": 1},
							"max_by_zone": {"attack": 1, "meditation": 1},
							"auto_finish_on_max": true,
							"allow_true_sword": true,
							"allow_stored_dice": true,
						},
						"004_block_cancel",
						{
							"attacker_id": attacker_id,
							"defender_id": defender_id,
							"attack": effect.get("attack", {}).duplicate(true),
							"base_damage": int(effect.get("base_damage", 0)),
						}
					)
				else:
					events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "004_block_cancel_choice", "choice": "skip"}))
					events.append_array(_finalize_attack_resolution(
						attacker_id,
						defender_id,
						effect.get("attack", {}).duplicate(true),
						0,
						true
					))
		"005_shadow_strike":
			var context: Dictionary = prompt.get("context", {})
			var effect_id := str(context.get("effect_id", ""))
			var effect := _take_pending_effect(effect_id)
			if not effect.is_empty():
				var stage := str(context.get("stage", "choose_die"))
				var parts := str(choice).split(":")
				if stage == "choose_die" and parts.size() == 4 and parts[0] == "005_die":
					var target_player_id := int(parts[1])
					var die_id := int(parts[3])
					var die_entry := _find_die_entry(target_player_id, die_id)
					if not die_entry.is_empty():
						var current_val := int(die_entry.get("die", {}).get("val", 0))
						if current_val > 1:
							var next_effect_id := _enqueue_pending_effect({
								"kind": "005_shadow_strike",
								"player_id": player_id,
								"die_id": die_id,
								"origin_zone": str(die_entry.get("zone", "")),
								"current_val": current_val,
							})
							_queue_005_shadow_drop_prompt(player_id, next_effect_id, die_id, current_val)
							events.append(RulesReducerRef.make_event("prompt_resolved", {"kind": "005_shadow_strike", "stage": "choose_die", "die_id": die_id}))
				elif stage == "choose_drop" and parts.size() == 2 and parts[0] == "005_drop":
					var die_id := int(context.get("die_id", effect.get("die_id", 0)))
					var current_val := int(context.get("current_val", effect.get("current_val", 0)))
					var drop := int(parts[1])
					var new_val: int = max(current_val - drop, 1)
					if _reassign_die_by_value(player_id, die_id, new_val):
						events.append_array(_queue_virtual_attack(player_id, drop))
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "005_shadow_strike",
							"stage": "choose_drop",
							"die_id": die_id,
							"drop": drop,
						}))
		"027_attack_choice":
			var parts_027_choice := str(choice).split(":")
			if parts_027_choice.size() == 2 and parts_027_choice[0] == "027_store":
				var stored_index_027_choice := int(parts_027_choice[1])
				var stored_dice_027_choice: Array = _get_027_stored_dice(player_id)
				if stored_index_027_choice >= 0 and stored_index_027_choice < stored_dice_027_choice.size():
					var stored_value_027_choice := int(Dictionary(stored_dice_027_choice[stored_index_027_choice]).get("val", 0))
					if _queue_027_attack_mode_prompt(player_id, stored_index_027_choice, stored_value_027_choice):
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "027_attack_choice",
							"choice": choice,
							"stored_index": stored_index_027_choice,
							"stored_value": stored_value_027_choice,
						}))
				else:
					_queue_027_attack_choice_prompt(player_id)
			else:
				_queue_027_attack_choice_prompt(player_id)
		"027_attack_mode":
			var context_027_mode: Dictionary = prompt.get("context", {})
			var stored_index_027_mode := int(context_027_mode.get("stored_index", -1))
			var stored_value_027_mode := int(context_027_mode.get("stored_value", 0))
			if choice == "027_move":
				var removed_027_move := _remove_027_stored_die(player_id, stored_index_027_mode)
				if not removed_027_move.is_empty():
					var moved_value_027 := int(removed_027_move.get("val", stored_value_027_mode))
					var move_zone_027 := _zone_for_player_die_value(player_id, moved_value_027)
					_skill_logic()._add_die_to_zone(game_state.players[player_id], move_zone_027, moved_value_027, game_state)
					_consume_027_attack_trigger(player_id)
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "027_attack_mode",
						"choice": choice,
						"stored_value": moved_value_027,
						"target_zone": move_zone_027,
					}))
				else:
					_queue_027_attack_mode_prompt(player_id, stored_index_027_mode, stored_value_027_mode)
			elif choice == "027_discard":
				if _queue_027_attack_target_prompt(player_id, stored_index_027_mode, stored_value_027_mode):
					events.append(RulesReducerRef.make_event("prompt_resolved", {
						"kind": "027_attack_mode",
						"choice": choice,
						"stored_index": stored_index_027_mode,
						"stored_value": stored_value_027_mode,
					}))
				else:
					_queue_027_attack_mode_prompt(player_id, stored_index_027_mode, stored_value_027_mode)
			else:
				_queue_027_attack_mode_prompt(player_id, stored_index_027_mode, stored_value_027_mode)
		"027_attack_target":
			var context_027_target: Dictionary = prompt.get("context", {})
			var stored_index_027_target := int(context_027_target.get("stored_index", -1))
			var stored_value_027_target := int(context_027_target.get("stored_value", 0))
			var parts_027_target := str(choice).split(":")
			if parts_027_target.size() == 4 and parts_027_target[0] == "027_target":
				var target_player_027 := int(parts_027_target[1])
				var target_zone_027 := str(parts_027_target[2])
				var target_die_id_027 := int(parts_027_target[3])
				var target_entry_027 := _find_die_entry(target_player_027, target_die_id_027)
				if not target_entry_027.is_empty() and str(target_entry_027.get("zone", "")) == target_zone_027 and int(target_entry_027.get("die", {}).get("val", 0)) == stored_value_027_target:
					var removed_027_target := _remove_027_stored_die(player_id, stored_index_027_target)
					if not removed_027_target.is_empty() and not _remove_die_from_zone(target_player_027, target_zone_027, target_die_id_027).is_empty():
						_consume_027_attack_trigger(player_id)
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "027_attack_target",
							"choice": choice,
							"stored_value": stored_value_027_target,
							"target_player_id": target_player_027,
							"target_zone": target_zone_027,
							"target_die_id": target_die_id_027,
						}))
					else:
						_queue_027_attack_target_prompt(player_id, stored_index_027_target, stored_value_027_target)
				else:
					_queue_027_attack_target_prompt(player_id, stored_index_027_target, stored_value_027_target)
			else:
				_queue_027_attack_target_prompt(player_id, stored_index_027_target, stored_value_027_target)
		"016_sacrifice_choice":
			var context_016: Dictionary = prompt.get("context", {})
			var effect_id_016 := str(context_016.get("effect_id", ""))
			var effect_016 := _take_pending_effect(effect_id_016)
			if not effect_016.is_empty():
				if choice == "gain_dice":
					var rolls_016: Array = []
					for _i in range(3):
						rolls_016.append(randi() % 6 + 1)
					_assign_dice_to_zones(player_id, rolls_016)
				else:
					game_state.players[player_id]["016_dmg_buff"] = int(game_state.players[player_id].get("016_dmg_buff", 0)) + 2
				events.append(RulesReducerRef.make_event("prompt_resolved", {
					"kind": "016_sacrifice_choice",
					"choice": choice,
				}))
		"035_zone_reroll":
			var context_035: Dictionary = prompt.get("context", {})
			var effect_id_035 := str(context_035.get("effect_id", ""))
			var effect_035 := _take_pending_effect(effect_id_035)
			if not effect_035.is_empty():
				var parts_035 := str(choice).split(":")
				if parts_035.size() == 3 and parts_035[0] == "035_zone":
					var target_player_035 := int(parts_035[1])
					var target_zone_035 := str(parts_035[2])
					if game_state.players.has(target_player_035) and ["defense", "attack", "meditation"].has(target_zone_035):
						var rerolled_035 := _reroll_zone_to_distribution(target_player_035, target_zone_035)
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "035_zone_reroll",
							"player_id": target_player_035,
							"zone": target_zone_035,
							"rerolled_ids": rerolled_035.duplicate(),
						}))
					else:
						_queue_035_zone_reroll_prompt_cn(int(effect_035.get("player_id", player_id)))
				else:
					_queue_035_zone_reroll_prompt_cn(int(effect_035.get("player_id", player_id)))
		"036_charge_choice":
			var context_036: Dictionary = prompt.get("context", {})
			var effect_id_036 := str(context_036.get("effect_id", ""))
			var effect_036 := _take_pending_effect(effect_id_036)
			if not effect_036.is_empty():
				var parts_036 := str(choice).split(":")
				if parts_036.size() == 4 and parts_036[0] == "036_charge":
					var target_player_036 := int(parts_036[1])
					var target_zone_036 := str(parts_036[2])
					var die_id_036 := int(parts_036[3])
					var removed_036 := _remove_die_from_zone(target_player_036, target_zone_036, die_id_036)
					if not removed_036.is_empty():
						_skill_logic()._heal(target_player_036, 3, game_state)
						events.append(RulesReducerRef.make_event("prompt_resolved", {
							"kind": "036_charge_choice",
							"player_id": target_player_036,
							"die_id": die_id_036,
						}))
					else:
						events.append_array(_resolver()._queue_036_charge_choice_cn(self, int(effect_036.get("player_id", player_id))))
				else:
					events.append_array(_resolver()._queue_036_charge_choice_cn(self, int(effect_036.get("player_id", player_id))))
		_:
			events.append(RulesReducerRef.make_event("prompt_skipped", {"kind": str(prompt.get("kind", ""))}))
	_flush_pending_dust_rise_finalize(events)
	if should_insert_attacker_settlement:
		_insert_attacker_settlement_step()
	return events

func _resolve_033_end_turn_choice(player_id: int, choice: String):
	var p_state: Dictionary = game_state.players[player_id]
	if choice.begins_with("same:"):
		var keep_value := int(choice.split(":")[1])
		for zone in ["defense", "attack", "meditation"]:
			var idx: int = p_state.dice[zone].size() - 1
			while idx >= 0:
				if int(p_state.dice[zone][idx].get("val", 0)) != keep_value:
					p_state.dice[zone].remove_at(idx)
				idx -= 1
		return
	if choice == "diff":
		var seen := {}
		for zone in ["defense", "attack", "meditation"]:
			var idx: int = p_state.dice[zone].size() - 1
			while idx >= 0:
				var value := int(p_state.dice[zone][idx].get("val", 0))
				if seen.has(value):
					p_state.dice[zone].remove_at(idx)
				else:
					seen[value] = true
				idx -= 1

func _finalize_018_reroll_prompt(player_id: int, chosen_ids: Array) -> Array:
	var events: Array = []
	var rerolled: Array = []
	var seen := {}
	for die_id in chosen_ids:
		var parsed_id := int(die_id)
		if seen.has(parsed_id):
			continue
		seen[parsed_id] = true
		if _reroll_die_and_reassign(player_id, parsed_id):
			rerolled.append(parsed_id)
	game_state.players[player_id]["_last_rerolled_dice"] = rerolled.duplicate()
	if _get_player_artifact_clean_id(player_id, 2) == "029" and str(game_state.players[player_id].artifacts[1].get("state", "inactive")) == "left":
		_rebuild_zone_distribution_029(player_id)
	_append_history("018_prompt_reroll", {"player": player_id, "rerolled_ids": rerolled.duplicate()})
	events.append(RulesReducerRef.make_event("prompt_resolved", {
		"kind": "reroll_selection",
		"rerolled_ids": rerolled.duplicate(),
	}))
	return events

func _finalize_036_keep_prompt(player_id: int, chosen_ids: Dictionary) -> Array:
	var events: Array = []
	var keep_ids := {}
	for key in chosen_ids.keys():
		var entry: Dictionary = chosen_ids[key]
		keep_ids[int(entry.get("id", 0))] = true
	var opponent_id := _other_player_id(player_id)
	var discarded_values := {}
	for pid in [player_id, opponent_id]:
		var p_state: Dictionary = game_state.players[pid]
		for zone in ["defense", "attack", "meditation"]:
			var idx: int = p_state.dice[zone].size() - 1
			while idx >= 0:
				var die_obj: Dictionary = p_state.dice[zone][idx]
				var die_id := int(die_obj.get("id", 0))
				if not keep_ids.has(die_id):
					discarded_values[int(die_obj.get("val", 0))] = true
					p_state.dice[zone].remove_at(idx)
				idx -= 1
	var damage_036 := 0
	for value_variant in discarded_values.keys():
		damage_036 += int(value_variant)
	events.append_array(_queue_or_apply_true_damage_from(player_id, opponent_id, damage_036, true, true))
	_append_history("036_keep_resolved", {
		"player": player_id,
		"kept": chosen_ids.duplicate(true),
		"discarded_values": discarded_values.keys(),
		"damage": damage_036,
	})
	events.append(RulesReducerRef.make_event("prompt_resolved", {
		"kind": "036_keep_choice",
		"kept": chosen_ids.duplicate(true),
		"damage": damage_036,
	}))
	return events

func _rebuild_zone_distribution_029(player_id: int):
	var p_state: Dictionary = game_state.players[player_id]
	var all_dice: Array = []
	for zone in ["defense", "attack", "meditation"]:
		for die_obj in p_state.dice[zone]:
			all_dice.append({"id": int(die_obj.id), "val": int(die_obj.val)})
		p_state.dice[zone].clear()
	var buckets := {}
	for die_obj in all_dice:
		var val := int(die_obj.val)
		if not buckets.has(val):
			buckets[val] = []
		buckets[val].append(die_obj)
	for val in buckets.keys():
		while buckets[val].size() >= 2:
			p_state.dice.defense.append(buckets[val].pop_front())
			p_state.dice.defense.append(buckets[val].pop_front())
	var remaining: Array = []
	for val in range(1, 7):
		if buckets.has(val):
			for die_obj in buckets[val]:
				remaining.append(die_obj)
	remaining.sort_custom(func(a: Dictionary, b: Dictionary): return int(a.get("val", 0)) < int(b.get("val", 0)))
	var used_ids := {}
	for start_val in range(1, 5):
		var chain: Array = []
		for target_val in [start_val, start_val + 1, start_val + 2]:
			var found: Dictionary = {}
			for die_obj in remaining:
				if used_ids.has(int(die_obj.id)):
					continue
				if int(die_obj.val) == target_val:
					found = die_obj
					break
			if found.is_empty():
				chain.clear()
				break
			chain.append(found)
		if chain.size() == 3:
			for die_obj in chain:
				used_ids[int(die_obj.id)] = true
				p_state.dice.attack.append(die_obj)
	for die_obj in remaining:
		if not used_ids.has(int(die_obj.id)):
			p_state.dice.meditation.append(die_obj)
