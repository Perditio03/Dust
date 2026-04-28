extends SceneTree

const MatchEngineRef = preload("res://Scripts/Core/MatchEngine.gd")
const RulesReducerRef = preload("res://Scripts/Core/RulesReducer.gd")

func _gm():
	return get_root().get_node_or_null("GameManager")

func _catalog():
	return get_root().get_node_or_null("CardCatalog")

func _ensure_catalog_loaded():
	var catalog = _catalog()
	if catalog == null:
		return null
	if int(catalog.normalized_cards.size()) == 0:
		catalog.load_local_data()
	return catalog

func _cleanup_runtime():
	var gm = _gm()
	if gm != null and gm.engine != null and gm.engine.has_method("cleanup"):
		gm.engine.cleanup()

func _command_args() -> Array:
	var user_args: Array = OS.get_cmdline_user_args()
	if not user_args.is_empty():
		return user_args
	var raw: Array = OS.get_cmdline_args()
	var resolved: Array = []
	var skip_next := false
	for arg_variant in raw:
		var arg := str(arg_variant)
		if skip_next:
			skip_next = false
			continue
		if arg == "--path" or arg == "--script":
			skip_next = true
			continue
		if arg.begins_with("--"):
			continue
		if arg.ends_with("HeadlessRunner.gd"):
			continue
		if arg == ".":
			continue
		resolved.append(arg)
	return resolved

func _load_scene_smoke(scene_path: String) -> bool:
	var packed := load(scene_path)
	if packed == null or not (packed is PackedScene):
		print("Scene load failed: %s" % scene_path)
		return false
	return true

func _initialize():
	var args := _command_args()
	var command := "smoke"
	if args.size() > 0:
		command = str(args[0])
	var exit_code := 0
	match command:
		"smoke":
			exit_code = _run_smoke()
		"run_scenario":
			exit_code = _run_scenario(str(args[1]) if args.size() > 1 else "opening")
		"replay_log":
			exit_code = _replay_log(str(args[1]) if args.size() > 1 else "")
		_:
			print("Usage: --script res://Scripts/Tools/HeadlessRunner.gd [smoke|run_scenario <name>|replay_log <path>]")
			exit_code = 1
	_cleanup_runtime()
	quit(exit_code)

func _bootstrap_match(loadouts: Dictionary = {}):
	var gm = _gm()
	if gm == null:
		return
	gm.disable_local_hotseat()
	gm.reset_match_bootstrap()
	if loadouts.is_empty():
		loadouts = {
			1: ["001", "002", "003"],
			2: ["004", "005", "006"],
		}
	gm.player_loadouts = loadouts.duplicate(true)
	gm.initialize_game(1, 2)

func _pending_prompt(snapshot: Dictionary) -> Dictionary:
	if snapshot.has("pending_trigger"):
		return snapshot.pending_trigger
	if snapshot.has("prompts") and not snapshot.prompts.is_empty():
		return snapshot.prompts[0]
	return {}

func _confirm_effect_prompts(result: Dictionary) -> Dictionary:
	var gm = _gm()
	if gm == null or gm.engine == null:
		return result
	var current := result
	while true:
		var snapshot: Dictionary = current.get("snapshot", {})
		var prompt: Dictionary = _pending_prompt(snapshot)
		if str(prompt.get("kind", "")) != "effect_confirmation":
			return current
		var prompt_player_id := int(prompt.get("player_id", prompt.get("player", 0)))
		current = gm.engine.dispatch({
			"type": "respond_prompt",
			"player_id": prompt_player_id,
			"payload": {"choice": "confirm", "selection": []},
		})
	return current

func _player_state(snapshot: Dictionary, player_id: int) -> Dictionary:
	if not snapshot.has("players"):
		return {}
	if snapshot.players.has(player_id):
		return snapshot.players[player_id]
	var sid := str(player_id)
	if snapshot.players.has(sid):
		return snapshot.players[sid]
	return {}

func _player_dice_count(p_state: Dictionary) -> int:
	var dice: Dictionary = p_state.get("dice", {})
	return int(dice.get("defense", []).size()) + int(dice.get("attack", []).size()) + int(dice.get("meditation", []).size())

func _dist_zone(dist: Dictionary, value: int) -> String:
	if dist.has(value):
		return str(dist[value])
	var key := str(value)
	if dist.has(key):
		return str(dist[key])
	return ""

func _dist_matches(dist: Dictionary, expected: Dictionary) -> bool:
	for value_variant in expected.keys():
		var value := int(value_variant)
		if _dist_zone(dist, value) != str(expected[value_variant]):
			return false
	return true

func _timing_registry_entries() -> Array:
	var catalog = _ensure_catalog_loaded()
	if catalog == null:
		return []
	var out: Array = []
	for entry_variant in catalog.get_all_timing_profiles(["C", "A"]):
		var entry: Dictionary = entry_variant.duplicate(true)
		var card: Dictionary = catalog.get_card(str(entry.get("card_id", "")))
		var raw: Dictionary = card.get("raw", {})
		entry["name"] = str(raw.get("Cname", raw.get("Aname", "")))
		out.append(entry)
	return out

func _timing_registry_coverage_payload(include_entries: bool = false) -> Dictionary:
	var catalog = _ensure_catalog_loaded()
	if catalog == null:
		return {
			"ok": false,
			"error": "CardCatalog autoload unavailable.",
		}
	var card_count := 0
	var slot_count := 0
	var missing: Array = []
	for card_key_variant in catalog.normalized_cards.keys():
		var card_key := str(card_key_variant)
		var card: Dictionary = catalog.normalized_cards[card_key]
		var group := str(card.get("group", ""))
		if not ["C", "A"].has(group):
			continue
		card_count += 1
		var skill_slots: Dictionary = card.get("skill_slots", {})
		for slot_key_variant in skill_slots.keys():
			var slot_key := str(slot_key_variant)
			slot_count += 1
			var profile: Dictionary = catalog.get_timing_profile(card_key, slot_key)
			if profile.is_empty() or Array(profile.get("timing_points", [])).is_empty():
				missing.append({
					"card_id": card_key,
					"slot": slot_key,
				})
	var payload := {
		"ok": missing.is_empty(),
		"card_count": card_count,
		"slot_count": slot_count,
		"missing": missing,
	}
	if include_entries:
		payload["entries"] = _timing_registry_entries()
	return payload

func _scenario_output(name: String, payload: Dictionary) -> int:
	var out := payload.duplicate(true)
	out["scenario"] = name
	print(JSON.stringify(out))
	if payload.has("code"):
		return int(payload.get("code", 0))
	if payload.has("ok") and not bool(payload.get("ok", false)):
		return 1
	return 0

func _verify_replay_file(path: String) -> Dictionary:
	if path == "":
		return {
			"ok": false,
			"code": 1,
			"error": "replay_log requires a file path.",
		}
	if not FileAccess.file_exists(path):
		return {
			"ok": false,
			"code": 2,
			"error": "Replay log not found: %s" % path,
			"path": path,
		}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"code": 3,
			"error": "Replay log could not be opened: %s" % path,
			"path": path,
		}
	var start_record: Dictionary = {}
	var dispatch_records: Array = []
	var history_count := 0
	while not file.eof_reached():
		var line := file.get_line().strip_edges()
		if line == "":
			continue
		var parsed: Variant = JSON.parse_string(line)
		if typeof(parsed) != TYPE_DICTIONARY:
			continue
		var record: Dictionary = parsed
		match str(record.get("record_type", "")):
			"replay_start":
				start_record = record
			"replay_dispatch":
				dispatch_records.append(record)
			"history":
				history_count += 1
	if start_record.is_empty():
		return {
			"ok": false,
			"code": 4,
			"error": "Replay log is missing a replay_start record.",
			"path": path,
			"dispatch_entries": dispatch_records.size(),
			"history_entries": history_count,
		}
	var config: Dictionary = start_record.get("config", {}).duplicate(true)
	var engine: RefCounted = MatchEngineRef.new()
	var initial_snapshot: Dictionary = engine.start_match(config)
	var expected_start_hash := str(start_record.get("snapshot_hash", ""))
	var actual_start_hash := str(RulesReducerRef.snapshot_hash(initial_snapshot))
	if actual_start_hash != expected_start_hash:
		var mismatch_start := {
			"ok": false,
			"code": 5,
			"error": "Initial snapshot hash mismatch.",
			"path": path,
			"expected_hash": expected_start_hash,
			"actual_hash": actual_start_hash,
			"dispatch_entries": dispatch_records.size(),
			"history_entries": history_count,
		}
		engine.cleanup()
		return mismatch_start
	for i in range(dispatch_records.size()):
		var record: Dictionary = dispatch_records[i]
		var result: Dictionary = engine.dispatch(record.get("action", {}).duplicate(true))
		var actual_hash := str(RulesReducerRef.snapshot_hash(result.get("snapshot", {})))
		var expected_hash := str(record.get("snapshot_hash", ""))
		if actual_hash != expected_hash:
			var mismatch_dispatch := {
				"ok": false,
				"code": 6,
				"error": "Dispatch snapshot hash mismatch.",
				"path": path,
				"dispatch_index": i + 1,
				"expected_hash": expected_hash,
				"actual_hash": actual_hash,
				"action": record.get("action", {}),
			}
			engine.cleanup()
			return mismatch_dispatch
		if int(result.get("winner_id", -1)) != int(record.get("winner_id", -1)):
			var mismatch_winner := {
				"ok": false,
				"code": 7,
				"error": "Winner mismatch during replay verification.",
				"path": path,
				"dispatch_index": i + 1,
				"expected_winner_id": int(record.get("winner_id", -1)),
				"actual_winner_id": int(result.get("winner_id", -1)),
				"action": record.get("action", {}),
			}
			engine.cleanup()
			return mismatch_winner
	var ok_result := {
		"ok": true,
		"code": 0,
		"path": path,
		"dispatch_entries": dispatch_records.size(),
		"history_entries": history_count,
		"start_hash": expected_start_hash,
		"final_hash": str(dispatch_records[dispatch_records.size() - 1].get("snapshot_hash", expected_start_hash)) if not dispatch_records.is_empty() else expected_start_hash,
	}
	engine.cleanup()
	return ok_result

func _run_smoke() -> int:
	_bootstrap_match()
	var gm = _gm()
	if gm == null:
		print("Smoke failed: GameManager autoload unavailable.")
		return 1
	for scene_path in [
		"res://Scenes/MainLobby.tscn",
		"res://Scenes/DeckBuilder.tscn",
		"res://Scenes/BattleScene.tscn",
	]:
		if not _load_scene_smoke(scene_path):
			return 3
	var snapshot: Dictionary = gm.game_state
	if not snapshot.has("players") or snapshot.players.size() != 2:
		print("Smoke failed: players not initialized.")
		return 2
	print(JSON.stringify({
		"phase": int(gm.current_phase),
		"turn": int(gm.turn_count),
		"dust_fall": int(gm.dust_fall_count),
		"players": snapshot.players.keys(),
		"log_path": gm.get_match_log_path(),
	}))
	return 0

func _run_scenario(name: String) -> int:
	var gm = _gm()
	if gm == null:
		print("Scenario failed: GameManager autoload unavailable.")
		return 1
	match name:
		"opening":
			_bootstrap_match()
			gm.request_reroll([])
			gm.request_advance_phase()
			print(JSON.stringify({
				"scenario": "opening",
				"phase": int(gm.current_phase),
				"active_player": int(gm.active_player_id),
			}))
			return 0
		"029_distribution":
			_bootstrap_match({
				1: ["001", "029", "003"],
				2: ["004", "020", "006"],
			})
			var p_state: Dictionary = gm.engine.game_state.players[1]
			p_state.dice.defense = [{"id": 1, "val": 2}, {"id": 2, "val": 2}]
			p_state.dice.attack = [{"id": 3, "val": 3}]
			p_state.dice.meditation = [{"id": 4, "val": 4}, {"id": 5, "val": 5}]
			gm.engine._rebuild_zone_distribution_029(1)
			var snapshot: Dictionary = gm.engine.get_snapshot()
			print(JSON.stringify({
				"scenario": "029_distribution",
				"defense": snapshot.players[1].dice.defense,
				"attack": snapshot.players[1].dice.attack,
				"meditation": snapshot.players[1].dice.meditation,
			}))
			return 0
		"029_reroll_rebuild":
			_bootstrap_match({
				1: ["001", "029", "003"],
				2: ["004", "020", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.REROLL
			gm.engine.active_player_id = 1
			var p_state_029: Dictionary = gm.engine.game_state.players[1]
			p_state_029.artifacts[1]["state"] = "left"
			p_state_029["reroll_actions_left"] = 1
			p_state_029.dice.defense = [{"id": 1, "val": 2}, {"id": 2, "val": 2}]
			p_state_029.dice.attack = [{"id": 3, "val": 3}]
			p_state_029.dice.meditation = [{"id": 4, "val": 4}, {"id": 5, "val": 5}]
			var result_029: Dictionary = gm.engine.dispatch({
				"type": "reroll_dice",
				"player_id": 1,
				"payload": {"dice_ids": [3]},
			})
			var snap_029: Dictionary = result_029.get("snapshot", {})
			return _scenario_output("029_reroll_rebuild", {
				"defense": _player_state(snap_029, 1).get("dice", {}).get("defense", []),
				"attack": _player_state(snap_029, 1).get("dice", {}).get("attack", []),
				"meditation": _player_state(snap_029, 1).get("dice", {}).get("meditation", []),
				"phase": int(snap_029.get("phase", -1)),
			})
		"artifact_side_prompt":
			_bootstrap_match({
				1: ["001", "029", "021"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var player_one: Dictionary = gm.engine.game_state.players[1]
			player_one.dice.meditation = [{"id": 999, "val": 5}]
			var result_side: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "choose", "consumed_dice_ids": [999]},
			})
			print(JSON.stringify({
				"scenario": "artifact_side_prompt",
				"prompt_kind": result_side.get("snapshot", {}).get("pending_trigger", {}).get("kind", ""),
				"prompt_options": result_side.get("snapshot", {}).get("pending_trigger", {}).get("options", []),
			}))
			return 0
		"stored_die_prompt":
			_bootstrap_match({
				1: ["034", "020", "003"],
				2: ["004", "029", "021"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var player_store: Dictionary = gm.engine.game_state.players[1]
			player_store.artifacts[0]["state"] = "left"
			player_store["034_store"] = [2, 4, 6]
			gm.engine._sync_034_store_to_artifact(1)
			var result_store: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": []},
			})
			print(JSON.stringify({
				"scenario": "stored_die_prompt",
				"prompt_kind": result_store.get("snapshot", {}).get("pending_trigger", {}).get("kind", ""),
				"prompt_options": result_store.get("snapshot", {}).get("pending_trigger", {}).get("options", []),
				"stored_dice": result_store.get("snapshot", {}).get("players", {}).get(1, {}).get("artifacts", [])[0].get("stored_dice", []),
			}))
			return 0
		"020_cancel_damage":
			_bootstrap_match({
				1: ["001", "029", "003"],
				2: ["004", "020", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var def_020: Dictionary = gm.engine.game_state.players[2]
			def_020.artifacts[1]["state"] = "left"
			def_020.artifacts[1]["stacks"] = 2
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 3,
				"unblockable": false,
				"die_val": 3,
				"defense_zone": "defense",
			}]
			var prompt_result_020: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var prompt_020: Dictionary = _pending_prompt(prompt_result_020.get("snapshot", {}))
			var resolved_020: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "cancel", "selection": []},
			})
			var snap_020: Dictionary = resolved_020.get("snapshot", {})
			return _scenario_output("020_cancel_damage", {
				"prompt_kind": str(prompt_020.get("kind", "")),
				"stacks_after": int(_player_state(snap_020, 2).get("artifacts", [])[1].get("stacks", -1)),
				"life_after": int(_player_state(snap_020, 2).get("life", -1)),
				"pending_attacks": snap_020.get("pending_attacks", []),
			})
		"020_activation_resolution":
			_bootstrap_match({
				1: ["004", "020", "003"],
				2: ["001", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_020_activation: Dictionary = gm.engine.game_state.players[1]
			p1_020_activation.dice.meditation = [{"id": 2010, "val": 4}]
			var resolve_020_activation: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 2, "side": "left", "consumed_dice_ids": [2010]},
			})
			var snap_020_activation: Dictionary = resolve_020_activation.get("snapshot", {})
			var p1_after_020_activation: Dictionary = _player_state(snap_020_activation, 1)
			var ok_020_activation: bool = str(p1_after_020_activation.get("artifacts", [])[1].get("state", "")) == "left" \
				and int(p1_after_020_activation.get("artifacts", [])[1].get("stacks", -1)) == 2 \
				and int(gm.engine._skill_logic().compute_attack_damage_bonus(1, gm.engine.game_state)) == 2 \
				and int(gm.engine.get_effective_speed(1)) == 4
			return _scenario_output("020_activation_resolution", {
				"ok": ok_020_activation,
				"col2_state": str(p1_after_020_activation.get("artifacts", [])[1].get("state", "")),
				"stacks": int(p1_after_020_activation.get("artifacts", [])[1].get("stacks", -1)),
				"attack_bonus": int(gm.engine._skill_logic().compute_attack_damage_bonus(1, gm.engine.game_state)),
				"speed": int(gm.engine.get_effective_speed(1)),
			})
		"A04_activation_resolution":
			_bootstrap_match({
				1: ["004", "A04", "003"],
				2: ["001", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_a04_activation: Dictionary = gm.engine.game_state.players[1]
			p1_a04_activation.dice.meditation = [{"id": 2040, "val": 4}]
			var resolve_a04_activation: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 2, "side": "right", "consumed_dice_ids": [2040]},
			})
			var snap_a04_activation: Dictionary = resolve_a04_activation.get("snapshot", {})
			var p1_after_a04_activation: Dictionary = _player_state(snap_a04_activation, 1)
			var ok_a04_activation: bool = str(p1_after_a04_activation.get("artifacts", [])[1].get("state", "")) == "right" \
				and int(p1_after_a04_activation.get("artifacts", [])[1].get("stacks", -1)) == 2 \
				and int(gm.engine.get_effective_speed(1)) == 6 \
				and int(gm.engine._skill_logic().compute_attack_damage_bonus(1, gm.engine.game_state)) == 0
			return _scenario_output("A04_activation_resolution", {
				"ok": ok_a04_activation,
				"col2_state": str(p1_after_a04_activation.get("artifacts", [])[1].get("state", "")),
				"stacks": int(p1_after_a04_activation.get("artifacts", [])[1].get("stacks", -1)),
				"speed": int(gm.engine.get_effective_speed(1)),
				"attack_bonus": int(gm.engine._skill_logic().compute_attack_damage_bonus(1, gm.engine.game_state)),
			})
		"009_true_damage_cancel":
			_bootstrap_match({
				1: ["004", "005", "006"],
				2: ["001", "002", "009"],
			})
			var p2_009: Dictionary = gm.engine.game_state.players[2]
			p2_009.artifacts[2]["active"] = true
			p2_009.dice.defense = [{"id": 9001, "val": 3}]
			p2_009.dice.attack = []
			p2_009.dice.meditation = []
			gm.engine._skill_logic()._deal_true_damage_from(1, 2, 4, gm.engine.game_state)
			var snap_009_start: Dictionary = gm.engine.get_snapshot()
			var prompt_009: Dictionary = _pending_prompt(snap_009_start)
			var resolved_009: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "009_defense:9001", "selection": []},
			})
			var snap_009: Dictionary = resolved_009.get("snapshot", {})
			return _scenario_output("009_true_damage_cancel", {
				"ok": str(prompt_009.get("kind", "")) == "009_true_damage_choice"
					and int(_player_state(snap_009, 2).get("life", -1)) == 50
					and _player_state(snap_009, 2).get("dice", {}).get("defense", []) == [],
				"prompt_kind": str(prompt_009.get("kind", "")),
				"p2_life_after": int(_player_state(snap_009, 2).get("life", -1)),
				"p2_defense_after": _player_state(snap_009, 2).get("dice", {}).get("defense", []),
			})
		"020_cancel_true_damage":
			_bootstrap_match({
				1: ["004", "005", "006"],
				2: ["001", "020", "003"],
			})
			var p2_020_true: Dictionary = gm.engine.game_state.players[2]
			p2_020_true.artifacts[1]["state"] = "left"
			p2_020_true.artifacts[1]["stacks"] = 1
			gm.engine._skill_logic()._deal_true_damage_from(1, 2, 4, gm.engine.game_state)
			var snap_020_true_start: Dictionary = gm.engine.get_snapshot()
			var prompt_020_true: Dictionary = _pending_prompt(snap_020_true_start)
			var resolved_020_true: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "cancel", "selection": []},
			})
			var snap_020_true: Dictionary = resolved_020_true.get("snapshot", {})
			return _scenario_output("020_cancel_true_damage", {
				"ok": str(prompt_020_true.get("kind", "")) == "cancel_damage_choice"
					and int(_player_state(snap_020_true, 2).get("life", -1)) == 50
					and int(_player_state(snap_020_true, 2).get("artifacts", [])[1].get("stacks", -1)) == 0,
				"prompt_player": int(prompt_020_true.get("player_id", prompt_020_true.get("player", 0))),
				"p2_life_after": int(_player_state(snap_020_true, 2).get("life", -1)),
				"stacks_after": int(_player_state(snap_020_true, 2).get("artifacts", [])[1].get("stacks", -1)),
			})
		"020_then_009_true_damage":
			_bootstrap_match({
				1: ["004", "005", "006"],
				2: ["001", "020", "009"],
			})
			var p2_combo: Dictionary = gm.engine.game_state.players[2]
			p2_combo.artifacts[1]["state"] = "left"
			p2_combo.artifacts[1]["stacks"] = 1
			p2_combo.artifacts[2]["active"] = true
			p2_combo.dice.defense = [{"id": 9011, "val": 4}]
			p2_combo.dice.attack = []
			p2_combo.dice.meditation = []
			gm.engine._skill_logic()._deal_true_damage_from(1, 2, 4, gm.engine.game_state)
			var first_prompt_combo: Dictionary = _pending_prompt(gm.engine.get_snapshot())
			var after_take_combo: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "take", "selection": []},
			})
			var second_prompt_combo: Dictionary = _pending_prompt(after_take_combo.get("snapshot", {}))
			var resolved_combo: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "009_defense:9011", "selection": []},
			})
			var snap_combo: Dictionary = resolved_combo.get("snapshot", {})
			return _scenario_output("020_then_009_true_damage", {
				"ok": int(first_prompt_combo.get("player_id", first_prompt_combo.get("player", 0))) == 1
					and str(second_prompt_combo.get("kind", "")) == "009_true_damage_choice"
					and int(_player_state(snap_combo, 2).get("life", -1)) == 50
					and int(_player_state(snap_combo, 2).get("artifacts", [])[1].get("stacks", -1)) == 1
					and _player_state(snap_combo, 2).get("dice", {}).get("defense", []) == [],
				"first_prompt_player": int(first_prompt_combo.get("player_id", first_prompt_combo.get("player", 0))),
				"second_prompt_kind": str(second_prompt_combo.get("kind", "")),
				"p2_life_after": int(_player_state(snap_combo, 2).get("life", -1)),
				"stacks_after": int(_player_state(snap_combo, 2).get("artifacts", [])[1].get("stacks", -1)),
			})
		"018_forced_ultimate":
			_bootstrap_match({
				1: ["001", "029", "003"],
				2: ["004", "020", "018"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var def_018: Dictionary = gm.engine.game_state.players[2]
			def_018.artifacts[2]["stacks"] = 4
			def_018.artifacts[2]["active"] = true
			def_018.artifacts[2]["charge"] = 3
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 2,
				"unblockable": false,
				"die_val": 2,
				"defense_zone": "defense",
			}]
			var prompt_result_018: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var prompt_018: Dictionary = _pending_prompt(prompt_result_018.get("snapshot", {}))
			var resolved_018: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "018_finish", "selection": []},
			})
			var snap_018: Dictionary = resolved_018.get("snapshot", {})
			var p2_018: Dictionary = _player_state(snap_018, 2)
			return _scenario_output("018_forced_ultimate", {
				"prompt_kind": str(prompt_018.get("kind", "")),
				"prompt_label": str(prompt_018.get("label", "")),
				"ultimate_used": bool(p2_018.get("ultimate_used", false)),
				"remaining_prompt": _pending_prompt(snap_018),
				"last_rerolled": p2_018.get("_last_rerolled_dice", []),
			})
		"024_prompt_flow":
			_bootstrap_match({
				1: ["001", "029", "024"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_024: Dictionary = gm.engine.game_state.players[1]
			var p2_024: Dictionary = gm.engine.game_state.players[2]
			p1_024.dice.meditation = [{"id": 501, "val": 5}]
			p2_024.dice.attack = [{"id": 601, "val": 6}]
			var start_024: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [501]},
			})
			var choose_die_prompt: Dictionary = _pending_prompt(start_024.get("snapshot", {}))
			var after_die_024: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_die:2:attack:601", "selection": []},
			})
			var choose_zone_prompt: Dictionary = _pending_prompt(after_die_024.get("snapshot", {}))
			var resolved_024: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_zone:2:defense:601", "selection": []},
			})
			var snap_024: Dictionary = resolved_024.get("snapshot", {})
			var p2_after_024: Dictionary = _player_state(snap_024, 2)
			var p2_defense_024: Array = p2_after_024.get("dice", {}).get("defense", [])
			var p2_attack_024: Array = p2_after_024.get("dice", {}).get("attack", [])
			var moved_024: bool = false
			for die_obj_024 in p2_defense_024:
				if int(die_obj_024.get("id", 0)) == 601 and int(die_obj_024.get("val", 0)) == 6:
					moved_024 = true
					break
			return _scenario_output("024_prompt_flow", {
				"ok": str(choose_die_prompt.get("kind", "")) == "select_die_then_zone" and str(choose_zone_prompt.get("kind", "")) == "select_die_then_zone" and moved_024 and p2_attack_024.is_empty(),
				"first_prompt": str(choose_die_prompt.get("kind", "")),
				"second_prompt": str(choose_zone_prompt.get("kind", "")),
				"p2_defense": p2_defense_024,
				"p2_attack": p2_attack_024,
			})
		"024_invalid_charge_choice":
			# 验证 024 充能第一段 prompt 在非法骰子输入时不会吞掉流程。
			_bootstrap_match({
				1: ["001", "029", "024"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_024_invalid_charge: Dictionary = gm.engine.game_state.players[1]
			var p2_024_invalid_charge: Dictionary = gm.engine.game_state.players[2]
			p1_024_invalid_charge.dice.meditation = [{"id": 511, "val": 5}]
			p2_024_invalid_charge.dice.attack = [{"id": 611, "val": 6}]
			var start_024_invalid_charge: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [511]},
			})
			var invalid_024_charge: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_die:2:attack:9999", "selection": []},
			})
			var invalid_024_charge_snap: Dictionary = invalid_024_charge.get("snapshot", {})
			var invalid_024_charge_prompt: Dictionary = _pending_prompt(invalid_024_charge_snap)
			var p2_after_invalid_024_charge: Dictionary = _player_state(invalid_024_charge_snap, 2)
			return _scenario_output("024_invalid_charge_choice", {
				"ok": str(_pending_prompt(start_024_invalid_charge.get("snapshot", {})).get("kind", "")) == "select_die_then_zone" \
					and str(invalid_024_charge_prompt.get("kind", "")) == "select_die_then_zone" \
					and str(invalid_024_charge_prompt.get("context", {}).get("stage", "")) == "choose_die" \
					and int(p2_after_invalid_024_charge.get("dice", {}).get("attack", []).size()) == 1 \
					and int(p2_after_invalid_024_charge.get("dice", {}).get("defense", []).size()) == 1,
				"prompt_kind": str(invalid_024_charge_prompt.get("kind", "")),
				"prompt_stage": str(invalid_024_charge_prompt.get("context", {}).get("stage", "")),
				"p2_attack": p2_after_invalid_024_charge.get("dice", {}).get("attack", []),
				"p2_defense": p2_after_invalid_024_charge.get("dice", {}).get("defense", []),
			})
		"024_invalid_direction_choice":
			# 验证 024 必杀方向选择阶段遇到非法输入时，会停留在方向 prompt。
			_bootstrap_match({
				1: ["001", "029", "024"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_024_invalid_dir: Dictionary = gm.engine.game_state.players[1]
			var p2_024_invalid_dir: Dictionary = gm.engine.game_state.players[2]
			p1_024_invalid_dir.artifacts[2]["active"] = true
			p1_024_invalid_dir.artifacts[2]["charge"] = 4
			p1_024_invalid_dir.dice.defense = [{"id": 1121, "val": 1}]
			p1_024_invalid_dir.dice.attack = [{"id": 1122, "val": 2}]
			p1_024_invalid_dir.dice.meditation = [{"id": 1123, "val": 3}]
			p2_024_invalid_dir.dice.defense = [{"id": 1221, "val": 4}]
			p2_024_invalid_dir.dice.attack = [{"id": 1222, "val": 5}]
			p2_024_invalid_dir.dice.meditation = [{"id": 1223, "val": 6}]
			var start_024_invalid_dir: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirmed_024_invalid_dir: Dictionary = _confirm_effect_prompts(start_024_invalid_dir)
			var invalid_024_dir: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_dir:invalid", "selection": []},
			})
			var invalid_024_dir_snap: Dictionary = invalid_024_dir.get("snapshot", {})
			var invalid_024_dir_prompt: Dictionary = _pending_prompt(invalid_024_dir_snap)
			return _scenario_output("024_invalid_direction_choice", {
				"ok": str(invalid_024_dir_prompt.get("kind", "")) == "024_ultimate_direction" \
					and int(invalid_024_dir_snap.get("pending_effects", []).size()) == 1 \
					and int(_player_state(invalid_024_dir_snap, 1).get("dice", {}).get("defense", []).size()) == 1 \
					and int(_player_state(invalid_024_dir_snap, 2).get("dice", {}).get("meditation", []).size()) == 1,
				"prompt_kind": str(invalid_024_dir_prompt.get("kind", "")),
				"pending_effects": invalid_024_dir_snap.get("pending_effects", []),
				"ultimate_used": bool(_player_state(invalid_024_dir_snap, 1).get("ultimate_used", false)),
			})
		"024_invalid_selection_choice":
			# 验证 024 必杀批量选骰阶段遇到非法输入时，不会移动任何骰子，也不会丢失 pending_effect。
			_bootstrap_match({
				1: ["001", "029", "024"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_024_invalid_pick: Dictionary = gm.engine.game_state.players[1]
			var p2_024_invalid_pick: Dictionary = gm.engine.game_state.players[2]
			p1_024_invalid_pick.artifacts[2]["active"] = true
			p1_024_invalid_pick.artifacts[2]["charge"] = 4
			p1_024_invalid_pick.dice.defense = [{"id": 1131, "val": 1}]
			p1_024_invalid_pick.dice.attack = [{"id": 1132, "val": 2}]
			p1_024_invalid_pick.dice.meditation = [{"id": 1133, "val": 3}]
			p2_024_invalid_pick.dice.defense = [{"id": 1231, "val": 4}]
			p2_024_invalid_pick.dice.attack = [{"id": 1232, "val": 5}]
			p2_024_invalid_pick.dice.meditation = [{"id": 1233, "val": 6}]
			var start_024_invalid_pick: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirmed_024_invalid_pick: Dictionary = _confirm_effect_prompts(start_024_invalid_pick)
			var choose_dir_024_invalid_pick: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_dir:clockwise", "selection": []},
			})
			var invalid_024_pick: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_ult_pick:2:attack:9999", "selection": []},
			})
			var invalid_024_pick_snap: Dictionary = invalid_024_pick.get("snapshot", {})
			var invalid_024_pick_prompt: Dictionary = _pending_prompt(invalid_024_pick_snap)
			return _scenario_output("024_invalid_selection_choice", {
				"ok": str(_pending_prompt(choose_dir_024_invalid_pick.get("snapshot", {})).get("kind", "")) == "024_ultimate_selection" \
					and str(invalid_024_pick_prompt.get("kind", "")) == "024_ultimate_selection" \
					and int(invalid_024_pick_snap.get("pending_effects", []).size()) == 1 \
					and int(_player_state(invalid_024_pick_snap, 1).get("dice", {}).get("defense", []).size()) == 1 \
					and int(_player_state(invalid_024_pick_snap, 2).get("dice", {}).get("attack", []).size()) == 1 \
					and int(_player_state(invalid_024_pick_snap, 1).get("dice", {}).get("meditation", []).size()) == 1,
				"prompt_kind": str(invalid_024_pick_prompt.get("kind", "")),
				"pending_effects": invalid_024_pick_snap.get("pending_effects", []),
				"p1_dice": _player_state(invalid_024_pick_snap, 1).get("dice", {}),
				"p2_dice": _player_state(invalid_024_pick_snap, 2).get("dice", {}),
			})
		"024_full_rotation":
			# 顺时针完整回归：确认“选满前不移动，选满后统一结算，收尾不残留 pending_effects”。
			_bootstrap_match({
				1: ["001", "029", "024"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_024_ult: Dictionary = gm.engine.game_state.players[1]
			var p2_024_ult: Dictionary = gm.engine.game_state.players[2]
			p1_024_ult.artifacts[2]["active"] = true
			p1_024_ult.artifacts[2]["charge"] = 4
			p1_024_ult.dice.defense = [{"id": 1101, "val": 1}, {"id": 1102, "val": 2}]
			p1_024_ult.dice.attack = [{"id": 1103, "val": 3}, {"id": 1104, "val": 4}, {"id": 1105, "val": 5}, {"id": 1106, "val": 6}]
			p1_024_ult.dice.meditation = [{"id": 1107, "val": 1}]
			p2_024_ult.dice.defense = [{"id": 1201, "val": 2}, {"id": 1202, "val": 3}, {"id": 1203, "val": 4}]
			p2_024_ult.dice.attack = []
			p2_024_ult.dice.meditation = [{"id": 1204, "val": 5}, {"id": 1205, "val": 6}]
			var start_024_ult: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirm_prompt_024_ult: Dictionary = _pending_prompt(start_024_ult.get("snapshot", {}))
			var confirmed_024_ult: Dictionary = _confirm_effect_prompts(start_024_ult)
			var direction_prompt_024_ult: Dictionary = _pending_prompt(confirmed_024_ult.get("snapshot", {}))
			var choose_direction_024_ult: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_dir:clockwise", "selection": []},
			})
			var selection_prompt_024_ult: Dictionary = _pending_prompt(choose_direction_024_ult.get("snapshot", {}))
			var first_pick_024_ult: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_ult_pick:1:defense:1101", "selection": []},
			})
			var mid_prompt_024_ult: Dictionary = _pending_prompt(first_pick_024_ult.get("snapshot", {}))
			var first_pick_snap_024_ult: Dictionary = first_pick_024_ult.get("snapshot", {})
			var p1_after_first_pick_024_ult: Dictionary = _player_state(first_pick_snap_024_ult, 1)
			var p2_after_first_pick_024_ult: Dictionary = _player_state(first_pick_snap_024_ult, 2)
			var no_move_before_finish_024 := int(p1_after_first_pick_024_ult.get("dice", {}).get("defense", []).size()) == 2 \
				and int(p1_after_first_pick_024_ult.get("dice", {}).get("attack", []).size()) == 4 \
				and int(p1_after_first_pick_024_ult.get("dice", {}).get("meditation", []).size()) == 1 \
				and int(p2_after_first_pick_024_ult.get("dice", {}).get("defense", []).size()) == 3 \
				and int(p2_after_first_pick_024_ult.get("dice", {}).get("meditation", []).size()) == 2
			var remaining_choices_024_ult := [
				"024_ult_pick:1:defense:1102",
				"024_ult_pick:1:attack:1103",
				"024_ult_pick:1:attack:1104",
				"024_ult_pick:1:attack:1105",
				"024_ult_pick:1:meditation:1107",
				"024_ult_pick:2:defense:1201",
				"024_ult_pick:2:defense:1202",
				"024_ult_pick:2:defense:1203",
				"024_ult_pick:2:meditation:1204",
				"024_ult_pick:2:meditation:1205",
			]
			var current_024_ult: Dictionary = first_pick_024_ult
			for choice_024_ult_variant in remaining_choices_024_ult:
				current_024_ult = gm.engine.dispatch({
					"type": "respond_prompt",
					"player_id": 1,
					"payload": {"choice": str(choice_024_ult_variant), "selection": []},
				})
			var final_snap_024_ult: Dictionary = current_024_ult.get("snapshot", {})
			var p1_final_024_ult: Dictionary = _player_state(final_snap_024_ult, 1)
			var p2_final_024_ult: Dictionary = _player_state(final_snap_024_ult, 2)
			var p1_defense_ids_024: Array = []
			for die_obj_variant_024 in p1_final_024_ult.get("dice", {}).get("defense", []):
				p1_defense_ids_024.append(int(Dictionary(die_obj_variant_024).get("id", 0)))
			var p1_attack_ids_024: Array = []
			for die_obj_variant_024 in p1_final_024_ult.get("dice", {}).get("attack", []):
				p1_attack_ids_024.append(int(Dictionary(die_obj_variant_024).get("id", 0)))
			var p1_meditation_ids_024: Array = []
			for die_obj_variant_024 in p1_final_024_ult.get("dice", {}).get("meditation", []):
				p1_meditation_ids_024.append(int(Dictionary(die_obj_variant_024).get("id", 0)))
			var p2_defense_ids_024: Array = []
			for die_obj_variant_024 in p2_final_024_ult.get("dice", {}).get("defense", []):
				p2_defense_ids_024.append(int(Dictionary(die_obj_variant_024).get("id", 0)))
			var p2_attack_ids_024: Array = []
			for die_obj_variant_024 in p2_final_024_ult.get("dice", {}).get("attack", []):
				p2_attack_ids_024.append(int(Dictionary(die_obj_variant_024).get("id", 0)))
			var p2_meditation_ids_024: Array = []
			for die_obj_variant_024 in p2_final_024_ult.get("dice", {}).get("meditation", []):
				p2_meditation_ids_024.append(int(Dictionary(die_obj_variant_024).get("id", 0)))
			var ok_024_ult: bool = str(confirm_prompt_024_ult.get("kind", "")) == "effect_confirmation" \
				and str(direction_prompt_024_ult.get("kind", "")) == "024_ultimate_direction" \
				and str(selection_prompt_024_ult.get("kind", "")) == "024_ultimate_selection" \
				and str(mid_prompt_024_ult.get("kind", "")) == "024_ultimate_selection" \
				and no_move_before_finish_024 \
				and _pending_prompt(final_snap_024_ult).is_empty() \
				and final_snap_024_ult.get("pending_effects", []).is_empty() \
				and bool(p1_final_024_ult.get("ultimate_used", false)) \
				and p1_defense_ids_024 == [1204, 1205] \
				and p1_attack_ids_024 == [1106, 1101, 1102] \
				and p1_meditation_ids_024 == [1103, 1104, 1105] \
				and p2_defense_ids_024 == [1107] \
				and p2_attack_ids_024 == [1201, 1202, 1203] \
				and p2_meditation_ids_024.is_empty()
			return _scenario_output("024_full_rotation", {
				"ok": ok_024_ult,
				"confirm_prompt": str(confirm_prompt_024_ult.get("kind", "")),
				"direction_prompt": str(direction_prompt_024_ult.get("kind", "")),
				"selection_prompt": str(selection_prompt_024_ult.get("kind", "")),
				"mid_prompt": str(mid_prompt_024_ult.get("kind", "")),
				"no_move_before_finish": no_move_before_finish_024,
				"final_prompt": str(_pending_prompt(final_snap_024_ult).get("kind", "")),
				"pending_effects": final_snap_024_ult.get("pending_effects", []),
				"p1_defense": p1_defense_ids_024,
				"p1_attack": p1_attack_ids_024,
				"p1_meditation": p1_meditation_ids_024,
				"p2_defense": p2_defense_ids_024,
				"p2_attack": p2_attack_ids_024,
				"p2_meditation": p2_meditation_ids_024,
			})
		"024_full_rotation_counterclockwise":
			# 逆时针完整回归：与顺时针使用同一套规则，但目的区域映射相反。
			_bootstrap_match({
				1: ["001", "029", "024"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_024_ccw: Dictionary = gm.engine.game_state.players[1]
			var p2_024_ccw: Dictionary = gm.engine.game_state.players[2]
			p1_024_ccw.artifacts[2]["active"] = true
			p1_024_ccw.artifacts[2]["charge"] = 4
			p1_024_ccw.dice.defense = [{"id": 1111, "val": 1}, {"id": 1112, "val": 2}]
			p1_024_ccw.dice.attack = [{"id": 1113, "val": 3}, {"id": 1114, "val": 4}, {"id": 1115, "val": 5}, {"id": 1116, "val": 6}]
			p1_024_ccw.dice.meditation = [{"id": 1117, "val": 1}]
			p2_024_ccw.dice.defense = [{"id": 1211, "val": 2}, {"id": 1212, "val": 3}, {"id": 1213, "val": 4}]
			p2_024_ccw.dice.attack = []
			p2_024_ccw.dice.meditation = [{"id": 1214, "val": 5}, {"id": 1215, "val": 6}]
			var start_024_ccw: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirm_prompt_024_ccw: Dictionary = _pending_prompt(start_024_ccw.get("snapshot", {}))
			var confirmed_024_ccw: Dictionary = _confirm_effect_prompts(start_024_ccw)
			var direction_prompt_024_ccw: Dictionary = _pending_prompt(confirmed_024_ccw.get("snapshot", {}))
			var choose_direction_024_ccw: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_dir:counterclockwise", "selection": []},
			})
			var selection_prompt_024_ccw: Dictionary = _pending_prompt(choose_direction_024_ccw.get("snapshot", {}))
			var first_pick_024_ccw: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "024_ult_pick:1:defense:1111", "selection": []},
			})
			var mid_prompt_024_ccw: Dictionary = _pending_prompt(first_pick_024_ccw.get("snapshot", {}))
			var first_pick_snap_024_ccw: Dictionary = first_pick_024_ccw.get("snapshot", {})
			var p1_after_first_pick_024_ccw: Dictionary = _player_state(first_pick_snap_024_ccw, 1)
			var p2_after_first_pick_024_ccw: Dictionary = _player_state(first_pick_snap_024_ccw, 2)
			var no_move_before_finish_024_ccw: bool = int(p1_after_first_pick_024_ccw.get("dice", {}).get("defense", []).size()) == 2 \
				and int(p1_after_first_pick_024_ccw.get("dice", {}).get("attack", []).size()) == 4 \
				and int(p1_after_first_pick_024_ccw.get("dice", {}).get("meditation", []).size()) == 1 \
				and int(p2_after_first_pick_024_ccw.get("dice", {}).get("defense", []).size()) == 3 \
				and int(p2_after_first_pick_024_ccw.get("dice", {}).get("meditation", []).size()) == 2
			var remaining_choices_024_ccw: Array = [
				"024_ult_pick:1:defense:1112",
				"024_ult_pick:1:attack:1113",
				"024_ult_pick:1:attack:1114",
				"024_ult_pick:1:attack:1115",
				"024_ult_pick:1:meditation:1117",
				"024_ult_pick:2:defense:1211",
				"024_ult_pick:2:defense:1212",
				"024_ult_pick:2:defense:1213",
				"024_ult_pick:2:meditation:1214",
				"024_ult_pick:2:meditation:1215",
			]
			var current_024_ccw: Dictionary = first_pick_024_ccw
			for choice_024_ccw_variant in remaining_choices_024_ccw:
				current_024_ccw = gm.engine.dispatch({
					"type": "respond_prompt",
					"player_id": 1,
					"payload": {"choice": str(choice_024_ccw_variant), "selection": []},
				})
			var final_snap_024_ccw: Dictionary = current_024_ccw.get("snapshot", {})
			var p1_final_024_ccw: Dictionary = _player_state(final_snap_024_ccw, 1)
			var p2_final_024_ccw: Dictionary = _player_state(final_snap_024_ccw, 2)
			var p1_defense_ids_024_ccw: Array = []
			for die_obj_variant_024_ccw in p1_final_024_ccw.get("dice", {}).get("defense", []):
				p1_defense_ids_024_ccw.append(int(Dictionary(die_obj_variant_024_ccw).get("id", 0)))
			var p1_attack_ids_024_ccw: Array = []
			for die_obj_variant_024_ccw in p1_final_024_ccw.get("dice", {}).get("attack", []):
				p1_attack_ids_024_ccw.append(int(Dictionary(die_obj_variant_024_ccw).get("id", 0)))
			var p1_meditation_ids_024_ccw: Array = []
			for die_obj_variant_024_ccw in p1_final_024_ccw.get("dice", {}).get("meditation", []):
				p1_meditation_ids_024_ccw.append(int(Dictionary(die_obj_variant_024_ccw).get("id", 0)))
			var p2_defense_ids_024_ccw: Array = []
			for die_obj_variant_024_ccw in p2_final_024_ccw.get("dice", {}).get("defense", []):
				p2_defense_ids_024_ccw.append(int(Dictionary(die_obj_variant_024_ccw).get("id", 0)))
			var p2_attack_ids_024_ccw: Array = []
			for die_obj_variant_024_ccw in p2_final_024_ccw.get("dice", {}).get("attack", []):
				p2_attack_ids_024_ccw.append(int(Dictionary(die_obj_variant_024_ccw).get("id", 0)))
			var p2_meditation_ids_024_ccw: Array = []
			for die_obj_variant_024_ccw in p2_final_024_ccw.get("dice", {}).get("meditation", []):
				p2_meditation_ids_024_ccw.append(int(Dictionary(die_obj_variant_024_ccw).get("id", 0)))
			var ok_024_ccw: bool = str(confirm_prompt_024_ccw.get("kind", "")) == "effect_confirmation" \
				and str(direction_prompt_024_ccw.get("kind", "")) == "024_ultimate_direction" \
				and str(selection_prompt_024_ccw.get("kind", "")) == "024_ultimate_selection" \
				and str(mid_prompt_024_ccw.get("kind", "")) == "024_ultimate_selection" \
				and no_move_before_finish_024_ccw \
				and _pending_prompt(final_snap_024_ccw).is_empty() \
				and final_snap_024_ccw.get("pending_effects", []).is_empty() \
				and bool(p1_final_024_ccw.get("ultimate_used", false)) \
				and p1_defense_ids_024_ccw == [1113, 1114, 1115] \
				and p1_attack_ids_024_ccw == [1116, 1117] \
				and p1_meditation_ids_024_ccw == [1211, 1212, 1213] \
				and p2_defense_ids_024_ccw.is_empty() \
				and p2_attack_ids_024_ccw == [1214, 1215] \
				and p2_meditation_ids_024_ccw == [1111, 1112]
			return _scenario_output("024_full_rotation_counterclockwise", {
				"ok": ok_024_ccw,
				"confirm_prompt": str(confirm_prompt_024_ccw.get("kind", "")),
				"direction_prompt": str(direction_prompt_024_ccw.get("kind", "")),
				"selection_prompt": str(selection_prompt_024_ccw.get("kind", "")),
				"mid_prompt": str(mid_prompt_024_ccw.get("kind", "")),
				"no_move_before_finish": no_move_before_finish_024_ccw,
				"final_prompt": str(_pending_prompt(final_snap_024_ccw).get("kind", "")),
				"pending_effects": final_snap_024_ccw.get("pending_effects", []),
				"p1_defense": p1_defense_ids_024_ccw,
				"p1_attack": p1_attack_ids_024_ccw,
				"p1_meditation": p1_meditation_ids_024_ccw,
				"p2_defense": p2_defense_ids_024_ccw,
				"p2_attack": p2_attack_ids_024_ccw,
				"p2_meditation": p2_meditation_ids_024_ccw,
			})
		"015_ultimate_stacks":
			_bootstrap_match({
				1: ["001", "029", "015"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_015: Dictionary = gm.engine.game_state.players[1]
			p1_015.artifacts[2]["active"] = true
			p1_015.artifacts[2]["charge"] = 2
			p1_015.artifacts[2]["stacks"] = 1
			p1_015["life"] = 13
			var start_015: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirm_prompt_015: Dictionary = _pending_prompt(start_015.get("snapshot", {}))
			var resolved_015: Dictionary = _confirm_effect_prompts(start_015)
			var snap_015: Dictionary = resolved_015.get("snapshot", {})
			var p1_after_015: Dictionary = _player_state(snap_015, 1)
			var ok_015: bool = str(confirm_prompt_015.get("kind", "")) == "effect_confirmation" \
				and _pending_prompt(snap_015).is_empty() \
				and bool(p1_after_015.get("ultimate_used", false)) \
				and int(p1_after_015.get("artifacts", [])[2].get("stacks", -1)) == 4 \
				and int(p1_after_015.get("artifacts", [])[2].get("charge", -1)) == 0 \
				and not bool(p1_after_015.get("artifacts", [])[2].get("active", true))
			return _scenario_output("015_ultimate_stacks", {
				"ok": ok_015,
				"confirm_prompt": str(confirm_prompt_015.get("kind", "")),
				"final_prompt": str(_pending_prompt(snap_015).get("kind", "")),
				"stacks": int(p1_after_015.get("artifacts", [])[2].get("stacks", -1)),
				"charge": int(p1_after_015.get("artifacts", [])[2].get("charge", -1)),
				"active": bool(p1_after_015.get("artifacts", [])[2].get("active", true)),
			})
		"030_ultimate_disable_continuous":
			_bootstrap_match({
				1: ["001", "029", "030"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_030: Dictionary = gm.engine.game_state.players[1]
			p1_030.artifacts[2]["active"] = true
			p1_030.artifacts[2]["charge"] = 2
			p1_030["life"] = 25
			p1_030.dice.attack = []
			p1_030.dice.defense = []
			p1_030.dice.meditation = [
				{"id": 1301, "val": 1},
				{"id": 1302, "val": 2},
				{"id": 1303, "val": 3},
				{"id": 1304, "val": 4},
			]
			var start_030: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": [1301, 1302, 1303, 1304]},
			})
			var confirm_prompt_030: Dictionary = _pending_prompt(start_030.get("snapshot", {}))
			var resolved_030: Dictionary = _confirm_effect_prompts(start_030)
			var snap_030: Dictionary = resolved_030.get("snapshot", {})
			var p1_after_030: Dictionary = _player_state(snap_030, 1)
			var ok_030: bool = str(confirm_prompt_030.get("kind", "")) == "effect_confirmation" \
				and _pending_prompt(snap_030).is_empty() \
				and bool(p1_after_030.get("ultimate_used", false)) \
				and int(p1_after_030.get("life", -1)) == 35 \
				and int(p1_after_030.get("dice", {}).get("attack", []).size()) == 3 \
				and int(p1_after_030.get("dice", {}).get("defense", []).size()) == 3 \
				and int(p1_after_030.get("dice", {}).get("meditation", []).size()) == 0 \
				and bool(p1_after_030.get("030_continuous_disabled", false))
			return _scenario_output("030_ultimate_disable_continuous", {
				"ok": ok_030,
				"confirm_prompt": str(confirm_prompt_030.get("kind", "")),
				"final_prompt": str(_pending_prompt(snap_030).get("kind", "")),
				"life_after": int(p1_after_030.get("life", -1)),
				"attack_count": int(p1_after_030.get("dice", {}).get("attack", []).size()),
				"defense_count": int(p1_after_030.get("dice", {}).get("defense", []).size()),
				"meditation_count": int(p1_after_030.get("dice", {}).get("meditation", []).size()),
				"continuous_disabled": bool(p1_after_030.get("030_continuous_disabled", false)),
			})
		"A07_ultimate_disable_continuous":
			_bootstrap_match({
				1: ["001", "029", "A07"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_A07_ult: Dictionary = gm.engine.game_state.players[1]
			var p2_A07_ult: Dictionary = gm.engine.game_state.players[2]
			p1_A07_ult.artifacts[2]["active"] = true
			p1_A07_ult.artifacts[2]["charge"] = 2
			p1_A07_ult.dice.attack = [{"id": 1401, "val": 4}, {"id": 1402, "val": 5}]
			p2_A07_ult.dice.defense = [{"id": 1403, "val": 1}, {"id": 1404, "val": 2}, {"id": 1405, "val": 3}, {"id": 1406, "val": 6}]
			var start_A07_ult: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirm_prompt_A07_ult: Dictionary = _pending_prompt(start_A07_ult.get("snapshot", {}))
			var resolved_A07_ult: Dictionary = _confirm_effect_prompts(start_A07_ult)
			var snap_A07_ult: Dictionary = resolved_A07_ult.get("snapshot", {})
			var p1_after_A07_ult: Dictionary = _player_state(snap_A07_ult, 1)
			var p2_after_A07_ult: Dictionary = _player_state(snap_A07_ult, 2)
			var ok_A07_ult: bool = str(confirm_prompt_A07_ult.get("kind", "")) == "effect_confirmation" \
				and _pending_prompt(snap_A07_ult).is_empty() \
				and bool(p1_after_A07_ult.get("ultimate_used", false)) \
				and int(p2_after_A07_ult.get("dice", {}).get("defense", []).size()) == 2 \
				and bool(snap_A07_ult.get("disable_continuous_until_turn_end", false))
			return _scenario_output("A07_ultimate_disable_continuous", {
				"ok": ok_A07_ult,
				"confirm_prompt": str(confirm_prompt_A07_ult.get("kind", "")),
				"final_prompt": str(_pending_prompt(snap_A07_ult).get("kind", "")),
				"p2_defense_count": int(p2_after_A07_ult.get("dice", {}).get("defense", []).size()),
				"disable_continuous": bool(snap_A07_ult.get("disable_continuous_until_turn_end", false)),
			})
		"009_ultimate_refill":
			_bootstrap_match({
				1: ["001", "029", "009"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_009_ult: Dictionary = gm.engine.game_state.players[1]
			p1_009_ult.artifacts[2]["active"] = true
			p1_009_ult.artifacts[2]["charge"] = 3
			p1_009_ult.dice.attack = [{"id": 1501, "val": 6}]
			p1_009_ult.dice.defense = [{"id": 1502, "val": 1}]
			p1_009_ult.dice.meditation = [{"id": 1503, "val": 5}]
			var start_009_ult: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirm_prompt_009_ult: Dictionary = _pending_prompt(start_009_ult.get("snapshot", {}))
			var resolved_009_ult: Dictionary = _confirm_effect_prompts(start_009_ult)
			var snap_009_ult: Dictionary = resolved_009_ult.get("snapshot", {})
			var p1_after_009_ult: Dictionary = _player_state(snap_009_ult, 1)
			var ok_009_ult: bool = str(confirm_prompt_009_ult.get("kind", "")) == "effect_confirmation" \
				and _pending_prompt(snap_009_ult).is_empty() \
				and bool(p1_after_009_ult.get("ultimate_used", false)) \
				and int(p1_after_009_ult.get("dice", {}).get("attack", []).size()) == 0 \
				and int(p1_after_009_ult.get("dice", {}).get("meditation", []).size()) == 0 \
				and int(p1_after_009_ult.get("dice", {}).get("defense", []).size()) == int(p1_after_009_ult.get("will", -1)) \
				and int(snap_009_ult.get("phase", -1)) == gm.GamePhase.END \
				and not bool(p1_after_009_ult.get("force_end_main", false))
			return _scenario_output("009_ultimate_refill", {
				"ok": ok_009_ult,
				"confirm_prompt": str(confirm_prompt_009_ult.get("kind", "")),
				"final_prompt": str(_pending_prompt(snap_009_ult).get("kind", "")),
				"phase": int(snap_009_ult.get("phase", -1)),
				"attack_count": int(p1_after_009_ult.get("dice", {}).get("attack", []).size()),
				"defense_count": int(p1_after_009_ult.get("dice", {}).get("defense", []).size()),
				"meditation_count": int(p1_after_009_ult.get("dice", {}).get("meditation", []).size()),
				"force_end_main": bool(p1_after_009_ult.get("force_end_main", false)),
			})
		"009_charge_target_prompt":
			_bootstrap_match({
				1: ["001", "029", "009"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_009: Dictionary = gm.engine.game_state.players[1]
			var p2_009: Dictionary = gm.engine.game_state.players[2]
			p1_009.dice.meditation = [{"id": 711, "val": 5}]
			p2_009.dice.attack = [{"id": 712, "val": 6}, {"id": 713, "val": 2}]
			var start_009: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [711]},
			})
			var prompt_009: Dictionary = _pending_prompt(start_009.get("snapshot", {}))
			var resolved_009: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:attack:713", "selection": []},
			})
			var snap_009: Dictionary = resolved_009.get("snapshot", {})
			var p2_attack_009: Array = _player_state(snap_009, 2).get("dice", {}).get("attack", [])
			var found_712 := false
			var found_713 := false
			for die_obj_009 in p2_attack_009:
				if int(die_obj_009.get("id", 0)) == 712 and int(die_obj_009.get("val", 0)) == 6:
					found_712 = true
				if int(die_obj_009.get("id", 0)) == 713 and int(die_obj_009.get("val", 0)) == 1:
					found_713 = true
			return _scenario_output("009_charge_target_prompt", {
				"ok": str(prompt_009.get("kind", "")) == "effect_target_selection" and found_712 and found_713 and p2_attack_009.size() == 2,
				"prompt_kind": str(prompt_009.get("kind", "")),
				"p2_attack": p2_attack_009,
			})
		"021_charge_progression":
			_bootstrap_match({
				1: ["001", "029", "021"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_021: Dictionary = gm.engine.game_state.players[1]
			p1_021.life = 20
			p1_021.artifacts[2]["charge"] = 0
			p1_021.artifacts[2]["stacks"] = 0
			p1_021.artifacts[2]["active"] = false
			p1_021.dice.meditation = [{"id": 801, "val": 5}, {"id": 802, "val": 6}]
			var first_021: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [801]},
			})
			var first_snap_021: Dictionary = first_021.get("snapshot", {})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var second_021: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [802]},
			})
			var second_snap_021: Dictionary = second_021.get("snapshot", {})
			var p1_first_021: Dictionary = _player_state(first_snap_021, 1)
			var p1_second_021: Dictionary = _player_state(second_snap_021, 1)
			return _scenario_output("021_charge_progression", {
				"ok": int(p1_first_021.get("artifacts", [])[2].get("charge", -1)) == 1 and int(p1_first_021.get("artifacts", [])[2].get("stacks", -1)) == 1 and bool(p1_first_021.get("artifacts", [])[2].get("active", false)) and int(p1_first_021.get("life", -1)) == 12 and int(p1_second_021.get("artifacts", [])[2].get("charge", -1)) == 1 and int(p1_second_021.get("artifacts", [])[2].get("stacks", -1)) == 2 and int(p1_second_021.get("life", -1)) == 14,
				"first_charge": int(p1_first_021.get("artifacts", [])[2].get("charge", -1)),
				"first_stacks": int(p1_first_021.get("artifacts", [])[2].get("stacks", -1)),
				"first_active": bool(p1_first_021.get("artifacts", [])[2].get("active", false)),
				"first_life": int(p1_first_021.get("life", -1)),
				"second_charge": int(p1_second_021.get("artifacts", [])[2].get("charge", -1)),
				"second_stacks": int(p1_second_021.get("artifacts", [])[2].get("stacks", -1)),
				"second_life": int(p1_second_021.get("life", -1)),
			})
		"021_charge_and_heal":
			_bootstrap_match({
				1: ["001", "029", "021"],
				2: ["004", "020", "003"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_021_heal: Dictionary = gm.engine.game_state.players[1]
			p1_021_heal.life = 11
			p1_021_heal.artifacts[2]["charge"] = 1
			p1_021_heal.artifacts[2]["stacks"] = 2
			p1_021_heal.artifacts[2]["active"] = true
			p1_021_heal.dice.meditation = [{"id": 811, "val": 4}]
			var heal_021: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [811]},
			})
			var heal_snap_021: Dictionary = heal_021.get("snapshot", {})
			var p1_after_heal_021: Dictionary = _player_state(heal_snap_021, 1)
			return _scenario_output("021_charge_and_heal", {
				"ok": int(p1_after_heal_021.get("artifacts", [])[2].get("charge", -1)) == 1 and int(p1_after_heal_021.get("artifacts", [])[2].get("stacks", -1)) == 3 and int(p1_after_heal_021.get("life", -1)) == 14,
				"charge": int(p1_after_heal_021.get("artifacts", [])[2].get("charge", -1)),
				"stacks": int(p1_after_heal_021.get("artifacts", [])[2].get("stacks", -1)),
				"life": int(p1_after_heal_021.get("life", -1)),
			})
		"021_thresholds":
			_bootstrap_match({
				1: ["001", "029", "021"],
				2: ["004", "020", "003"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_021_thresholds: Dictionary = gm.engine.game_state.players[1]
			var p2_021_thresholds: Dictionary = gm.engine.game_state.players[2]
			p1_021_thresholds.artifacts[2]["charge"] = 1
			p1_021_thresholds.artifacts[2]["stacks"] = 5
			p1_021_thresholds.artifacts[2]["active"] = true
			p2_021_thresholds.life = 20
			p2_021_thresholds.dice.defense = [{"id": 821, "val": 2}]
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 7,
				"unblockable": false,
				"die_val": 6,
				"defense_zone": "defense",
			}]
			var speed_021: int = gm.engine.get_effective_speed(1)
			var resolved_021_thresholds: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": 821},
			})
			var snap_021_thresholds: Dictionary = resolved_021_thresholds.get("snapshot", {})
			return _scenario_output("021_thresholds", {
				"ok": speed_021 == 5 \
					and int(_player_state(snap_021_thresholds, 2).get("life", -1)) == 17 \
					and snap_021_thresholds.get("pending_attacks", []).is_empty() \
					and int(_player_state(snap_021_thresholds, 2).get("dice", {}).get("defense", []).size()) == 0,
				"speed": speed_021,
				"p2_life": int(_player_state(snap_021_thresholds, 2).get("life", -1)),
				"pending_attacks": snap_021_thresholds.get("pending_attacks", []),
				"p2_defense": _player_state(snap_021_thresholds, 2).get("dice", {}).get("defense", []),
			})
		"036_keep_all_faces":
			_bootstrap_match({
				1: ["001", "029", "036"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_036_missing: Dictionary = gm.engine.game_state.players[1]
			var p2_036_missing: Dictionary = gm.engine.game_state.players[2]
			p1_036_missing.artifacts[2]["active"] = true
			p1_036_missing.artifacts[2]["charge"] = 4
			p1_036_missing.dice.defense = [{"id": 710, "val": 1}, {"id": 711, "val": 2}, {"id": 712, "val": 3}]
			p1_036_missing.dice.attack = []
			p1_036_missing.dice.meditation = []
			p2_036_missing.dice.defense = [{"id": 713, "val": 4}, {"id": 714, "val": 5}]
			p2_036_missing.dice.attack = []
			p2_036_missing.dice.meditation = []
			var start_036_missing: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var snap_036_missing: Dictionary = start_036_missing.get("snapshot", {})
			var p1_after_036_missing: Dictionary = _player_state(snap_036_missing, 1)
			return _scenario_output("036_keep_all_faces", {
				"ok": _pending_prompt(snap_036_missing).is_empty() \
					and not bool(p1_after_036_missing.get("ultimate_used", false)) \
					and bool(p1_after_036_missing.get("artifacts", [])[2].get("active", false)) \
					and int(p1_after_036_missing.get("artifacts", [])[2].get("charge", -1)) == 4,
				"pending_prompt": _pending_prompt(snap_036_missing),
				"ultimate_used": bool(p1_after_036_missing.get("ultimate_used", false)),
				"active": bool(p1_after_036_missing.get("artifacts", [])[2].get("active", false)),
				"charge": int(p1_after_036_missing.get("artifacts", [])[2].get("charge", -1)),
			})
		"036_keep_flow":
			_bootstrap_match({
				1: ["001", "029", "036"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_036: Dictionary = gm.engine.game_state.players[1]
			var p2_036: Dictionary = gm.engine.game_state.players[2]
			p1_036.artifacts[2]["active"] = true
			p1_036.artifacts[2]["charge"] = 4
			p1_036.dice.defense = [{"id": 701, "val": 1}, {"id": 702, "val": 2}, {"id": 703, "val": 3}]
			p1_036.dice.attack = [{"id": 707, "val": 1}]
			p1_036.dice.meditation = []
			p2_036.dice.defense = [{"id": 704, "val": 4}, {"id": 705, "val": 5}, {"id": 706, "val": 6}]
			p2_036.dice.attack = [{"id": 708, "val": 4}]
			p2_036.dice.meditation = []
			var start_036: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirm_036: Dictionary = _pending_prompt(start_036.get("snapshot", {}))
			var confirmed_036: Dictionary = _confirm_effect_prompts(start_036)
			var prompt_036: Dictionary = _pending_prompt(confirmed_036.get("snapshot", {}))
			var choices_036: Array = [
				"036_keep:1:defense:701",
				"036_keep:1:defense:702",
				"036_keep:1:defense:703",
				"036_keep:2:defense:704",
				"036_keep:2:defense:705",
				"036_keep:2:defense:706",
			]
			var result_036: Dictionary = confirmed_036
			for choice_036 in choices_036:
				result_036 = gm.engine.dispatch({
					"type": "respond_prompt",
					"player_id": 1,
					"payload": {"choice": choice_036, "selection": []},
				})
			var snap_036: Dictionary = result_036.get("snapshot", {})
			var p1_after_036: Dictionary = _player_state(snap_036, 1)
			var p2_after_036: Dictionary = _player_state(snap_036, 2)
			return _scenario_output("036_keep_flow", {
				"ok": str(confirm_036.get("kind", "")) == "effect_confirmation" \
					and str(prompt_036.get("kind", "")) == "036_keep_choice" \
					and int(p2_after_036.get("life", -1)) == 45 \
					and int(p1_after_036.get("dice", {}).get("defense", []).size()) == 3 \
					and int(p1_after_036.get("dice", {}).get("attack", []).size()) == 0 \
					and int(p2_after_036.get("dice", {}).get("defense", []).size()) == 3 \
					and int(p2_after_036.get("dice", {}).get("attack", []).size()) == 0 \
					and bool(p1_after_036.get("ultimate_used", false)),
				"confirm_prompt": str(confirm_036.get("kind", "")),
				"prompt_kind": str(prompt_036.get("kind", "")),
				"p1_dice_left": p1_after_036.get("dice", {}),
				"p2_dice_left": p2_after_036.get("dice", {}),
				"p2_life_after": int(p2_after_036.get("life", -1)),
				"ultimate_used": bool(p1_after_036.get("ultimate_used", false)),
			})
		"036_keep_invalid_choice":
			_bootstrap_match({
				1: ["001", "029", "036"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_036_invalid_keep: Dictionary = gm.engine.game_state.players[1]
			var p2_036_invalid_keep: Dictionary = gm.engine.game_state.players[2]
			p1_036_invalid_keep.artifacts[2]["active"] = true
			p1_036_invalid_keep.artifacts[2]["charge"] = 4
			p1_036_invalid_keep.dice.defense = [{"id": 721, "val": 1}]
			p1_036_invalid_keep.dice.attack = [{"id": 722, "val": 2}, {"id": 723, "val": 3}]
			p1_036_invalid_keep.dice.meditation = []
			p2_036_invalid_keep.dice.defense = [{"id": 724, "val": 4}, {"id": 725, "val": 5}, {"id": 726, "val": 6}]
			p2_036_invalid_keep.dice.attack = []
			p2_036_invalid_keep.dice.meditation = []
			var start_036_invalid_keep: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirmed_036_invalid_keep: Dictionary = _confirm_effect_prompts(start_036_invalid_keep)
			var invalid_036_keep: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "bad", "selection": []},
			})
			var snap_036_invalid_keep: Dictionary = invalid_036_keep.get("snapshot", {})
			return _scenario_output("036_keep_invalid_choice", {
				"ok": str(_pending_prompt(confirmed_036_invalid_keep.get("snapshot", {})).get("kind", "")) == "036_keep_choice" \
					and str(_pending_prompt(snap_036_invalid_keep).get("kind", "")) == "036_keep_choice" \
					and int(_player_state(snap_036_invalid_keep, 2).get("life", -1)) == 50 \
					and int(_player_dice_count(_player_state(snap_036_invalid_keep, 1))) == 3 \
					and int(_player_dice_count(_player_state(snap_036_invalid_keep, 2))) == 3 \
					and bool(_player_state(snap_036_invalid_keep, 1).get("ultimate_used", false)),
				"prompt_kind": str(_pending_prompt(snap_036_invalid_keep).get("kind", "")),
				"p2_life_after_invalid": int(_player_state(snap_036_invalid_keep, 2).get("life", -1)),
				"p1_total_dice": _player_dice_count(_player_state(snap_036_invalid_keep, 1)),
				"p2_total_dice": _player_dice_count(_player_state(snap_036_invalid_keep, 2)),
			})
		"027_reroll_punish":
			_bootstrap_match({
				1: ["001", "029", "027"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_027: Dictionary = gm.engine.game_state.players[1]
			p1_027.artifacts[2]["charge"] = 0
			p1_027.artifacts[2]["active"] = false
			p1_027.dice.meditation = [{"id": 901, "val": 5}]
			var start_027: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [901]},
			})
			var punish_until := int(gm.engine.game_state.get("027_reroll_punish_until", -1))
			gm.engine.current_phase = gm.GamePhase.REROLL
			gm.engine.active_player_id = 1
			p1_027["reroll_actions_left"] = 1
			p1_027.life = 20
			p1_027.dice.attack = [{"id": 902, "val": 3}]
			var reroll_027: Dictionary = gm.engine.dispatch({
				"type": "reroll_dice",
				"player_id": 1,
				"payload": {"dice_ids": [902]},
			})
			var snap_027: Dictionary = reroll_027.get("snapshot", {})
			return _scenario_output("027_reroll_punish", {
				"ok": punish_until == 2 and int(snap_027.get("turn", -1)) == 1 and int(_player_state(snap_027, 1).get("life", -1)) == 19,
				"punish_until": punish_until,
				"turn": int(snap_027.get("turn", -1)),
				"life_after_reroll": int(_player_state(snap_027, 1).get("life", -1)),
			})
		"027_ultimate_store_setup":
			_bootstrap_match({
				1: ["001", "029", "027"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_027_store: Dictionary = gm.engine.game_state.players[1]
			p1_027_store.artifacts[2]["active"] = true
			p1_027_store.artifacts[2]["charge"] = 2
			p1_027_store.dice.defense = [{"id": 2711, "val": 1}]
			p1_027_store.dice.attack = [{"id": 2712, "val": 3}]
			p1_027_store.dice.meditation = [{"id": 2713, "val": 5}]
			var start_027_store: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": [2711, 2712, 2713]},
			})
			var confirm_027_store: Dictionary = _pending_prompt(start_027_store.get("snapshot", {}))
			var resolved_027_store: Dictionary = _confirm_effect_prompts(start_027_store)
			var snap_027_store: Dictionary = resolved_027_store.get("snapshot", {})
			var p1_after_027_store: Dictionary = _player_state(snap_027_store, 1)
			var stored_027: Array = p1_after_027_store.get("artifacts", [])[2].get("stored_dice", []).duplicate()
			var stored_vals_027: Array = []
			for stored_die_027_variant in stored_027:
				stored_vals_027.append(int(Dictionary(stored_die_027_variant).get("val", 0)))
			return _scenario_output("027_ultimate_store_setup", {
				"ok": str(confirm_027_store.get("kind", "")) == "effect_confirmation" \
					and bool(p1_after_027_store.get("ultimate_used", false)) \
					and not bool(p1_after_027_store.get("artifacts", [])[2].get("active", true)) \
					and int(p1_after_027_store.get("artifacts", [])[2].get("charge", -1)) == 0 \
					and stored_vals_027 == [1, 2, 3, 4, 5, 6],
				"confirm_prompt": str(confirm_027_store.get("kind", "")),
				"stored_vals": stored_vals_027,
			})
		"027_ultimate_move":
			_bootstrap_match({
				1: ["001", "029", "027"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_027_move: Dictionary = gm.engine.game_state.players[1]
			var p2_027_move: Dictionary = gm.engine.game_state.players[2]
			p1_027_move.artifacts[2]["stored_dice"] = [{"id": 2721, "val": 5, "type": "meditation"}]
			p1_027_move.dice.defense = []
			p1_027_move.dice.attack = [{"id": 2722, "val": 3}]
			p1_027_move.dice.meditation = []
			p2_027_move.dice.defense = []
			p2_027_move.dice.attack = []
			p2_027_move.dice.meditation = []
			var start_027_move: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [2722]},
			})
			var prompt_027_move_1: Dictionary = _pending_prompt(start_027_move.get("snapshot", {}))
			var choose_store_027_move: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "027_store:0", "selection": []},
			})
			var prompt_027_move_2: Dictionary = _pending_prompt(choose_store_027_move.get("snapshot", {}))
			var resolved_027_move: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "027_move", "selection": []},
			})
			var snap_027_move: Dictionary = resolved_027_move.get("snapshot", {})
			var p1_after_027_move: Dictionary = _player_state(snap_027_move, 1)
			var meditation_vals_027_move: Array = []
			for die_obj_027_move_variant in p1_after_027_move.get("dice", {}).get("meditation", []):
				meditation_vals_027_move.append(int(Dictionary(die_obj_027_move_variant).get("val", 0)))
			return _scenario_output("027_ultimate_move", {
				"ok": str(prompt_027_move_1.get("kind", "")) == "027_attack_choice" \
					and str(prompt_027_move_2.get("kind", "")) == "027_attack_mode" \
					and int(p1_after_027_move.get("artifacts", [])[2].get("stored_dice", []).size()) == 0 \
					and meditation_vals_027_move == [5] \
					and int(_pending_prompt(snap_027_move).get("player_id", 0)) == 0 \
					and int(snap_027_move.get("pending_attacks", []).size()) == 1,
				"first_prompt": str(prompt_027_move_1.get("kind", "")),
				"second_prompt": str(prompt_027_move_2.get("kind", "")),
				"meditation_vals": meditation_vals_027_move,
				"stored_count": int(p1_after_027_move.get("artifacts", [])[2].get("stored_dice", []).size()),
			})
		"027_invalid_choice":
			_bootstrap_match({
				1: ["001", "029", "027"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_027_invalid_choice: Dictionary = gm.engine.game_state.players[1]
			var p2_027_invalid_choice: Dictionary = gm.engine.game_state.players[2]
			p1_027_invalid_choice.artifacts[2]["stored_dice"] = [{"id": 2741, "val": 5, "type": "meditation"}]
			p1_027_invalid_choice.dice.defense = []
			p1_027_invalid_choice.dice.attack = [{"id": 2742, "val": 3}]
			p1_027_invalid_choice.dice.meditation = []
			p2_027_invalid_choice.dice.defense = []
			p2_027_invalid_choice.dice.attack = []
			p2_027_invalid_choice.dice.meditation = []
			var start_027_invalid_choice: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [2742]},
			})
			var invalid_027_choice: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "bad", "selection": []},
			})
			var snap_027_invalid_choice: Dictionary = invalid_027_choice.get("snapshot", {})
			return _scenario_output("027_invalid_choice", {
				"ok": str(_pending_prompt(start_027_invalid_choice.get("snapshot", {})).get("kind", "")) == "027_attack_choice" \
					and str(_pending_prompt(snap_027_invalid_choice).get("kind", "")) == "027_attack_choice" \
					and int(_player_state(snap_027_invalid_choice, 1).get("artifacts", [])[2].get("stored_dice", []).size()) == 1,
				"prompt_kind": str(_pending_prompt(snap_027_invalid_choice).get("kind", "")),
				"stored_count": int(_player_state(snap_027_invalid_choice, 1).get("artifacts", [])[2].get("stored_dice", []).size()),
			})
		"027_ultimate_discard":
			_bootstrap_match({
				1: ["001", "029", "027"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_027_discard: Dictionary = gm.engine.game_state.players[1]
			var p2_027_discard: Dictionary = gm.engine.game_state.players[2]
			p1_027_discard.artifacts[2]["stored_dice"] = [{"id": 2731, "val": 3, "type": "attack"}]
			p1_027_discard.dice.defense = []
			p1_027_discard.dice.attack = [{"id": 2732, "val": 4}]
			p1_027_discard.dice.meditation = []
			p2_027_discard.dice.defense = []
			p2_027_discard.dice.attack = [{"id": 2733, "val": 3}]
			p2_027_discard.dice.meditation = []
			var start_027_discard: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [2732]},
			})
			var prompt_027_discard_1: Dictionary = _pending_prompt(start_027_discard.get("snapshot", {}))
			var choose_store_027_discard: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "027_store:0", "selection": []},
			})
			var prompt_027_discard_2: Dictionary = _pending_prompt(choose_store_027_discard.get("snapshot", {}))
			var choose_mode_027_discard: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "027_discard", "selection": []},
			})
			var prompt_027_discard_3: Dictionary = _pending_prompt(choose_mode_027_discard.get("snapshot", {}))
			var resolved_027_discard: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "027_target:2:attack:2733", "selection": []},
			})
			var snap_027_discard: Dictionary = resolved_027_discard.get("snapshot", {})
			var p2_after_027_discard: Dictionary = _player_state(snap_027_discard, 2)
			return _scenario_output("027_ultimate_discard", {
				"ok": str(prompt_027_discard_1.get("kind", "")) == "027_attack_choice" \
					and str(prompt_027_discard_2.get("kind", "")) == "027_attack_mode" \
					and str(prompt_027_discard_3.get("kind", "")) == "027_attack_target" \
					and int(p2_after_027_discard.get("dice", {}).get("attack", []).size()) == 0 \
					and int(_player_state(snap_027_discard, 1).get("artifacts", [])[2].get("stored_dice", []).size()) == 0,
				"first_prompt": str(prompt_027_discard_1.get("kind", "")),
				"second_prompt": str(prompt_027_discard_2.get("kind", "")),
				"third_prompt": str(prompt_027_discard_3.get("kind", "")),
				"p2_attack_count": int(p2_after_027_discard.get("dice", {}).get("attack", []).size()),
			})
		"027_invalid_mode":
			_bootstrap_match({
				1: ["001", "029", "027"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_027_invalid_mode: Dictionary = gm.engine.game_state.players[1]
			var p2_027_invalid_mode: Dictionary = gm.engine.game_state.players[2]
			p1_027_invalid_mode.artifacts[2]["stored_dice"] = [{"id": 2751, "val": 5, "type": "meditation"}]
			p1_027_invalid_mode.dice.defense = []
			p1_027_invalid_mode.dice.attack = [{"id": 2752, "val": 3}]
			p1_027_invalid_mode.dice.meditation = []
			p2_027_invalid_mode.dice.defense = []
			p2_027_invalid_mode.dice.attack = []
			p2_027_invalid_mode.dice.meditation = []
			var start_027_invalid_mode: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [2752]},
			})
			var choose_store_027_invalid_mode: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "027_store:0", "selection": []},
			})
			var invalid_027_mode: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "bad", "selection": []},
			})
			var snap_027_invalid_mode: Dictionary = invalid_027_mode.get("snapshot", {})
			return _scenario_output("027_invalid_mode", {
				"ok": str(_pending_prompt(start_027_invalid_mode.get("snapshot", {})).get("kind", "")) == "027_attack_choice" \
					and str(_pending_prompt(choose_store_027_invalid_mode.get("snapshot", {})).get("kind", "")) == "027_attack_mode" \
					and str(_pending_prompt(snap_027_invalid_mode).get("kind", "")) == "027_attack_mode" \
					and int(_player_state(snap_027_invalid_mode, 1).get("artifacts", [])[2].get("stored_dice", []).size()) == 1,
				"prompt_kind": str(_pending_prompt(snap_027_invalid_mode).get("kind", "")),
				"stored_count": int(_player_state(snap_027_invalid_mode, 1).get("artifacts", [])[2].get("stored_dice", []).size()),
			})
		"027_invalid_target":
			_bootstrap_match({
				1: ["001", "029", "027"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_027_invalid_target: Dictionary = gm.engine.game_state.players[1]
			var p2_027_invalid_target: Dictionary = gm.engine.game_state.players[2]
			p1_027_invalid_target.artifacts[2]["stored_dice"] = [{"id": 2761, "val": 3, "type": "attack"}]
			p1_027_invalid_target.dice.defense = []
			p1_027_invalid_target.dice.attack = [{"id": 2762, "val": 4}]
			p1_027_invalid_target.dice.meditation = []
			p2_027_invalid_target.dice.defense = []
			p2_027_invalid_target.dice.attack = [{"id": 2763, "val": 3}]
			p2_027_invalid_target.dice.meditation = []
			var start_027_invalid_target: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [2762]},
			})
			var choose_store_027_invalid_target: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "027_store:0", "selection": []},
			})
			var choose_mode_027_invalid_target: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "027_discard", "selection": []},
			})
			var invalid_027_target: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "bad", "selection": []},
			})
			var snap_027_invalid_target: Dictionary = invalid_027_target.get("snapshot", {})
			return _scenario_output("027_invalid_target", {
				"ok": str(_pending_prompt(start_027_invalid_target.get("snapshot", {})).get("kind", "")) == "027_attack_choice" \
					and str(_pending_prompt(choose_store_027_invalid_target.get("snapshot", {})).get("kind", "")) == "027_attack_mode" \
					and str(_pending_prompt(choose_mode_027_invalid_target.get("snapshot", {})).get("kind", "")) == "027_attack_target" \
					and str(_pending_prompt(snap_027_invalid_target).get("kind", "")) == "027_attack_target" \
					and int(_player_state(snap_027_invalid_target, 1).get("artifacts", [])[2].get("stored_dice", []).size()) == 1 \
					and int(_player_state(snap_027_invalid_target, 2).get("dice", {}).get("attack", []).size()) == 1,
				"prompt_kind": str(_pending_prompt(snap_027_invalid_target).get("kind", "")),
				"stored_count": int(_player_state(snap_027_invalid_target, 1).get("artifacts", [])[2].get("stored_dice", []).size()),
				"p2_attack_count": int(_player_state(snap_027_invalid_target, 2).get("dice", {}).get("attack", []).size()),
			})
		"027_ultimate_cleanup":
			_bootstrap_match({
				1: ["001", "029", "027"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.END
			gm.engine.active_player_id = 1
			gm.engine.game_state.players[1].artifacts[2]["stored_dice"] = [{"id": 2741, "val": 6, "type": "meditation"}]
			var cleanup_027: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var snap_cleanup_027: Dictionary = cleanup_027.get("snapshot", {})
			return _scenario_output("027_ultimate_cleanup", {
				"ok": int(_player_state(snap_cleanup_027, 1).get("artifacts", [])[2].get("stored_dice", []).size()) == 0 \
					and int(snap_cleanup_027.get("phase", -1)) == gm.GamePhase.SUPPLY,
				"phase": int(snap_cleanup_027.get("phase", -1)),
				"stored_count": int(_player_state(snap_cleanup_027, 1).get("artifacts", [])[2].get("stored_dice", []).size()),
			})
		"standard_draft_setup":
			gm.disable_local_hotseat()
			gm.reset_match_bootstrap()
			gm.use_standard_draft_mode()
			gm.request_standard_draft_action("start", {"another_enabled": true})
			var draft_setup: Dictionary = gm.get_standard_draft_state()
			var pool_count_setup := 0
			for column_setup in [1, 2, 3]:
				pool_count_setup += int(draft_setup.get("pool", {}).get(str(column_setup), []).size())
			return _scenario_output("standard_draft_setup", {
				"ok": bool(draft_setup.get("started", false)) \
					and str(draft_setup.get("phase", "")) == "ban" \
					and pool_count_setup == 9 \
					and int(draft_setup.get("first_player_id", 0)) != int(draft_setup.get("second_player_id", 0)) \
					and bool(draft_setup.get("another_enabled", false)),
				"phase": str(draft_setup.get("phase", "")),
				"pool_count": pool_count_setup,
				"first_player_id": int(draft_setup.get("first_player_id", 0)),
				"second_player_id": int(draft_setup.get("second_player_id", 0)),
			})
		"standard_draft_flow":
			gm.prepare_local_hotseat()
			gm.use_standard_draft_mode()
			gm.standard_draft_state = {
				"mode": gm.DECK_MODE_STANDARD_DRAFT,
				"started": true,
				"phase": gm.DRAFT_PHASE_BAN,
				"another_enabled": false,
				"first_player_id": 1,
				"second_player_id": 2,
				"current_player_id": 1,
				"current_column": 0,
				"pool": {
					"1": ["001", "007", "010"],
					"2": ["002", "011", "014"],
					"3": ["003", "018", "024"],
				},
				"removed_cards": [],
				"assignments": {"1": ["", "", ""], "2": ["", "", ""]},
				"pending_variant_queue": [],
				"pending_variant": {},
				"resume_phase": gm.DRAFT_PHASE_AWAIT_START,
				"resume_player_id": 0,
				"double_pick_columns": [],
				"double_picked_columns": [],
				"history": [],
			}
			gm.player_loadouts = {1: ["", "", ""], 2: ["", "", ""]}
			gm.sync_standard_draft_state(gm.standard_draft_state)
			var draft_choices := [
				"007",
				"001",
				"014",
				"018",
				"011",
				"003",
			]
			for draft_choice_variant in draft_choices:
				gm.request_standard_draft_action("pick_card", {"card_id": str(draft_choice_variant)})
			var final_draft_flow: Dictionary = gm.get_standard_draft_state()
			return _scenario_output("standard_draft_flow", {
				"ok": str(final_draft_flow.get("phase", "")) == "completed" \
					and gm.player_loadouts.get(1, []) == ["010", "014", "003"] \
					and gm.player_loadouts.get(2, []) == ["001", "011", "018"] \
					and int(gm.first_player_id) == 1 \
					and int(gm.second_player_id) == 2,
				"phase": str(final_draft_flow.get("phase", "")),
				"p1_loadout": gm.player_loadouts.get(1, []),
				"p2_loadout": gm.player_loadouts.get(2, []),
				"first_player_id": int(gm.first_player_id),
				"second_player_id": int(gm.second_player_id),
			})
		"standard_draft_another_choice":
			gm.disable_local_hotseat()
			gm.reset_match_bootstrap()
			gm.use_standard_draft_mode()
			gm.standard_draft_state = {
				"mode": gm.DECK_MODE_STANDARD_DRAFT,
				"started": true,
				"phase": gm.DRAFT_PHASE_VARIANT_CHOICE,
				"another_enabled": true,
				"first_player_id": 1,
				"second_player_id": 2,
				"current_player_id": 1,
				"current_column": 0,
				"pool": {"1": [], "2": [], "3": []},
				"removed_cards": [],
				"assignments": {"1": ["001", "002", "009"], "2": ["004", "005", "006"]},
				"pending_variant_queue": [{"player_id": 1, "column": 3, "base_card_id": "009"}],
				"pending_variant": {"player_id": 1, "column": 3, "base_card_id": "009"},
				"resume_phase": gm.DRAFT_PHASE_COMPLETED,
				"resume_player_id": 0,
				"double_pick_columns": [],
				"double_picked_columns": [],
				"history": [],
			}
			gm.player_loadouts = {1: ["001", "002", "009"], 2: ["004", "005", "006"]}
			gm.sync_standard_draft_state(gm.standard_draft_state)
			gm.request_standard_draft_action("choose_variant", {"card_id": "A01"})
			var draft_variant: Dictionary = gm.get_standard_draft_state()
			return _scenario_output("standard_draft_another_choice", {
				"ok": gm.player_loadouts.get(1, [])[2] == "A01" \
					and str(draft_variant.get("phase", "")) == "completed",
				"phase": str(draft_variant.get("phase", "")),
				"p1_loadout": gm.player_loadouts.get(1, []),
			})
		"033_charge_rounding":
			_bootstrap_match({
				1: ["001", "029", "033"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_033_charge: Dictionary = gm.engine.game_state.players[1]
			var p2_033_charge: Dictionary = gm.engine.game_state.players[2]
			p1_033_charge.life = 23
			p2_033_charge.life = 27
			p1_033_charge.dice.meditation = [{"id": 3305, "val": 4}]
			var start_033_charge: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [3305]},
			})
			var snap_033_charge: Dictionary = start_033_charge.get("snapshot", {})
			return _scenario_output("033_charge_rounding", {
				"ok": str(_pending_prompt(snap_033_charge).get("kind", "")) == "" and int(snap_033_charge.get("phase", -1)) == gm.GamePhase.MAIN and int(_player_state(snap_033_charge, 1).get("life", -1)) == 30 and int(_player_state(snap_033_charge, 2).get("life", -1)) == 20,
				"prompt_kind": str(_pending_prompt(snap_033_charge).get("kind", "")),
				"phase": int(snap_033_charge.get("phase", -1)),
				"p1_life": int(_player_state(snap_033_charge, 1).get("life", -1)),
				"p2_life": int(_player_state(snap_033_charge, 2).get("life", -1)),
			})
		"A01_charge_virtual_attacks":
			_bootstrap_match({
				1: ["001", "029", "A01"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_A01: Dictionary = gm.engine.game_state.players[1]
			p1_A01.dice.meditation = [{"id": 4101, "val": 5}]
			var start_A01: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [4101]},
			})
			var snap_A01: Dictionary = start_A01.get("snapshot", {})
			var pending_A01: Array = snap_A01.get("pending_attacks", [])
			var ok_A01: bool = str(_pending_prompt(snap_A01).get("kind", "")) == "" and int(snap_A01.get("phase", -1)) == gm.GamePhase.MAIN and pending_A01.size() == 3
			if ok_A01:
				ok_A01 = (
					int(pending_A01[0].get("attacker", 0)) == 1 and int(pending_A01[0].get("damage", 0)) == 5 and bool(pending_A01[0].get("is_virtual", false))
					and int(pending_A01[1].get("attacker", 0)) == 2 and int(pending_A01[1].get("damage", 0)) == 3 and bool(pending_A01[1].get("is_virtual", false))
					and int(pending_A01[2].get("attacker", 0)) == 2 and int(pending_A01[2].get("damage", 0)) == 3 and bool(pending_A01[2].get("is_virtual", false))
				)
			return _scenario_output("A01_charge_virtual_attacks", {
				"ok": ok_A01,
				"prompt_kind": str(_pending_prompt(snap_A01).get("kind", "")),
				"phase": int(snap_A01.get("phase", -1)),
				"pending_attacks": pending_A01,
			})
		"A07_charge_defense_gain":
			_bootstrap_match({
				1: ["001", "029", "A07"],
				2: ["004", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_A07: Dictionary = gm.engine.game_state.players[1]
			var before_defense_A07: int = int(p1_A07.dice.defense.size())
			p1_A07.dice.meditation = [{"id": 4701, "val": 6}]
			var start_A07: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [4701]},
			})
			var snap_A07: Dictionary = start_A07.get("snapshot", {})
			var p1_defense_A07: Array = _player_state(snap_A07, 1).get("dice", {}).get("defense", [])
			var gained_A07: int = p1_defense_A07.size() - before_defense_A07
			var has_one_A07 := false
			for die_obj_A07 in p1_defense_A07:
				if int(die_obj_A07.get("val", 0)) == 1:
					has_one_A07 = true
					break
			var ok_A07: bool = str(_pending_prompt(snap_A07).get("kind", "")) == "" and int(snap_A07.get("phase", -1)) == gm.GamePhase.MAIN and gained_A07 == 1 and has_one_A07
			return _scenario_output("A07_charge_defense_gain", {
				"ok": ok_A07,
				"gained": gained_A07,
				"prompt_kind": str(_pending_prompt(snap_A07).get("kind", "")),
				"phase": int(snap_A07.get("phase", -1)),
				"p1_defense": p1_defense_A07,
			})
		"023_fear_prompt":
			_bootstrap_match({
				1: ["001", "023", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_023: Dictionary = gm.engine.game_state.players[1]
			var p2_023: Dictionary = gm.engine.game_state.players[2]
			p1_023.artifacts[1]["state"] = "left"
			p1_023.dice.attack = [{"id": 2301, "val": 5}]
			p1_023.dice.defense = []
			p1_023.dice.meditation = []
			p2_023.dice.meditation = [{"id": 2302, "val": 3}]
			var start_023: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [2301]},
			})
			var prompt_023: Dictionary = _pending_prompt(start_023.get("snapshot", {}))
			var resolved_023: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "023_fear_die:2:meditation:2302", "selection": []},
			})
			var snap_023: Dictionary = resolved_023.get("snapshot", {})
			return _scenario_output("023_fear_prompt", {
				"prompt_kind": str(prompt_023.get("kind", "")),
				"prompt_player": int(prompt_023.get("player_id", prompt_023.get("player", 0))),
				"p1_damage_buff": int(_player_state(snap_023, 1).get("023_dmg_buff", 0)),
				"p1_attack": _player_state(snap_023, 1).get("dice", {}).get("attack", []),
				"p2_meditation": _player_state(snap_023, 2).get("dice", {}).get("meditation", []),
			})
		"023_resonance_prompt":
			_bootstrap_match({
				1: ["001", "023", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_023r: Dictionary = gm.engine.game_state.players[1]
			var p2_023r: Dictionary = gm.engine.game_state.players[2]
			p1_023r.artifacts[1]["state"] = "right"
			p1_023r.dice.defense = [{"id": 2311, "val": 2}]
			p1_023r.dice.attack = []
			p1_023r.dice.meditation = []
			var start_023r: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": []},
			})
			var prompt_confirm_023r: Dictionary = _pending_prompt(start_023r.get("snapshot", {}))
			var confirmed_023r: Dictionary = _confirm_effect_prompts(start_023r)
			var prompt_die_023r: Dictionary = _pending_prompt(confirmed_023r.get("snapshot", {}))
			var after_die_023r: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "023_resonance_die:1:defense:2311", "selection": []},
			})
			var prompt_choice_023r: Dictionary = _pending_prompt(after_die_023r.get("snapshot", {}))
			var before_total_023r := _player_dice_count(_player_state(after_die_023r.get("snapshot", {}), 1)) + _player_dice_count(_player_state(after_die_023r.get("snapshot", {}), 2))
			var resolved_023r: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "gain", "selection": []},
			})
			var snap_023r: Dictionary = resolved_023r.get("snapshot", {})
			var after_total_023r := _player_dice_count(_player_state(snap_023r, 1)) + _player_dice_count(_player_state(snap_023r, 2))
			return _scenario_output("023_resonance_prompt", {
				"first_prompt": str(prompt_confirm_023r.get("kind", "")),
				"second_prompt": str(prompt_die_023r.get("kind", "")),
				"third_prompt": str(prompt_choice_023r.get("kind", "")),
				"before_total": before_total_023r,
				"after_total": after_total_023r,
				"p1_dice": _player_state(snap_023r, 1).get("dice", {}),
				"p2_dice": _player_state(snap_023r, 2).get("dice", {}),
			})
		"023_resonance_discard_prompt":
			_bootstrap_match({
				1: ["001", "023", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_023d: Dictionary = gm.engine.game_state.players[1]
			var p2_023d: Dictionary = gm.engine.game_state.players[2]
			p1_023d.dice.defense = [{"id": 2331, "val": 2}]
			p1_023d.dice.attack = []
			p1_023d.dice.meditation = []
			p2_023d.dice.defense = [{"id": 2332, "val": 5}]
			p2_023d.dice.attack = []
			p2_023d.dice.meditation = []
			gm.engine._queue_023_resonance_choice_prompt(1, "defense")
			var prompt_choice_023d: Dictionary = _pending_prompt(gm.engine.game_state)
			var after_choice_023d: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "discard", "selection": []},
			})
			var prompt_owner_023d: Dictionary = _pending_prompt(after_choice_023d.get("snapshot", {}))
			var after_owner_023d: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost:defense:2331", "selection": []},
			})
			var prompt_opponent_023d: Dictionary = _pending_prompt(after_owner_023d.get("snapshot", {}))
			var resolved_023d: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "effect_cost:defense:2332", "selection": []},
			})
			var snap_023d: Dictionary = resolved_023d.get("snapshot", {})
			return _scenario_output("023_resonance_discard_prompt", {
				"choice_prompt": str(prompt_choice_023d.get("kind", "")),
				"owner_prompt": str(prompt_owner_023d.get("kind", "")),
				"opponent_prompt": str(prompt_opponent_023d.get("kind", "")),
				"final_prompt": str(_pending_prompt(snap_023d).get("kind", "")),
				"p1_dice": _player_state(snap_023d, 1).get("dice", {}),
				"p2_dice": _player_state(snap_023d, 2).get("dice", {}),
			})
		"026_reroll_end_prompt":
			_bootstrap_match({
				1: ["001", "026", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.REROLL
			gm.engine.active_player_id = 1
			var p1_026: Dictionary = gm.engine.game_state.players[1]
			var p2_026: Dictionary = gm.engine.game_state.players[2]
			p1_026.artifacts[1]["state"] = "left"
			p1_026.life = 25
			p2_026.life = 40
			p1_026.dice.attack = [{"id": 2601, "val": 3}]
			p1_026.dice.defense = []
			p1_026.dice.meditation = []
			var start_026: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var prompt_026: Dictionary = _pending_prompt(start_026.get("snapshot", {}))
			var resolved_026: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "026_discard_die:1:attack:2601", "selection": []},
			})
			var snap_026: Dictionary = resolved_026.get("snapshot", {})
			return _scenario_output("026_reroll_end_prompt", {
				"prompt_kind": str(prompt_026.get("kind", "")),
				"prompt_player": int(prompt_026.get("player_id", prompt_026.get("player", 0))),
				"phase_after_prompt": int(snap_026.get("phase", -1)),
				"p1_dice": _player_state(snap_026, 1).get("dice", {}),
			})
		"026_pressure_prompt":
			_bootstrap_match({
				1: ["001", "026", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_026p: Dictionary = gm.engine.game_state.players[1]
			var p2_026p: Dictionary = gm.engine.game_state.players[2]
			p1_026p.artifacts[1]["state"] = "right"
			p1_026p.dice.attack = [{"id": 2611, "val": 5}]
			p2_026p.dice.defense = [{"id": 2612, "val": 6}]
			var start_026p: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [2611]},
			})
			var prompt_026p: Dictionary = _pending_prompt(start_026p.get("snapshot", {}))
			var resolved_026p: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "026_pressure_die:2:defense:2612", "selection": []},
			})
			var snap_026p: Dictionary = resolved_026p.get("snapshot", {})
			return _scenario_output("026_pressure_prompt", {
				"prompt_kind": str(prompt_026p.get("kind", "")),
				"p2_defense": _player_state(snap_026p, 2).get("dice", {}).get("defense", []),
			})
		"029_intervention_prompt":
			_bootstrap_match({
				1: ["001", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_029: Dictionary = gm.engine.game_state.players[1]
			p1_029.life = 40
			p1_029.dice.meditation = [{"id": 2901, "val": 5}]
			p1_029.dice.attack = [{"id": 2902, "val": 3}]
			p1_029.dice.defense = []
			var start_029: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 2, "side": "right", "consumed_dice_ids": [2901]},
			})
			var prompt_die_029: Dictionary = _pending_prompt(start_029.get("snapshot", {}))
			var after_die_029: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "029_die:attack:2902", "selection": []},
			})
			var prompt_value_029: Dictionary = _pending_prompt(after_die_029.get("snapshot", {}))
			var after_value_029: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "029_value:6", "selection": []},
			})
			var resolved_029: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "029_finish", "selection": []},
			})
			var snap_029i: Dictionary = resolved_029.get("snapshot", {})
			return _scenario_output("029_intervention_prompt", {
				"first_prompt": str(prompt_die_029.get("kind", "")),
				"second_prompt": str(prompt_value_029.get("kind", "")),
				"p1_life_after": int(_player_state(snap_029i, 1).get("life", -1)),
				"p1_dice": _player_state(snap_029i, 1).get("dice", {}),
				"mid_prompt_after_value": str(_pending_prompt(after_value_029.get("snapshot", {})).get("kind", "")),
			})
		"033_end_turn_prompt":
			_bootstrap_match({
				1: ["001", "029", "033"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.END
			gm.engine.active_player_id = 1
			var p1_033: Dictionary = gm.engine.game_state.players[1]
			p1_033.dice.defense = [{"id": 3301, "val": 2}, {"id": 3302, "val": 2}]
			p1_033.dice.attack = [{"id": 3303, "val": 3}]
			p1_033.dice.meditation = [{"id": 3304, "val": 4}]
			var start_033: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var prompt_033: Dictionary = _pending_prompt(start_033.get("snapshot", {}))
			var resolved_033: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "same:2", "selection": []},
			})
			var snap_033: Dictionary = resolved_033.get("snapshot", {})
			return _scenario_output("033_end_turn_prompt", {
				"prompt_kind": str(prompt_033.get("kind", "")),
				"phase_after_prompt": int(snap_033.get("phase", -1)),
				"p1_dice": _player_state(snap_033, 1).get("dice", {}),
			})
		"033_end_turn_invalid_choice":
			_bootstrap_match({
				1: ["001", "029", "033"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.END
			gm.engine.active_player_id = 1
			var p1_033_invalid: Dictionary = gm.engine.game_state.players[1]
			p1_033_invalid.dice.defense = [{"id": 3311, "val": 2}, {"id": 3312, "val": 2}]
			p1_033_invalid.dice.attack = [{"id": 3313, "val": 3}]
			p1_033_invalid.dice.meditation = [{"id": 3314, "val": 4}]
			var start_033_invalid: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var invalid_033: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "bad", "selection": []},
			})
			var snap_033_invalid: Dictionary = invalid_033.get("snapshot", {})
			return _scenario_output("033_end_turn_invalid_choice", {
				"ok": str(_pending_prompt(start_033_invalid.get("snapshot", {})).get("kind", "")) == "033_end_turn" \
					and str(_pending_prompt(snap_033_invalid).get("kind", "")) == "033_end_turn" \
					and int(_player_dice_count(_player_state(snap_033_invalid, 1))) == 4,
				"prompt_kind": str(_pending_prompt(snap_033_invalid).get("kind", "")),
				"p1_total_dice": _player_dice_count(_player_state(snap_033_invalid, 1)),
			})
		"007_same_zone_startup":
			_bootstrap_match({
				1: ["007", "002", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_007: Dictionary = gm.engine.game_state.players[1]
			var p2_007: Dictionary = gm.engine.game_state.players[2]
			p1_007.artifacts[0]["state"] = "right"
			p1_007.dice.attack = [
				{"id": 7001, "val": 1},
				{"id": 7002, "val": 2},
				{"id": 7003, "val": 3},
				{"id": 7004, "val": 4},
			]
			p1_007.dice.defense = []
			p1_007.dice.meditation = []
			p2_007.dice.attack = [
				{"id": 7101, "val": 6},
				{"id": 7102, "val": 5},
				{"id": 7103, "val": 4},
				{"id": 7104, "val": 3},
				{"id": 7105, "val": 2},
			]
			p2_007.dice.defense = []
			p2_007.dice.meditation = []
			var result_007: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": [7001, 7002, 7003, 7004]},
			})
			var confirm_007: Dictionary = _pending_prompt(result_007.get("snapshot", {}))
			var confirmed_007: Dictionary = _confirm_effect_prompts(result_007)
			var target_prompt_007: Dictionary = _pending_prompt(confirmed_007.get("snapshot", {}))
			var pick_007_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:attack:7101", "selection": []},
			})
			var pick_007_b: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:attack:7102", "selection": []},
			})
			var pick_007_c: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:attack:7103", "selection": []},
			})
			var resolved_007: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:attack:7104", "selection": []},
			})
			var snap_007: Dictionary = resolved_007.get("snapshot", {})
			var p2_after_007: Dictionary = _player_state(snap_007, 2)
			var ok_007: bool = str(confirm_007.get("kind", "")) == "effect_confirmation" \
				and str(target_prompt_007.get("kind", "")) == "effect_target_selection" \
				and str(_pending_prompt(pick_007_a.get("snapshot", {})).get("kind", "")) == "effect_target_selection" \
				and str(_pending_prompt(pick_007_b.get("snapshot", {})).get("kind", "")) == "effect_target_selection" \
				and str(_pending_prompt(pick_007_c.get("snapshot", {})).get("kind", "")) == "effect_target_selection" \
				and int(p2_after_007.get("life", -1)) == 45 \
				and int(p2_after_007.get("dice", {}).get("attack", []).size()) == 1
			var payload_007 := {
				"ok": ok_007,
				"confirm_prompt": str(confirm_007.get("kind", "")),
				"target_prompt": str(target_prompt_007.get("kind", "")),
				"p2_life_after": int(p2_after_007.get("life", -1)),
				"p2_attack_after": p2_after_007.get("dice", {}).get("attack", []),
			}
			print(JSON.stringify(payload_007.merged({"scenario": "007_same_zone_startup"}, true)))
			if not ok_007:
				return 1
			return 0
		"011_barrier_startup":
			_bootstrap_match({
				1: ["001", "011", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_011: Dictionary = gm.engine.game_state.players[1]
			p1_011.artifacts[1]["state"] = "left"
			p1_011.dice.defense = [{"id": 1101, "val": 1}, {"id": 1102, "val": 6}]
			p1_011.dice.attack = []
			p1_011.dice.meditation = []
			var result_011: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [1101, 1102]},
			})
			var snap_011: Dictionary = result_011.get("snapshot", {})
			var p1_after_011: Dictionary = _player_state(snap_011, 1)
			var ok_011: bool = int(p1_after_011.get("dice", {}).get("defense", []).size()) == 0 and int(p1_after_011.get("dice", {}).get("meditation", []).size()) == 4
			var payload_011 := {
				"ok": ok_011,
				"p1_dice": p1_after_011.get("dice", {}),
			}
			print(JSON.stringify(payload_011.merged({"scenario": "011_barrier_startup"}, true)))
			if not ok_011:
				return 1
			return 0
		"017_walk_startup":
			_bootstrap_match({
				1: ["001", "017", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_017: Dictionary = gm.engine.game_state.players[1]
			p1_017.artifacts[1]["state"] = "right"
			p1_017.dice.defense = []
			p1_017.dice.attack = []
			p1_017.dice.meditation = [{"id": 1701, "val": 2}, {"id": 1702, "val": 5}]
			var result_017: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [1701, 1702]},
			})
			var snap_017: Dictionary = result_017.get("snapshot", {})
			var p1_after_017: Dictionary = _player_state(snap_017, 1)
			var ok_017: bool = int(p1_after_017.get("dice", {}).get("meditation", []).size()) == 0 and int(p1_after_017.get("dice", {}).get("attack", []).size()) == 2
			var payload_017 := {
				"ok": ok_017,
				"p1_dice": p1_after_017.get("dice", {}),
			}
			print(JSON.stringify(payload_017.merged({"scenario": "017_walk_startup"}, true)))
			if not ok_017:
				return 1
			return 0
		"startup_once_per_turn":
			_bootstrap_match({
				1: ["001", "017", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_startup_once: Dictionary = gm.engine.game_state.players[1]
			p1_startup_once.artifacts[1]["state"] = "right"
			p1_startup_once.dice.defense = []
			p1_startup_once.dice.attack = []
			p1_startup_once.dice.meditation = [{"id": 1711, "val": 2}, {"id": 1712, "val": 5}, {"id": 1713, "val": 6}]
			var first_startup_once: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [1711, 1712]},
			})
			var snap_first_startup_once: Dictionary = first_startup_once.get("snapshot", {})
			var second_startup_once: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [1713]},
			})
			var snap_second_startup_once: Dictionary = second_startup_once.get("snapshot", {})
			var p1_after_startup_once: Dictionary = _player_state(snap_second_startup_once, 1)
			var ok_startup_once := int(p1_after_startup_once.get("dice", {}).get("attack", []).size()) == 2 and int(p1_after_startup_once.get("dice", {}).get("meditation", []).size()) == 1 and int(p1_after_startup_once.get("artifacts", [])[1].get("startup_used_turn", -1)) == int(snap_second_startup_once.get("turn", -1))
			return _scenario_output("startup_once_per_turn", {
				"ok": ok_startup_once,
				"first_attack_count": int(_player_state(snap_first_startup_once, 1).get("dice", {}).get("attack", []).size()),
				"second_attack_count": int(p1_after_startup_once.get("dice", {}).get("attack", []).size()),
				"remaining_meditation": int(p1_after_startup_once.get("dice", {}).get("meditation", []).size()),
				"startup_used_turn": int(p1_after_startup_once.get("artifacts", [])[1].get("startup_used_turn", -1)),
				"turn": int(snap_second_startup_once.get("turn", -1)),
			})
		"022_sequential_stacks":
			_bootstrap_match({
				1: ["022", "002", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_022: Dictionary = gm.engine.game_state.players[1]
			p1_022.artifacts[0]["state"] = "left"
			p1_022.dice.defense = [{"id": 2201, "val": 2}, {"id": 2202, "val": 3}, {"id": 2203, "val": 1}, {"id": 2204, "val": 5}]
			p1_022.dice.attack = []
			p1_022.dice.meditation = []
			var valid_022: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": [2201, 2202]},
			})
			_confirm_effect_prompts(valid_022)
			var after_valid_022 := int(gm.engine.game_state.players[1].artifacts[0].get("stacks", 0))
			gm.engine.game_state.players[1].artifacts[0]["startup_used_turn"] = -1
			gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": [2203, 2204]},
			})
			var final_stacks_022 := int(gm.engine.game_state.players[1].artifacts[0].get("stacks", 0))
			var ok_022: bool = after_valid_022 == 2 and final_stacks_022 == 2
			var payload_022 := {
				"ok": ok_022,
				"after_valid": after_valid_022,
				"after_invalid": final_stacks_022,
			}
			print(JSON.stringify(payload_022.merged({"scenario": "022_sequential_stacks"}, true)))
			if not ok_022:
				return 1
			return 0
		"032_declare_zone_prompt":
			_bootstrap_match({
				1: ["001", "032", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_032: Dictionary = gm.engine.game_state.players[1]
			p1_032.artifacts[1]["state"] = "left"
			p1_032.dice.attack = []
			p1_032.dice.defense = []
			p1_032.dice.meditation = []
			var start_032: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var prompt_032: Dictionary = _pending_prompt(start_032.get("snapshot", {}))
			var after_prompt_032: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "attack", "selection": []},
			})
			var snap_032: Dictionary = after_prompt_032.get("snapshot", {})
			var p1_after_032: Dictionary = _player_state(snap_032, 1)
			var die_count_032 := int(p1_after_032.get("dice", {}).get("attack", []).size())
			var phase_after_prompt_032 := int(snap_032.get("phase", -1))
			var advance_032: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var snap_032_advance: Dictionary = advance_032.get("snapshot", {})
			var prompt_again_032: Dictionary = _pending_prompt(snap_032_advance)
			var ok_032: bool = str(prompt_032.get("kind", "")) == "032_declare_zone" and die_count_032 == 1 and phase_after_prompt_032 == gm.GamePhase.MAIN and int(snap_032_advance.get("phase", -1)) == gm.GamePhase.END and prompt_again_032.is_empty()
			var payload_032 := {
				"ok": ok_032,
				"prompt_kind": str(prompt_032.get("kind", "")),
				"phase_after_prompt": phase_after_prompt_032,
				"phase_after_second_advance": int(snap_032_advance.get("phase", -1)),
				"attack_dice": p1_after_032.get("dice", {}).get("attack", []),
				"dust_fall": int(snap_032.get("dust_fall", snap_032.get("dust_fall_count", -1))),
			}
			print(JSON.stringify(payload_032.merged({"scenario": "032_declare_zone_prompt"}, true)))
			if not ok_032:
				return 1
			return 0
		"032_declare_zone_invalid_choice":
			_bootstrap_match({
				1: ["001", "032", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_032_invalid: Dictionary = gm.engine.game_state.players[1]
			p1_032_invalid.artifacts[1]["state"] = "left"
			p1_032_invalid.dice.attack = []
			p1_032_invalid.dice.defense = []
			p1_032_invalid.dice.meditation = []
			var start_032_invalid: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var invalid_032: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "bad", "selection": []},
			})
			var snap_032_invalid: Dictionary = invalid_032.get("snapshot", {})
			return _scenario_output("032_declare_zone_invalid_choice", {
				"ok": str(_pending_prompt(start_032_invalid.get("snapshot", {})).get("kind", "")) == "032_declare_zone" \
					and str(_pending_prompt(snap_032_invalid).get("kind", "")) == "032_declare_zone" \
					and int(_player_dice_count(_player_state(snap_032_invalid, 1))) == 0,
				"prompt_kind": str(_pending_prompt(snap_032_invalid).get("kind", "")),
				"p1_total_dice": _player_dice_count(_player_state(snap_032_invalid, 1)),
			})
		"demo_bootstrap":
			_bootstrap_match()
			var demo_snap: Dictionary = gm.game_state
			var demo_p1: Dictionary = _player_state(demo_snap, 1)
			var demo_p2: Dictionary = _player_state(demo_snap, 2)
			var demo_p1_count := _player_dice_count(demo_p1)
			var demo_p2_count := _player_dice_count(demo_p2)
			var demo_ok := demo_p1_count == int(demo_p1.get("will", -1)) and demo_p2_count == int(demo_p2.get("will", -1))
			var demo_payload := {
				"p1_loadout": _player_state(demo_snap, 1).get("loadout", []),
				"p2_loadout": _player_state(demo_snap, 2).get("loadout", []),
				"p1_will": int(demo_p1.get("will", -1)),
				"p2_will": int(demo_p2.get("will", -1)),
				"p1_initial_dice_count": demo_p1_count,
				"p2_initial_dice_count": demo_p2_count,
				"phase": int(gm.current_phase),
				"ok": demo_ok,
			}
			if not demo_ok:
				print(JSON.stringify(demo_payload))
				return 2
			return _scenario_output("demo_bootstrap", demo_payload)
		"hotseat_deck_auto_switch":
			gm.prepare_local_hotseat()
			gm.use_demo_preset_mode()
			gm.submit_loadout("001", "002", "003")
			var after_p1_selection := int(gm.local_hotseat_selection_player)
			var after_p1_view := int(gm.local_view_player_id)
			var after_p1_loadouts: Dictionary = gm.player_loadouts.duplicate(true)
			var after_p1_phase := int(gm.current_phase)
			gm.submit_loadout("004", "005", "006")
			var p1_state: Dictionary = _player_state(gm.game_state, 1)
			var p2_state: Dictionary = _player_state(gm.game_state, 2)
			var ok_hotseat: bool = (
				after_p1_selection == 2
				and after_p1_view == 2
				and after_p1_loadouts.has(1)
				and Array(after_p1_loadouts[1]) == ["001", "002", "003"]
				and after_p1_phase == gm.GamePhase.INIT
				and Array(p1_state.get("loadout", [])) == ["001", "002", "003"]
				and Array(p2_state.get("loadout", [])) == ["004", "005", "006"]
				and int(gm.current_phase) == gm.GamePhase.REROLL
			)
			var hotseat_payload := {
				"ok": ok_hotseat,
				"after_p1_selection_player": after_p1_selection,
				"after_p1_view_player": after_p1_view,
				"after_p1_loadouts": after_p1_loadouts,
				"after_p1_phase": after_p1_phase,
				"final_phase": int(gm.current_phase),
				"p1_loadout": p1_state.get("loadout", []),
				"p2_loadout": p2_state.get("loadout", []),
				"first_player_id": int(gm.first_player_id),
				"second_player_id": int(gm.second_player_id),
			}
			if not ok_hotseat:
				print(JSON.stringify(hotseat_payload))
				return 2
			return _scenario_output("hotseat_deck_auto_switch", hotseat_payload)
		"base_stats_from_card_json":
			_bootstrap_match()
			var stats_snap: Dictionary = gm.game_state
			var p1_stats_state: Dictionary = _player_state(stats_snap, 1)
			var p2_stats_state: Dictionary = _player_state(stats_snap, 2)
			var p1_artifacts: Array = p1_stats_state.get("artifacts", [])
			var p2_artifacts: Array = p2_stats_state.get("artifacts", [])
			var p1_dist: Dictionary = p1_stats_state.get("dice_distribution", {})
			var p2_dist: Dictionary = p2_stats_state.get("dice_distribution", {})
			var p1_dist_ok := _dist_matches(p1_dist, {
				1: "defense",
				6: "defense",
				3: "attack",
				4: "attack",
				2: "meditation",
				5: "meditation",
			})
			var p2_dist_ok := _dist_matches(p2_dist, {
				3: "defense",
				1: "attack",
				2: "attack",
				6: "attack",
				4: "meditation",
				5: "meditation",
			})
			var p1_charge_req := int(p1_artifacts[2].get("req", -1)) if p1_artifacts.size() > 2 else -1
			var p2_charge_req := int(p2_artifacts[2].get("req", -1)) if p2_artifacts.size() > 2 else -1
			var stats_ok := (
				int(p1_stats_state.get("speed", -1)) == 4
				and int(p1_stats_state.get("will", -1)) == 7
				and int(p1_stats_state.get("life", -1)) == 50
				and p1_charge_req == 4
				and int(p2_stats_state.get("speed", -1)) == 4
				and int(p2_stats_state.get("will", -1)) == 8
				and int(p2_stats_state.get("life", -1)) == 50
				and p2_charge_req == 4
				and p1_dist_ok
				and p2_dist_ok
			)
			var stats_payload := {
				"ok": stats_ok,
				"p1": {
					"speed": int(p1_stats_state.get("speed", -1)),
					"will": int(p1_stats_state.get("will", -1)),
					"life": int(p1_stats_state.get("life", -1)),
					"charge_req": p1_charge_req,
					"dice_distribution": p1_dist,
					"distribution_ok": p1_dist_ok,
				},
				"p2": {
					"speed": int(p2_stats_state.get("speed", -1)),
					"will": int(p2_stats_state.get("will", -1)),
					"life": int(p2_stats_state.get("life", -1)),
					"charge_req": p2_charge_req,
					"dice_distribution": p2_dist,
					"distribution_ok": p2_dist_ok,
				},
			}
			if not stats_ok:
				print(JSON.stringify(stats_payload))
				return 2
			return _scenario_output("base_stats_from_card_json", stats_payload)
		"snapshot_effective_stats_sync":
			var remote_engine := MatchEngineRef.new()
			var remote_snapshot: Dictionary = remote_engine.start_match(remote_engine.build_match_config(0, "core_duel", [1, 2], {
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			}, false, "server"))
			remote_snapshot["players"][1]["artifacts"][1]["state"] = "left"
			if gm.engine != null and gm.engine.has_method("cleanup"):
				gm.engine.cleanup()
			gm.engine = MatchEngineRef.new()
			gm.sync_game_state(remote_snapshot)
			var synced_speed: int = gm.get_effective_speed(1)
			var synced_will: int = gm.get_effective_will(1)
			remote_engine.cleanup()
			return _scenario_output("snapshot_effective_stats_sync", {
				"ok": synced_speed == 5 and synced_will == 7,
				"speed": synced_speed,
				"will": synced_will,
			})
		"timing_registry_coverage":
			return _scenario_output("timing_registry_coverage", _timing_registry_coverage_payload(false))
		"timing_registry_dump":
			return _scenario_output("timing_registry_dump", _timing_registry_coverage_payload(true))
		"001_raincut_move":
			_bootstrap_match()
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_001: Dictionary = gm.engine.game_state.players[1]
			p1_001.artifacts[0]["state"] = "right"
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 3,
				"unblockable": false,
				"die_val": 3,
				"defense_zone": "defense",
				"die_id": 9001,
			}]
			var start_001: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var prompt_001: Dictionary = _pending_prompt(start_001.get("snapshot", {}))
			var resolved_001: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "defense", "selection": []},
			})
			var snap_001: Dictionary = resolved_001.get("snapshot", {})
			return _scenario_output("001_raincut_move", {
				"prompt_kind": str(prompt_001.get("kind", "")),
				"prompt_options": prompt_001.get("options", []),
				"p1_defense": _player_state(snap_001, 1).get("dice", {}).get("defense", []),
				"p2_life_after": int(_player_state(snap_001, 2).get("life", -1)),
			})
		"001_raincut_not_on_opponent_attack":
			_bootstrap_match({
				1: ["004", "002", "003"],
				2: ["001", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p2_001_opp: Dictionary = gm.engine.game_state.players[2]
			p2_001_opp.artifacts[0]["state"] = "right"
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 3,
				"unblockable": false,
				"die_val": 3,
				"defense_zone": "defense",
				"die_id": 9002,
			}]
			var resolved_001_opp: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var snap_001_opp: Dictionary = resolved_001_opp.get("snapshot", {})
			var ok_001_opp := str(_pending_prompt(snap_001_opp).get("kind", "")) == "" and int(_player_state(snap_001_opp, 2).get("001_triggers_used", -1)) == 0
			if not ok_001_opp:
				return _scenario_output("001_raincut_not_on_opponent_attack", {
					"ok": false,
					"prompt_kind": str(_pending_prompt(snap_001_opp).get("kind", "")),
					"p2_defense": _player_state(snap_001_opp, 2).get("dice", {}).get("defense", []),
					"p2_trigger_used": int(_player_state(snap_001_opp, 2).get("001_triggers_used", -1)),
				}) + 1
			return _scenario_output("001_raincut_not_on_opponent_attack", {
				"ok": true,
				"prompt_kind": str(_pending_prompt(snap_001_opp).get("kind", "")),
				"p2_defense": _player_state(snap_001_opp, 2).get("dice", {}).get("defense", []),
				"p2_trigger_used": int(_player_state(snap_001_opp, 2).get("001_triggers_used", -1)),
			})
		"001_raincut_not_on_virtual_attack":
			_bootstrap_match()
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_001_virtual: Dictionary = gm.engine.game_state.players[1]
			p1_001_virtual.artifacts[0]["state"] = "right"
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 3,
				"unblockable": false,
				"die_val": 3,
				"defense_zone": "defense",
				"is_virtual": true,
			}]
			var resolved_001_virtual: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var snap_001_virtual: Dictionary = resolved_001_virtual.get("snapshot", {})
			var ok_001_virtual := str(_pending_prompt(snap_001_virtual).get("kind", "")) == "" and int(_player_state(snap_001_virtual, 1).get("001_triggers_used", -1)) == 0
			if not ok_001_virtual:
				return _scenario_output("001_raincut_not_on_virtual_attack", {
					"ok": false,
					"prompt_kind": str(_pending_prompt(snap_001_virtual).get("kind", "")),
					"p1_defense": _player_state(snap_001_virtual, 1).get("dice", {}).get("defense", []),
					"p1_trigger_used": int(_player_state(snap_001_virtual, 1).get("001_triggers_used", -1)),
				}) + 1
			return _scenario_output("001_raincut_not_on_virtual_attack", {
				"ok": true,
				"prompt_kind": str(_pending_prompt(snap_001_virtual).get("kind", "")),
				"p1_defense": _player_state(snap_001_virtual, 1).get("dice", {}).get("defense", []),
				"p1_trigger_used": int(_player_state(snap_001_virtual, 1).get("001_triggers_used", -1)),
			})
		"004_block_cancel":
			_bootstrap_match({
				1: ["004", "002", "003"],
				2: ["001", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_004: Dictionary = gm.engine.game_state.players[1]
			var p2_004: Dictionary = gm.engine.game_state.players[2]
			p1_004.artifacts[0]["state"] = "right"
			p1_004.dice.attack = [{"id": 910, "val": 4}]
			p1_004.dice.meditation = [{"id": 911, "val": 5}]
			p2_004.dice.defense = [{"id": 912, "val": 2}]
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 4,
				"unblockable": false,
				"die_val": 4,
				"defense_zone": "defense",
				"die_id": 910,
			}]
			var start_004: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": 912},
			})
			var prompt_004: Dictionary = _pending_prompt(start_004.get("snapshot", {}))
			var choose_cancel_004: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "cancel_block", "selection": []},
			})
			var cost_prompt_004: Dictionary = _pending_prompt(choose_cancel_004.get("snapshot", {}))
			var pick_attack_004: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost:attack:910", "selection": []},
			})
			var resolved_004: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost:meditation:911", "selection": []},
			})
			var snap_004: Dictionary = resolved_004.get("snapshot", {})
			var ok_004: bool = str(prompt_004.get("kind", "")) == "004_block_cancel_choice" \
				and str(cost_prompt_004.get("kind", "")) == "effect_die_selection" \
				and str(_pending_prompt(pick_attack_004.get("snapshot", {})).get("kind", "")) == "effect_die_selection" \
				and int(_player_state(snap_004, 2).get("life", -1)) == 44 \
				and int(_player_state(snap_004, 1).get("dice", {}).get("attack", []).size()) == 0 \
				and int(_player_state(snap_004, 1).get("dice", {}).get("meditation", []).size()) == 0 \
				and Array(snap_004.get("pending_attacks", [])).is_empty()
			return _scenario_output("004_block_cancel", {
				"ok": ok_004,
				"prompt_kind": str(prompt_004.get("kind", "")),
				"cost_prompt_kind": str(cost_prompt_004.get("kind", "")),
				"after_first_pick_prompt": str(_pending_prompt(pick_attack_004.get("snapshot", {})).get("kind", "")),
				"p1_attack_left": _player_state(snap_004, 1).get("dice", {}).get("attack", []),
				"p1_meditation_left": _player_state(snap_004, 1).get("dice", {}).get("meditation", []),
				"p2_life_after": int(_player_state(snap_004, 2).get("life", -1)),
				"pending_attacks": snap_004.get("pending_attacks", []),
			})
		"005_shadow_strike":
			_bootstrap_match({
				1: ["001", "005", "003"],
				2: ["004", "002", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_005: Dictionary = gm.engine.game_state.players[1]
			p1_005.artifacts[1]["state"] = "left"
			p1_005.dice.attack = [{"id": 920, "val": 4}]
			p1_005.dice.defense = []
			p1_005.dice.meditation = []
			var start_005: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": []},
			})
			var prompt_confirm_005: Dictionary = _pending_prompt(start_005.get("snapshot", {}))
			var confirmed_005: Dictionary = _confirm_effect_prompts(start_005)
			var prompt_die_005: Dictionary = _pending_prompt(confirmed_005.get("snapshot", {}))
			var after_die_005: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "005_die:1:attack:920", "selection": []},
			})
			var prompt_drop_005: Dictionary = _pending_prompt(after_die_005.get("snapshot", {}))
			var resolved_005: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "005_drop:2", "selection": []},
			})
			var snap_005: Dictionary = resolved_005.get("snapshot", {})
			var attacks_005: Array = snap_005.get("pending_attacks", [])
			var ok_005: bool = str(prompt_confirm_005.get("kind", "")) == "effect_confirmation" \
				and str(prompt_die_005.get("kind", "")) == "005_shadow_strike" \
				and str(prompt_drop_005.get("kind", "")) == "005_shadow_strike" \
				and int(_player_state(snap_005, 1).get("dice", {}).get("attack", []).size()) == 1 \
				and int(_player_state(snap_005, 1).get("dice", {}).get("attack", [])[0].get("val", 0)) == 2 \
				and attacks_005.size() == 1 \
				and bool(attacks_005[0].get("is_virtual", false)) \
				and int(attacks_005[0].get("damage", -1)) == 2
			return _scenario_output("005_shadow_strike", {
				"ok": ok_005,
				"confirm_prompt": str(prompt_confirm_005.get("kind", "")),
				"first_prompt": str(prompt_die_005.get("kind", "")),
				"second_prompt": str(prompt_drop_005.get("kind", "")),
				"p1_dice": _player_state(snap_005, 1).get("dice", {}),
				"pending_attacks": attacks_005,
			})
		"002_double_reroll":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.REROLL
			gm.engine.active_player_id = 1
			var p1_002: Dictionary = gm.engine.game_state.players[1]
			p1_002.artifacts[1]["state"] = "left"
			p1_002["reroll_actions_left"] = 2
			p1_002.dice.defense = []
			p1_002.dice.attack = [{"id": 925, "val": 3}, {"id": 926, "val": 5}]
			p1_002.dice.meditation = []
			var first_002: Dictionary = gm.engine.dispatch({
				"type": "reroll_dice",
				"player_id": 1,
				"payload": {"dice_ids": [925]},
			})
			var first_snap_002: Dictionary = first_002.get("snapshot", {})
			gm.engine.current_phase = gm.GamePhase.REROLL
			gm.engine.active_player_id = 1
			var second_002: Dictionary = gm.engine.dispatch({
				"type": "reroll_dice",
				"player_id": 1,
				"payload": {"dice_ids": [926]},
			})
			var second_snap_002: Dictionary = second_002.get("snapshot", {})
			return _scenario_output("002_double_reroll", {
				"first_phase": int(first_snap_002.get("phase", -1)),
				"first_actions_left": int(_player_state(first_snap_002, 1).get("reroll_actions_left", -1)),
				"second_phase": int(second_snap_002.get("phase", -1)),
				"second_actions_left": int(_player_state(second_snap_002, 1).get("reroll_actions_left", -1)),
				"last_rerolled": _player_state(second_snap_002, 1).get("_last_rerolled_dice", []),
			})
		"002_reroll_speed_cap":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.REROLL
			gm.engine.active_player_id = 1
			var p1_002_cap: Dictionary = gm.engine.game_state.players[1]
			p1_002_cap.artifacts[1]["state"] = "left"
			p1_002_cap["reroll_actions_left"] = 2
			p1_002_cap.dice.defense = [{"id": 927, "val": 1}, {"id": 928, "val": 6}]
			p1_002_cap.dice.attack = [{"id": 929, "val": 2}, {"id": 930, "val": 3}]
			p1_002_cap.dice.meditation = [{"id": 931, "val": 4}, {"id": 932, "val": 5}]
			var reroll_cap: Dictionary = gm.engine.dispatch({
				"type": "reroll_dice",
				"player_id": 1,
				"payload": {"dice_ids": [927, 928, 929, 930, 931, 932]},
			})
			var snap_002_cap: Dictionary = reroll_cap.get("snapshot", {})
			return _scenario_output("002_reroll_speed_cap", {
				"effective_speed": int(gm.engine.get_effective_speed(1)),
				"rerolled_ids": _player_state(snap_002_cap, 1).get("_last_rerolled_dice", []),
				"rerolled_count": int(_player_state(snap_002_cap, 1).get("_last_rerolled_dice", []).size()),
				"actions_left": int(_player_state(snap_002_cap, 1).get("reroll_actions_left", -1)),
			})
		"003_charge_followup":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_003_charge: Dictionary = gm.engine.game_state.players[1]
			p1_003_charge.artifacts[2]["charge"] = 3
			p1_003_charge.artifacts[2]["active"] = false
			p1_003_charge.dice.meditation = [{"id": 941, "val": 5}, {"id": 942, "val": 6}]
			var charge_003: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [941]},
			})
			var charge_prompt_003: Dictionary = _pending_prompt(charge_003.get("snapshot", {}))
			var charge_snap_003: Dictionary = charge_003.get("snapshot", {})
			var followup_003: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "left", "consumed_dice_ids": [942]},
			})
			var followup_snap_003: Dictionary = followup_003.get("snapshot", {})
			var p1_after_charge_003: Dictionary = _player_state(charge_snap_003, 1)
			var p1_after_followup_003: Dictionary = _player_state(followup_snap_003, 1)
			var ok_003_charge_followup: bool = str(charge_prompt_003.get("kind", "")) == "" \
				and int(charge_snap_003.get("phase", -1)) == gm.GamePhase.DUST_RISE \
				and bool(p1_after_charge_003.get("artifacts", [])[2].get("active", false)) \
				and int(p1_after_charge_003.get("extra_dust_rise", -1)) == 1 \
				and int(p1_after_charge_003.get("dice", {}).get("meditation", []).size()) == 1 \
				and int(followup_snap_003.get("phase", -1)) == gm.GamePhase.MAIN \
				and str(p1_after_followup_003.get("artifacts", [])[0].get("state", "")) == "left" \
				and int(p1_after_followup_003.get("extra_dust_rise", -1)) == 0 \
				and int(p1_after_followup_003.get("dice", {}).get("meditation", []).size()) == 0
			var payload_003_charge_followup := {
				"ok": ok_003_charge_followup,
				"charge_prompt": str(charge_prompt_003.get("kind", "")),
				"after_charge_phase": int(charge_snap_003.get("phase", -1)),
				"after_charge_active": bool(p1_after_charge_003.get("artifacts", [])[2].get("active", false)),
				"after_charge_extra": int(p1_after_charge_003.get("extra_dust_rise", -1)),
				"after_followup_phase": int(followup_snap_003.get("phase", -1)),
				"col1_state": str(p1_after_followup_003.get("artifacts", [])[0].get("state", "")),
			}
			print(JSON.stringify(payload_003_charge_followup.merged({"scenario": "003_charge_followup"}, true)))
			if not ok_003_charge_followup:
				return 1
			return 0
		"003_charge_route_guard":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_003_route: Dictionary = gm.engine.game_state.players[1]
			p1_003_route.artifacts[2]["charge"] = 3
			p1_003_route.artifacts[2]["active"] = false
			p1_003_route.dice.meditation = [{"id": 945, "val": 4}, {"id": 946, "val": 6}]
			gm.request_dust_rise_action(3, "toggle", [945])
			var snap_route_manager: Dictionary = gm.engine.get_snapshot()
			var p1_after_route_manager: Dictionary = _player_state(snap_route_manager, 1)
			var phase_route_manager := int(gm.current_phase)
			var ok_route_manager: bool = phase_route_manager == gm.GamePhase.DUST_RISE \
				and bool(p1_after_route_manager.get("artifacts", [])[2].get("active", false)) \
				and int(p1_after_route_manager.get("artifacts", [])[2].get("charge", -1)) == 4 \
				and int(p1_after_route_manager.get("extra_dust_rise", -1)) == 1 \
				and int(p1_after_route_manager.get("dice", {}).get("meditation", []).size()) == 1

			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_003_redirect: Dictionary = gm.engine.game_state.players[1]
			p1_003_redirect.artifacts[2]["charge"] = 3
			p1_003_redirect.artifacts[2]["active"] = false
			p1_003_redirect.dice.meditation = [{"id": 947, "val": 2}, {"id": 948, "val": 5}]
			var redirect_result_003: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 3, "side": "left", "consumed_dice_ids": [947]},
			})
			var snap_route_redirect: Dictionary = redirect_result_003.get("snapshot", {})
			var p1_after_route_redirect: Dictionary = _player_state(snap_route_redirect, 1)
			var ok_route_redirect: bool = int(snap_route_redirect.get("phase", -1)) == gm.GamePhase.DUST_RISE \
				and bool(p1_after_route_redirect.get("artifacts", [])[2].get("active", false)) \
				and int(p1_after_route_redirect.get("artifacts", [])[2].get("charge", -1)) == 4 \
				and int(p1_after_route_redirect.get("extra_dust_rise", -1)) == 1 \
				and int(p1_after_route_redirect.get("dice", {}).get("meditation", []).size()) == 1

			return _scenario_output("003_charge_route_guard", {
				"ok": ok_route_manager and ok_route_redirect,
				"manager_phase": phase_route_manager,
				"manager_charge": int(p1_after_route_manager.get("artifacts", [])[2].get("charge", -1)),
				"manager_extra": int(p1_after_route_manager.get("extra_dust_rise", -1)),
				"redirect_phase": int(snap_route_redirect.get("phase", -1)),
				"redirect_charge": int(p1_after_route_redirect.get("artifacts", [])[2].get("charge", -1)),
				"redirect_extra": int(p1_after_route_redirect.get("extra_dust_rise", -1)),
			})
		"003_charge_extra_dust_rise":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_003_extra: Dictionary = gm.engine.game_state.players[1]
			p1_003_extra.artifacts[2]["charge"] = 0
			p1_003_extra.artifacts[2]["active"] = false
			p1_003_extra.dice.meditation = [{"id": 943, "val": 2}, {"id": 944, "val": 6}]
			var charge_003_extra: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [943]},
			})
			var charge_prompt_003_extra: Dictionary = _pending_prompt(charge_003_extra.get("snapshot", {}))
			var charge_snap_003_extra: Dictionary = charge_003_extra.get("snapshot", {})
			var followup_003_extra: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "left", "consumed_dice_ids": [944]},
			})
			var followup_snap_003_extra: Dictionary = followup_003_extra.get("snapshot", {})
			var p1_after_charge_003_extra: Dictionary = _player_state(charge_snap_003_extra, 1)
			var p1_after_followup_003_extra: Dictionary = _player_state(followup_snap_003_extra, 1)
			var ok_003_extra: bool = str(charge_prompt_003_extra.get("kind", "")) == "" \
				and int(charge_snap_003_extra.get("phase", -1)) == gm.GamePhase.DUST_RISE \
				and int(p1_after_charge_003_extra.get("artifacts", [])[2].get("charge", -1)) == 1 \
				and int(p1_after_charge_003_extra.get("extra_dust_rise", -1)) == 1 \
				and int(followup_snap_003_extra.get("phase", -1)) == gm.GamePhase.MAIN \
				and int(p1_after_followup_003_extra.get("extra_dust_rise", -1)) == 0 \
				and str(p1_after_followup_003_extra.get("artifacts", [])[0].get("state", "")) == "left"
			var payload_003_extra := {
				"ok": ok_003_extra,
				"charge_prompt": str(charge_prompt_003_extra.get("kind", "")),
				"after_charge_phase": int(charge_snap_003_extra.get("phase", -1)),
				"after_charge_value": int(p1_after_charge_003_extra.get("artifacts", [])[2].get("charge", -1)),
				"after_charge_extra": int(p1_after_charge_003_extra.get("extra_dust_rise", -1)),
				"after_followup_phase": int(followup_snap_003_extra.get("phase", -1)),
				"col1_state": str(p1_after_followup_003_extra.get("artifacts", [])[0].get("state", "")),
			}
			print(JSON.stringify(payload_003_extra.merged({"scenario": "003_charge_extra_dust_rise"}, true)))
			if not ok_003_extra:
				return 1
			return 0
		"003_ultimate_resolution":
			_bootstrap_match()
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_003: Dictionary = gm.engine.game_state.players[1]
			var p2_003: Dictionary = gm.engine.game_state.players[2]
			p1_003.artifacts[2]["active"] = true
			p1_003.artifacts[2]["charge"] = 4
			p1_003.dice.attack = [{"id": 930, "val": 2}, {"id": 931, "val": 6}]
			p1_003.dice.defense = [{"id": 932, "val": 1}]
			p1_003.dice.meditation = [{"id": 933, "val": 4}, {"id": 934, "val": 5}]
			p2_003.dice.attack = [{"id": 935, "val": 3}]
			p2_003.dice.defense = [{"id": 936, "val": 2}, {"id": 937, "val": 4}]
			p2_003.dice.meditation = [{"id": 938, "val": 1}, {"id": 939, "val": 2}, {"id": 940, "val": 6}]
			var start_003_ultimate: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var prompt_003_ultimate: Dictionary = _pending_prompt(start_003_ultimate.get("snapshot", {}))
			var confirmed_003: Dictionary = _confirm_effect_prompts(start_003_ultimate)
			var target_prompt_003_a: Dictionary = _pending_prompt(confirmed_003.get("snapshot", {}))
			var pick_003_attack: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:attack:935", "selection": []},
			})
			var target_prompt_003_b: Dictionary = _pending_prompt(pick_003_attack.get("snapshot", {}))
			var pick_003_defense: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:936", "selection": []},
			})
			var target_prompt_003_c: Dictionary = _pending_prompt(pick_003_defense.get("snapshot", {}))
			var pick_003_meditation_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:meditation:938", "selection": []},
			})
			var target_prompt_003_d: Dictionary = _pending_prompt(pick_003_meditation_a.get("snapshot", {}))
			var resolved_003: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:meditation:939", "selection": []},
			})
			var snap_003: Dictionary = resolved_003.get("snapshot", {})
			var p1_after_003: Dictionary = _player_state(snap_003, 1)
			var p2_after_003: Dictionary = _player_state(snap_003, 2)
			var ok_003 := str(prompt_003_ultimate.get("kind", "")) == "effect_confirmation" \
				and str(target_prompt_003_a.get("kind", "")) == "effect_target_selection" \
				and int(target_prompt_003_a.get("player_id", target_prompt_003_a.get("player", 0))) == 1 \
				and str(target_prompt_003_b.get("kind", "")) == "effect_target_selection" \
				and str(target_prompt_003_c.get("kind", "")) == "effect_target_selection" \
				and str(target_prompt_003_d.get("kind", "")) == "effect_target_selection" \
				and _pending_prompt(snap_003).is_empty() \
				and bool(p1_after_003.get("ultimate_used", false)) \
				and int(p1_after_003.get("dice", {}).get("defense", []).size()) == 3 \
				and int(p2_after_003.get("dice", {}).get("attack", []).size()) == 0 \
				and int(p2_after_003.get("dice", {}).get("defense", []).size()) == 1 \
				and int(p2_after_003.get("dice", {}).get("meditation", []).size()) == 1 \
				and int(p2_after_003.get("life", -1)) == 41
			return _scenario_output("003_ultimate_resolution", {
				"ok": ok_003,
				"confirm_prompt": str(prompt_003_ultimate.get("kind", "")),
				"target_prompt_a": str(target_prompt_003_a.get("kind", "")),
				"target_prompt_player": int(target_prompt_003_a.get("player_id", target_prompt_003_a.get("player", 0))),
				"target_prompt_b": str(target_prompt_003_b.get("kind", "")),
				"target_prompt_c": str(target_prompt_003_c.get("kind", "")),
				"target_prompt_d": str(target_prompt_003_d.get("kind", "")),
				"final_prompt": str(_pending_prompt(snap_003).get("kind", "")),
				"p1_dice": p1_after_003.get("dice", {}),
				"p2_dice": p2_after_003.get("dice", {}),
				"p1_ultimate_used": bool(p1_after_003.get("ultimate_used", false)),
				"p2_life_after": int(p2_after_003.get("life", -1)),
			})
		"003_ultimate_invalid_target_choice":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_003_invalid: Dictionary = gm.engine.game_state.players[1]
			var p2_003_invalid: Dictionary = gm.engine.game_state.players[2]
			p1_003_invalid.artifacts[2]["active"] = true
			p1_003_invalid.artifacts[2]["charge"] = 4
			p1_003_invalid.dice.attack = [{"id": 930, "val": 2}, {"id": 931, "val": 6}]
			p1_003_invalid.dice.defense = [{"id": 932, "val": 1}]
			p1_003_invalid.dice.meditation = [{"id": 933, "val": 4}, {"id": 934, "val": 5}]
			p2_003_invalid.dice.attack = [{"id": 935, "val": 3}]
			p2_003_invalid.dice.defense = [{"id": 936, "val": 2}, {"id": 937, "val": 4}]
			p2_003_invalid.dice.meditation = [{"id": 938, "val": 1}, {"id": 939, "val": 2}, {"id": 940, "val": 6}]
			var start_003_invalid: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirmed_003_invalid: Dictionary = _confirm_effect_prompts(start_003_invalid)
			var first_pick_003_invalid: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:936", "selection": []},
			})
			var invalid_pick_003: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:937", "selection": []},
			})
			var snap_003_invalid: Dictionary = invalid_pick_003.get("snapshot", {})
			var prompt_003_invalid: Dictionary = _pending_prompt(snap_003_invalid)
			var p2_after_003_invalid: Dictionary = _player_state(snap_003_invalid, 2)
			return _scenario_output("003_ultimate_invalid_target_choice", {
				"ok": str(_pending_prompt(first_pick_003_invalid.get("snapshot", {})).get("kind", "")) == "effect_target_selection" \
					and str(prompt_003_invalid.get("kind", "")) == "effect_target_selection" \
					and int(prompt_003_invalid.get("player_id", prompt_003_invalid.get("player", 0))) == 1 \
					and int(p2_after_003_invalid.get("dice", {}).get("attack", []).size()) == 1 \
					and int(p2_after_003_invalid.get("dice", {}).get("defense", []).size()) == 2 \
					and int(p2_after_003_invalid.get("dice", {}).get("meditation", []).size()) == 3 \
					and int(p2_after_003_invalid.get("life", -1)) == 50,
				"prompt_kind": str(prompt_003_invalid.get("kind", "")),
				"prompt_player": int(prompt_003_invalid.get("player_id", prompt_003_invalid.get("player", 0))),
				"p2_dice": p2_after_003_invalid.get("dice", {}),
				"p2_life_after": int(p2_after_003_invalid.get("life", -1)),
			})
		"006_ultimate_resolution":
			_bootstrap_match({
				1: ["004", "005", "006"],
				2: ["001", "002", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_006: Dictionary = gm.engine.game_state.players[1]
			var p2_006: Dictionary = gm.engine.game_state.players[2]
			p1_006.artifacts[2]["active"] = true
			p1_006.artifacts[2]["charge"] = 4
			p1_006.dice.attack = [{"id": 950, "val": 3}]
			p2_006.dice.defense = [{"id": 951, "val": 1}, {"id": 952, "val": 2}, {"id": 953, "val": 5}, {"id": 954, "val": 6}]
			var start_006: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirm_prompt_006: Dictionary = _pending_prompt(start_006.get("snapshot", {}))
			var confirmed_006: Dictionary = _confirm_effect_prompts(start_006)
			var cost_prompt_006: Dictionary = _pending_prompt(confirmed_006.get("snapshot", {}))
			var pay_cost_006: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost:attack:950", "selection": []},
			})
			var target_prompt_006: Dictionary = _pending_prompt(pay_cost_006.get("snapshot", {}))
			var pick_target_006_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:951", "selection": []},
			})
			var target_prompt_006_b: Dictionary = _pending_prompt(pick_target_006_a.get("snapshot", {}))
			gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:952", "selection": []},
			})
			var resolved_006: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:953", "selection": []},
			})
			var snap_006: Dictionary = resolved_006.get("snapshot", {})
			var p1_attack_006: Array = _player_state(snap_006, 1).get("dice", {}).get("attack", [])
			var p2_defense_006: Array = _player_state(snap_006, 2).get("dice", {}).get("defense", [])
			return _scenario_output("006_ultimate_resolution", {
				"ok": str(confirm_prompt_006.get("kind", "")) == "effect_confirmation" \
					and str(cost_prompt_006.get("kind", "")) == "effect_die_selection" \
					and str(target_prompt_006.get("kind", "")) == "effect_target_selection" \
					and str(target_prompt_006_b.get("kind", "")) == "effect_target_selection" \
					and int(p1_attack_006.size()) == 3 \
					and int(p2_defense_006.size()) == 1 \
					and bool(_player_state(snap_006, 1).get("ultimate_used", false)),
				"confirm_prompt": str(confirm_prompt_006.get("kind", "")),
				"cost_prompt": str(cost_prompt_006.get("kind", "")),
				"target_prompt_a": str(target_prompt_006.get("kind", "")),
				"target_prompt_b": str(target_prompt_006_b.get("kind", "")),
				"p1_attack": p1_attack_006,
				"p2_defense": p2_defense_006,
				"p1_ultimate_used": bool(_player_state(snap_006, 1).get("ultimate_used", false)),
			})
		"006_charge_attack_gain":
			_bootstrap_match({
				1: ["004", "005", "006"],
				2: ["001", "002", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_006_charge: Dictionary = gm.engine.game_state.players[1]
			p1_006_charge.artifacts[2]["charge"] = 3
			p1_006_charge.artifacts[2]["active"] = false
			p1_006_charge.dice.attack = []
			p1_006_charge.dice.meditation = [{"id": 961, "val": 5}]
			var charge_006: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [961]},
			})
			var snap_006_charge: Dictionary = charge_006.get("snapshot", {})
			var p1_after_006_charge: Dictionary = _player_state(snap_006_charge, 1)
			var attack_after_006_charge: Array = p1_after_006_charge.get("dice", {}).get("attack", [])
			return _scenario_output("006_charge_attack_gain", {
				"ok": str(_pending_prompt(snap_006_charge).get("kind", "")) == "" \
					and int(p1_after_006_charge.get("artifacts", [])[2].get("charge", -1)) == 4 \
					and int(attack_after_006_charge.size()) == 1 \
					and int(attack_after_006_charge[0].get("val", 0)) == 4,
				"prompt_kind": str(_pending_prompt(snap_006_charge).get("kind", "")),
				"charge": int(p1_after_006_charge.get("artifacts", [])[2].get("charge", -1)),
				"attack_dice": attack_after_006_charge,
			})
		"001_left_requires_target_selection":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_001_left: Dictionary = gm.engine.game_state.players[1]
			var p2_001_left: Dictionary = gm.engine.game_state.players[2]
			p1_001_left.artifacts[0]["state"] = "left"
			p1_001_left.dice.meditation = [{"id": 1011, "val": 2}, {"id": 1012, "val": 3}]
			p1_001_left.dice.attack = []
			p1_001_left.dice.defense = []
			p2_001_left.dice.defense = [{"id": 2011, "val": 1}, {"id": 2012, "val": 6}]
			var start_001_left: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": [1011, 1012]},
			})
			var confirm_001_left: Dictionary = _pending_prompt(start_001_left.get("snapshot", {}))
			var after_confirm_001_left: Dictionary = _confirm_effect_prompts(start_001_left)
			var target_prompt_001_left: Dictionary = _pending_prompt(after_confirm_001_left.get("snapshot", {}))
			var after_pick_001_left: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:2011", "selection": []},
			})
			var resolved_001_left: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:2012", "selection": []},
			})
			var snap_001_left: Dictionary = resolved_001_left.get("snapshot", {})
			return _scenario_output("001_left_requires_target_selection", {
				"confirm_prompt": str(confirm_001_left.get("kind", "")),
				"target_prompt": str(target_prompt_001_left.get("kind", "")),
				"after_first_pick_prompt": str(_pending_prompt(after_pick_001_left.get("snapshot", {})).get("kind", "")),
				"p2_defense_after": _player_state(snap_001_left, 2).get("dice", {}).get("defense", []),
			})
		"012_ultimate_prompt":
			_bootstrap_match({
				1: ["001", "002", "012"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_012: Dictionary = gm.engine.game_state.players[1]
			p1_012.artifacts[2]["active"] = true
			p1_012.artifacts[2]["charge"] = 4
			p1_012.dice.meditation = [{"id": 1201, "val": 5}, {"id": 1202, "val": 6}]
			p1_012.dice.attack = []
			p1_012.dice.defense = []
			var start_012: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirm_012: Dictionary = _pending_prompt(start_012.get("snapshot", {}))
			var confirmed_012: Dictionary = _confirm_effect_prompts(start_012)
			var die_prompt_012: Dictionary = _pending_prompt(confirmed_012.get("snapshot", {}))
			var choose_die_012: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "012_die:1201", "selection": []},
			})
			var zone_prompt_012: Dictionary = _pending_prompt(choose_die_012.get("snapshot", {}))
			var choose_zone_012: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "012_zone:defense:1201", "selection": []},
			})
			var follow_prompt_012: Dictionary = _pending_prompt(choose_zone_012.get("snapshot", {}))
			var resolved_012: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "012_finish", "selection": []},
			})
			var snap_012: Dictionary = resolved_012.get("snapshot", {})
			return _scenario_output("012_ultimate_prompt", {
				"confirm_prompt": str(confirm_012.get("kind", "")),
				"die_prompt": str(die_prompt_012.get("kind", "")),
				"zone_prompt": str(zone_prompt_012.get("kind", "")),
				"follow_prompt": str(follow_prompt_012.get("kind", "")),
				"p1_defense_after": _player_state(snap_012, 1).get("dice", {}).get("defense", []),
				"p1_attack_after": _player_state(snap_012, 1).get("dice", {}).get("attack", []),
				"p1_meditation_after": _player_state(snap_012, 1).get("dice", {}).get("meditation", []),
			})
		"ultimate_once_per_match":
			_bootstrap_match()
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_ult_once: Dictionary = gm.engine.game_state.players[1]
			var p2_ult_once: Dictionary = gm.engine.game_state.players[2]
			p1_ult_once.artifacts[2]["active"] = true
			p1_ult_once.artifacts[2]["charge"] = 4
			p1_ult_once.dice.attack = [{"id": 960, "val": 2}, {"id": 961, "val": 6}]
			p1_ult_once.dice.defense = [{"id": 962, "val": 1}]
			p1_ult_once.dice.meditation = [{"id": 963, "val": 4}, {"id": 964, "val": 5}]
			p2_ult_once.dice.attack = [{"id": 965, "val": 3}]
			p2_ult_once.dice.defense = [{"id": 966, "val": 2}, {"id": 967, "val": 4}]
			p2_ult_once.dice.meditation = [{"id": 968, "val": 1}, {"id": 969, "val": 2}, {"id": 970, "val": 6}]
			var first_ult_once: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var confirmed_first_ult_once: Dictionary = _confirm_effect_prompts(first_ult_once)
			var first_pick_attack_ult_once: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:attack:965", "selection": []},
			})
			var first_pick_defense_ult_once: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:966", "selection": []},
			})
			var first_pick_meditation_a_ult_once: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:meditation:968", "selection": []},
			})
			var resolved_first_ult_once: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:meditation:969", "selection": []},
			})
			var snap_first_ult_once: Dictionary = resolved_first_ult_once.get("snapshot", {})
			p1_ult_once.artifacts[2]["active"] = true
			p1_ult_once.artifacts[2]["charge"] = 4
			p1_ult_once.dice.attack = [{"id": 971, "val": 6}]
			p2_ult_once.dice.defense = [{"id": 972, "val": 2}]
			var second_ult_once: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 3, "consumed_dice_ids": []},
			})
			var snap_second_ult_once: Dictionary = second_ult_once.get("snapshot", {})
			var p1_after_ult_once: Dictionary = _player_state(snap_second_ult_once, 1)
			var p2_after_ult_once: Dictionary = _player_state(snap_second_ult_once, 2)
			var ok_ult_once := str(_pending_prompt(confirmed_first_ult_once.get("snapshot", {})).get("kind", "")) == "effect_target_selection" \
				and str(_pending_prompt(first_pick_attack_ult_once.get("snapshot", {})).get("kind", "")) == "effect_target_selection" \
				and str(_pending_prompt(first_pick_defense_ult_once.get("snapshot", {})).get("kind", "")) == "effect_target_selection" \
				and str(_pending_prompt(first_pick_meditation_a_ult_once.get("snapshot", {})).get("kind", "")) == "effect_target_selection" \
				and bool(p1_after_ult_once.get("ultimate_used", false)) \
				and int(p2_after_ult_once.get("life", -1)) == int(_player_state(snap_first_ult_once, 2).get("life", -2)) \
				and int(p1_after_ult_once.get("dice", {}).get("attack", []).size()) == 1
			return _scenario_output("ultimate_once_per_match", {
				"ok": ok_ult_once,
				"life_after_first": int(_player_state(snap_first_ult_once, 2).get("life", -1)),
				"life_after_second": int(p2_after_ult_once.get("life", -1)),
				"p1_attack_after_second": p1_after_ult_once.get("dice", {}).get("attack", []),
				"ultimate_used": bool(p1_after_ult_once.get("ultimate_used", false)),
			})
		"startup_cost_prompt_matrix":
			var matrix_results: Array = []
			var matrix_cases: Array = [
				{"name": "001_left", "loadout": ["001", "029", "003"], "artifact_col": 1, "side": "left", "defense": [], "attack": [], "meditation": [{"id": 1001, "val": 1}, {"id": 1002, "val": 3}, {"id": 1003, "val": 5}]},
				{"name": "002_right", "loadout": ["001", "002", "003"], "artifact_col": 2, "side": "right", "defense": [], "attack": [], "meditation": [{"id": 2001, "val": 1}, {"id": 2002, "val": 3}, {"id": 2003, "val": 5}]},
				{"name": "004_left", "loadout": ["004", "029", "003"], "artifact_col": 1, "side": "left", "defense": [], "attack": [{"id": 4001, "val": 4}], "meditation": []},
				{"name": "005_right", "loadout": ["001", "005", "003"], "artifact_col": 2, "side": "right", "defense": [], "attack": [{"id": 5001, "val": 2}, {"id": 5002, "val": 6}], "meditation": []},
				{"name": "007_left", "loadout": ["007", "029", "003"], "artifact_col": 1, "side": "left", "defense": [{"id": 7001, "val": 2}], "attack": [{"id": 7002, "val": 4}], "meditation": [{"id": 7003, "val": 6}]},
				{"name": "007_right", "loadout": ["007", "029", "003"], "artifact_col": 1, "side": "right", "defense": [], "attack": [{"id": 7011, "val": 1}, {"id": 7012, "val": 2}, {"id": 7013, "val": 3}, {"id": 7014, "val": 4}], "meditation": []},
				{"name": "008_right", "loadout": ["001", "008", "003"], "artifact_col": 2, "side": "right", "defense": [], "attack": [], "meditation": [{"id": 8001, "val": 2}, {"id": 8002, "val": 5}]},
				{"name": "011_left", "loadout": ["001", "011", "003"], "artifact_col": 2, "side": "left", "defense": [{"id": 1101, "val": 1}, {"id": 1102, "val": 4}], "attack": [], "meditation": []},
				{"name": "011_right", "loadout": ["001", "011", "003"], "artifact_col": 2, "side": "right", "defense": [], "attack": [{"id": 1111, "val": 2}, {"id": 1112, "val": 5}], "meditation": []},
				{"name": "017_right", "loadout": ["001", "017", "003"], "artifact_col": 2, "side": "right", "defense": [], "attack": [], "meditation": [{"id": 1701, "val": 2}, {"id": 1702, "val": 5}]},
				{"name": "019_right", "loadout": ["019", "029", "003"], "artifact_col": 1, "side": "right", "defense": [{"id": 1901, "val": 1}], "attack": [{"id": 1902, "val": 3}], "meditation": [{"id": 1903, "val": 5}]},
				{"name": "022_left", "loadout": ["022", "029", "003"], "artifact_col": 1, "side": "left", "defense": [], "attack": [{"id": 2201, "val": 2}], "meditation": [{"id": 2202, "val": 3}]},
				{"name": "023_left", "loadout": ["001", "023", "003"], "artifact_col": 2, "side": "left", "defense": [{"id": 2301, "val": 4}], "attack": [], "meditation": []},
				{"name": "032_right", "loadout": ["001", "032", "003"], "artifact_col": 2, "side": "right", "defense": [], "attack": [{"id": 3201, "val": 6}], "meditation": []},
				{"name": "035_right", "loadout": ["001", "035", "003"], "artifact_col": 2, "side": "right", "defense": [], "attack": [], "meditation": [{"id": 3501, "val": 5}, {"id": 3502, "val": 5}]},
			]
			var matrix_ok := true
			for case_variant in matrix_cases:
				var case_data: Dictionary = case_variant
				_bootstrap_match({
					1: case_data.get("loadout", []).duplicate(),
					2: ["004", "005", "006"],
				})
				gm.engine.current_phase = gm.GamePhase.MAIN
				gm.engine.active_player_id = 1
				var p1_matrix: Dictionary = gm.engine.game_state.players[1]
				var artifact_col_matrix := int(case_data.get("artifact_col", 1))
				p1_matrix.artifacts[artifact_col_matrix - 1]["state"] = str(case_data.get("side", "left"))
				p1_matrix.dice.defense = case_data.get("defense", []).duplicate(true)
				p1_matrix.dice.attack = case_data.get("attack", []).duplicate(true)
				p1_matrix.dice.meditation = case_data.get("meditation", []).duplicate(true)
				var start_matrix: Dictionary = gm.engine.dispatch({
					"type": "use_skill",
					"player_id": 1,
					"payload": {"artifact_col": artifact_col_matrix, "consumed_dice_ids": []},
				})
				var prompt_matrix: Dictionary = _pending_prompt(start_matrix.get("snapshot", {}))
				var prompt_kind_matrix := str(prompt_matrix.get("kind", ""))
				if prompt_kind_matrix != "startup_cost_selection":
					matrix_ok = false
				matrix_results.append({
					"name": str(case_data.get("name", "")),
					"prompt_kind": prompt_kind_matrix,
				})
			return _scenario_output("startup_cost_prompt_matrix", {
				"ok": matrix_ok,
				"results": matrix_results,
			})
		"002_right_startup_resolves":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_002_right: Dictionary = gm.engine.game_state.players[1]
			p1_002_right.artifacts[1]["state"] = "right"
			p1_002_right.dice.defense = []
			p1_002_right.dice.attack = []
			p1_002_right.dice.meditation = [{"id": 5201, "val": 1}, {"id": 5202, "val": 3}, {"id": 5203, "val": 5}]
			var start_002_right: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [5201, 5202, 5203]},
			})
			var confirm_002_right: Dictionary = _pending_prompt(start_002_right.get("snapshot", {}))
			var resolved_002_right: Dictionary = _confirm_effect_prompts(start_002_right)
			var snap_002_right: Dictionary = resolved_002_right.get("snapshot", {})
			var final_prompt_002_right: Dictionary = _pending_prompt(snap_002_right)
			var p1_after_002_right: Dictionary = _player_state(snap_002_right, 1)
			var ok_002_right := str(confirm_002_right.get("kind", "")) == "effect_confirmation" \
				and final_prompt_002_right.is_empty() \
				and int(p1_after_002_right.get("002_dmg_buff", 0)) == 1 \
				and int(p1_after_002_right.get("dice", {}).get("attack", []).size()) == 2 \
				and int(p1_after_002_right.get("dice", {}).get("defense", []).size()) == 2 \
				and int(p1_after_002_right.get("dice", {}).get("meditation", []).size()) == 0
			return _scenario_output("002_right_startup_resolves", {
				"ok": ok_002_right,
				"confirm_prompt": str(confirm_002_right.get("kind", "")),
				"final_prompt": str(final_prompt_002_right.get("kind", "")),
				"p1_attack": p1_after_002_right.get("dice", {}).get("attack", []),
				"p1_defense": p1_after_002_right.get("dice", {}).get("defense", []),
				"p1_meditation": p1_after_002_right.get("dice", {}).get("meditation", []),
				"p1_damage_buff": int(p1_after_002_right.get("002_dmg_buff", 0)),
			})
		"004_left_startup_resolves":
			_bootstrap_match({
				1: ["004", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_004_left: Dictionary = gm.engine.game_state.players[1]
			p1_004_left.artifacts[0]["state"] = "left"
			p1_004_left.dice.defense = []
			p1_004_left.dice.attack = [{"id": 5401, "val": 4}]
			p1_004_left.dice.meditation = []
			var start_004_left: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": [5401]},
			})
			var confirm_004_left: Dictionary = _pending_prompt(start_004_left.get("snapshot", {}))
			var resolved_004_left: Dictionary = _confirm_effect_prompts(start_004_left)
			var snap_004_left: Dictionary = resolved_004_left.get("snapshot", {})
			var final_prompt_004_left: Dictionary = _pending_prompt(snap_004_left)
			var p1_after_004_left: Dictionary = _player_state(snap_004_left, 1)
			return _scenario_output("004_left_startup_resolves", {
				"ok": str(confirm_004_left.get("kind", "")) == "effect_confirmation" \
					and final_prompt_004_left.is_empty() \
					and int(p1_after_004_left.get("artifacts", [])[0].get("stacks", -1)) == 1 \
					and int(p1_after_004_left.get("dice", {}).get("attack", []).size()) == 0,
				"confirm_prompt": str(confirm_004_left.get("kind", "")),
				"final_prompt": str(final_prompt_004_left.get("kind", "")),
				"stacks": int(p1_after_004_left.get("artifacts", [])[0].get("stacks", -1)),
				"p1_attack": p1_after_004_left.get("dice", {}).get("attack", []),
			})
		"028_activation_turn_scope":
			_bootstrap_match({
				1: ["028", "002", "003"],
				2: ["004", "005", "006"],
			})
			var p1_028: Dictionary = gm.engine.game_state.players[1]
			p1_028.artifacts[0]["state"] = "left"
			gm.engine._dispatch_timing("dust_rise_activate", {
				"player_id": 1,
				"opponent_id": 2,
				"artifact_col": 1,
			})
			var confirm_028: Dictionary = _pending_prompt(gm.engine.get_snapshot())
			gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "confirm", "selection": []},
			})
			var zone_after_028 := str(gm.engine._skill_logic().allow_defense_zone_for_attack(1, gm.engine.game_state))
			var force_value_028 := int(gm.engine._skill_logic().modify_attack_value(1, 3, gm.engine.game_state))
			gm.engine._dispatch_timing("damage_after", {
				"player_id": 1,
				"opponent_id": 2,
				"attack": {"attacker": 1, "die_id": 2801, "die_val": 4, "is_virtual": false},
				"damage": 2,
			})
			var hits_after_first_028 := int(gm.engine.game_state.players[1].get("028_turn_hits_left", -1))
			gm.engine._dispatch_timing("damage_after", {
				"player_id": 1,
				"opponent_id": 2,
				"attack": {"attacker": 1, "die_id": 2802, "die_val": 5, "is_virtual": false},
				"damage": 1,
			})
			var force_end_028 := bool(gm.engine.game_state.players[1].get("force_end_main", false))
			gm.engine._dispatch_timing("turn_end", {
				"player_id": 1,
				"opponent_id": 2,
			})
			return _scenario_output("028_activation_turn_scope", {
				"ok": str(confirm_028.get("kind", "")) == "effect_confirmation" \
					and zone_after_028 == "meditation" \
					and force_value_028 == 6 \
					and hits_after_first_028 == 1 \
					and force_end_028 \
					and not gm.engine.game_state.players[1].has("028_turn_block_zone") \
					and not gm.engine.game_state.players[1].has("028_turn_hits_left") \
					and not gm.engine.game_state.players[1].has("028_turn_force_value"),
				"confirm_prompt": str(confirm_028.get("kind", "")),
				"defense_zone": zone_after_028,
				"force_value": force_value_028,
				"hits_after_first": hits_after_first_028,
				"force_end_main": force_end_028,
			})
		"A05_activation_turn_scope":
			_bootstrap_match({
				1: ["A05", "002", "003"],
				2: ["004", "005", "006"],
			})
			var p1_A05: Dictionary = gm.engine.game_state.players[1]
			p1_A05.artifacts[0]["state"] = "right"
			gm.engine._dispatch_timing("dust_rise_activate", {
				"player_id": 1,
				"opponent_id": 2,
				"artifact_col": 1,
			})
			var confirm_A05: Dictionary = _pending_prompt(gm.engine.get_snapshot())
			gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "confirm", "selection": []},
			})
			var zone_after_A05 := str(gm.engine._skill_logic().allow_defense_zone_for_attack(1, gm.engine.game_state))
			var bonus_after_A05 := int(gm.engine._skill_logic().compute_attack_damage_bonus(1, gm.engine.game_state))
			gm.engine._dispatch_timing("damage_after", {
				"player_id": 1,
				"opponent_id": 2,
				"attack": {"attacker": 1, "die_id": 2851, "die_val": 3, "is_virtual": false},
				"damage": 3,
			})
			var hits_after_first_A05 := int(gm.engine.game_state.players[1].get("A05_turn_hits_left", -1))
			gm.engine._dispatch_timing("damage_after", {
				"player_id": 1,
				"opponent_id": 2,
				"attack": {"attacker": 1, "die_id": 2852, "die_val": 6, "is_virtual": false},
				"damage": 2,
			})
			var force_end_A05 := bool(gm.engine.game_state.players[1].get("force_end_main", false))
			gm.engine._dispatch_timing("turn_end", {
				"player_id": 1,
				"opponent_id": 2,
			})
			return _scenario_output("A05_activation_turn_scope", {
				"ok": str(confirm_A05.get("kind", "")) == "effect_confirmation" \
					and zone_after_A05 == "attack" \
					and bonus_after_A05 == 3 \
					and hits_after_first_A05 == 1 \
					and force_end_A05 \
					and not gm.engine.game_state.players[1].has("A05_turn_block_zone") \
					and not gm.engine.game_state.players[1].has("A05_turn_hits_left") \
					and not gm.engine.game_state.players[1].has("A05_turn_damage_bonus"),
				"confirm_prompt": str(confirm_A05.get("kind", "")),
				"defense_zone": zone_after_A05,
				"damage_bonus": bonus_after_A05,
				"hits_after_first": hits_after_first_A05,
				"force_end_main": force_end_A05,
			})
		"A06_left_store_unique":
			_bootstrap_match({
				1: ["A06", "002", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.game_state.players[1].artifacts[0]["state"] = "left"
			gm.engine._dispatch_timing("damage_after", {
				"player_id": 1,
				"opponent_id": 2,
				"attack": {"attacker": 1, "die_id": 2861, "die_val": 3, "is_virtual": false},
				"damage": 2,
			})
			gm.engine._dispatch_timing("damage_after", {
				"player_id": 1,
				"opponent_id": 2,
				"attack": {"attacker": 1, "die_id": 2862, "die_val": 3, "is_virtual": false},
				"damage": 1,
			})
			gm.engine._dispatch_timing("damage_after", {
				"player_id": 1,
				"opponent_id": 2,
				"attack": {"attacker": 1, "die_id": 2863, "die_val": 5, "is_virtual": false},
				"damage": 4,
			})
			var stored_A06_left: Array = _player_state(gm.engine.get_snapshot(), 1).get("artifacts", [])[0].get("stored_dice", []).duplicate(true)
			var stored_vals_A06_left: Array = []
			for stored_A06_variant in stored_A06_left:
				stored_vals_A06_left.append(int(Dictionary(stored_A06_variant).get("val", 0)))
			stored_vals_A06_left.sort()
			return _scenario_output("A06_left_store_unique", {
				"ok": stored_A06_left.size() == 2 and stored_vals_A06_left == [3, 5],
				"stored_dice": stored_A06_left,
				"stored_vals": stored_vals_A06_left,
			})
		"A06_right_gain_limit":
			_bootstrap_match({
				1: ["A06", "002", "003"],
				2: ["004", "005", "006"],
			})
			var p1_A06_right: Dictionary = gm.engine.game_state.players[1]
			p1_A06_right.artifacts[0]["state"] = "right"
			p1_A06_right.artifacts[0]["stored_dice"] = [
				{"id": 2871, "val": 1, "type": "attack"},
				{"id": 2872, "val": 4, "type": "attack"},
				{"id": 2873, "val": 6, "type": "attack"},
			]
			p1_A06_right.dice.attack = []
			gm.engine._skill_logic().on_zone_dice_consumed(1, "defense", 1, gm.engine.game_state)
			gm.engine._skill_logic().on_zone_dice_consumed(1, "meditation", 2, gm.engine.game_state)
			var attack_after_limit_A06: Array = _player_state(gm.engine.get_snapshot(), 1).get("dice", {}).get("attack", []).duplicate(true)
			var gain_after_limit_A06 := int(gm.engine.game_state.players[1].get("A06_gain_this_turn", -1))
			gm.engine._skill_logic().on_turn_start(2, gm.engine.game_state)
			var gain_after_reset_A06 := int(gm.engine.game_state.players[1].get("A06_gain_this_turn", -1))
			gm.engine._skill_logic().on_zone_dice_consumed(1, "defense", 1, gm.engine.game_state)
			var attack_after_reset_A06: Array = _player_state(gm.engine.get_snapshot(), 1).get("dice", {}).get("attack", []).duplicate(true)
			return _scenario_output("A06_right_gain_limit", {
				"ok": attack_after_limit_A06.size() == 2 \
					and gain_after_limit_A06 == 2 \
					and gain_after_reset_A06 == 0 \
					and attack_after_reset_A06.size() == 3,
				"attack_after_limit": attack_after_limit_A06,
				"gain_after_limit": gain_after_limit_A06,
				"gain_after_reset": gain_after_reset_A06,
				"attack_after_reset": attack_after_reset_A06,
			})
		"A06_right_target_discard_gain":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["A06", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_A06_target: Dictionary = gm.engine.game_state.players[1]
			var p2_A06_target: Dictionary = gm.engine.game_state.players[2]
			p1_A06_target.artifacts[0]["state"] = "left"
			p1_A06_target.dice.meditation = [{"id": 2881, "val": 2}]
			p1_A06_target.dice.attack = []
			p1_A06_target.dice.defense = []
			p2_A06_target.artifacts[0]["state"] = "right"
			p2_A06_target.artifacts[0]["stored_dice"] = [
				{"id": 2882, "val": 3, "type": "attack"},
				{"id": 2883, "val": 6, "type": "attack"},
			]
			p2_A06_target.dice.attack = []
			p2_A06_target.dice.defense = [{"id": 2884, "val": 1}]
			var start_A06_target: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": [2881]},
			})
			var confirmed_A06_target: Dictionary = _confirm_effect_prompts(start_A06_target)
			var target_prompt_A06: Dictionary = _pending_prompt(confirmed_A06_target.get("snapshot", {}))
			var resolved_A06_target: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:2884", "selection": []},
			})
			var snap_A06_target: Dictionary = resolved_A06_target.get("snapshot", {})
			return _scenario_output("A06_right_target_discard_gain", {
				"ok": str(target_prompt_A06.get("kind", "")) == "effect_target_selection" \
					and int(_player_state(snap_A06_target, 2).get("dice", {}).get("defense", []).size()) == 0 \
					and int(_player_state(snap_A06_target, 2).get("dice", {}).get("attack", []).size()) == 1 \
					and int(_player_state(snap_A06_target, 2).get("dice", {}).get("attack", [])[0].get("val", 0)) == 2,
				"target_prompt": str(target_prompt_A06.get("kind", "")),
				"p2_attack": _player_state(snap_A06_target, 2).get("dice", {}).get("attack", []),
				"p2_defense": _player_state(snap_A06_target, 2).get("dice", {}).get("defense", []),
			})
		"005_right_startup_prompt":
			_bootstrap_match({
				1: ["001", "005", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_005_right: Dictionary = gm.engine.game_state.players[1]
			p1_005_right.artifacts[1]["state"] = "right"
			p1_005_right.dice.defense = []
			p1_005_right.dice.attack = [{"id": 5051, "val": 2}, {"id": 5052, "val": 6}, {"id": 5053, "val": 4}]
			p1_005_right.dice.meditation = []
			var start_005_right: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": []},
			})
			var prompt_005_right: Dictionary = _pending_prompt(start_005_right.get("snapshot", {}))
			var first_005_right: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost:attack:5051", "selection": []},
			})
			var prompt_005_right_second: Dictionary = _pending_prompt(first_005_right.get("snapshot", {}))
			var resolve_005_right: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost:attack:5052", "selection": []},
			})
			var confirm_prompt_005_right: Dictionary = _pending_prompt(resolve_005_right.get("snapshot", {}))
			var confirmed_005_right: Dictionary = _confirm_effect_prompts(resolve_005_right)
			var snap_005_right: Dictionary = confirmed_005_right.get("snapshot", {})
			var final_prompt_005_right: Dictionary = _pending_prompt(snap_005_right)
			var p1_after_005_right: Dictionary = _player_state(snap_005_right, 1)
			var ok_005_right := str(prompt_005_right.get("kind", "")) == "startup_cost_selection" \
				and str(prompt_005_right_second.get("kind", "")) == "startup_cost_selection" \
				and str(confirm_prompt_005_right.get("kind", "")) == "effect_confirmation" \
				and final_prompt_005_right.is_empty() \
				and int(p1_after_005_right.get("dice", {}).get("attack", []).size()) == 1 \
				and int(p1_after_005_right.get("dice", {}).get("defense", []).size()) == 2 \
				and int(p1_after_005_right.get("dice", {}).get("meditation", []).size()) == 1
			return _scenario_output("005_right_startup_prompt", {
				"ok": ok_005_right,
				"prompt_kind": str(prompt_005_right.get("kind", "")),
				"followup_prompt": str(prompt_005_right_second.get("kind", "")),
				"confirm_prompt": str(confirm_prompt_005_right.get("kind", "")),
				"final_prompt": str(final_prompt_005_right.get("kind", "")),
				"p1_attack": p1_after_005_right.get("dice", {}).get("attack", []),
				"p1_defense": p1_after_005_right.get("dice", {}).get("defense", []),
				"p1_meditation": p1_after_005_right.get("dice", {}).get("meditation", []),
			})
		"014_activation_prompt":
			_bootstrap_match({
				1: ["014", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_014: Dictionary = gm.engine.game_state.players[1]
			var p2_014: Dictionary = gm.engine.game_state.players[2]
			p1_014.dice.meditation = [{"id": 1401, "val": 5}]
			p2_014.dice.defense = [{"id": 2401, "val": 6}, {"id": 2402, "val": 4}]
			p2_014.dice.attack = [{"id": 2403, "val": 6}]
			p2_014.dice.meditation = []
			var start_014: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "left", "consumed_dice_ids": [1401]},
			})
			var prompt_014: Dictionary = _pending_prompt(start_014.get("snapshot", {}))
			var choose_014: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "014_pick:2:2401", "selection": []},
			})
			var prompt_014_second: Dictionary = _pending_prompt(choose_014.get("snapshot", {}))
			var resolve_014: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "014_finish", "selection": []},
			})
			var snap_014: Dictionary = resolve_014.get("snapshot", {})
			var die_entry_014: Dictionary = gm.engine._find_die_entry(2, 2401)
			var ok_014: bool = str(prompt_014.get("kind", "")) == "014_activation" \
				and str(prompt_014_second.get("kind", "")) == "014_activation" \
				and int(_player_state(snap_014, 1).get("life", -1)) == 48 \
				and int(die_entry_014.get("die", {}).get("val", 0)) == 1 \
				and int(_player_state(snap_014, 1).get("dice", {}).get("meditation", []).size()) == 2
			return _scenario_output("014_activation_prompt", {
				"ok": ok_014,
				"prompt_kind": str(prompt_014.get("kind", "")),
				"followup_prompt": str(prompt_014_second.get("kind", "")),
				"p1_life_after": int(_player_state(snap_014, 1).get("life", -1)),
				"target_die_value": int(die_entry_014.get("die", {}).get("val", 0)),
				"p1_meditation": _player_state(snap_014, 1).get("dice", {}).get("meditation", []),
			})
		"014_left_prompt":
			_bootstrap_match({
				1: ["014", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_014_left: Dictionary = gm.engine.game_state.players[1]
			var p2_014_left: Dictionary = gm.engine.game_state.players[2]
			p1_014_left.dice.meditation = [{"id": 1410, "val": 5}]
			p2_014_left.dice.defense = [{"id": 2401, "val": 6}]
			p2_014_left.dice.attack = [{"id": 2403, "val": 6}]
			p2_014_left.dice.meditation = []
			var start_014_left: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "left", "consumed_dice_ids": [1410]},
			})
			var prompt_014_left: Dictionary = _pending_prompt(start_014_left.get("snapshot", {}))
			gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "014_pick:2:2403", "selection": []},
			})
			var resolve_014_left: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "014_finish", "selection": []},
			})
			var snap_014_left: Dictionary = resolve_014_left.get("snapshot", {})
			var changed_014_left: Dictionary = gm.engine._find_die_entry(2, 2403)
			var untouched_014_left: Dictionary = gm.engine._find_die_entry(2, 2401)
			var p1_after_014_left: Dictionary = _player_state(snap_014_left, 1)
			var ok_014_left: bool = str(prompt_014_left.get("kind", "")) == "014_activation" \
				and int(changed_014_left.get("die", {}).get("val", 0)) == 1 \
				and int(untouched_014_left.get("die", {}).get("val", 0)) == 6 \
				and int(p1_after_014_left.get("life", -1)) == 48 \
				and int(p1_after_014_left.get("dice", {}).get("meditation", []).size()) == 2
			return _scenario_output("014_left_prompt", {
				"ok": ok_014_left,
				"prompt_kind": str(prompt_014_left.get("kind", "")),
				"changed_value": int(changed_014_left.get("die", {}).get("val", 0)),
				"untouched_value": int(untouched_014_left.get("die", {}).get("val", 0)),
				"p1_life_after": int(p1_after_014_left.get("life", -1)),
				"p1_meditation": p1_after_014_left.get("dice", {}).get("meditation", []),
			})
		"014_right_prompt":
			_bootstrap_match({
				1: ["014", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_014_right: Dictionary = gm.engine.game_state.players[1]
			p1_014_right.dice.defense = [{"id": 1401, "val": 1}]
			p1_014_right.dice.attack = [{"id": 1402, "val": 4}]
			p1_014_right.dice.meditation = [{"id": 1410, "val": 5}]
			var start_014_right: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "right", "consumed_dice_ids": [1410]},
			})
			var prompt_014_right: Dictionary = _pending_prompt(start_014_right.get("snapshot", {}))
			gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "014_pick:1:1401", "selection": []},
			})
			var resolve_014_right: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "014_finish", "selection": []},
			})
			var snap_014_right: Dictionary = resolve_014_right.get("snapshot", {})
			var changed_014_right: Dictionary = gm.engine._find_die_entry(1, 1401)
			var p1_after_014_right: Dictionary = _player_state(snap_014_right, 1)
			var ok_014_right: bool = str(prompt_014_right.get("kind", "")) == "014_activation" \
				and int(changed_014_right.get("die", {}).get("val", 0)) == 6 \
				and int(p1_after_014_right.get("life", -1)) == 48 \
				and int(p1_after_014_right.get("dice", {}).get("meditation", []).size()) == 2
			return _scenario_output("014_right_prompt", {
				"ok": ok_014_right,
				"prompt_kind": str(prompt_014_right.get("kind", "")),
				"changed_value": int(changed_014_right.get("die", {}).get("val", 0)),
				"p1_life_after": int(p1_after_014_right.get("life", -1)),
				"p1_meditation": p1_after_014_right.get("dice", {}).get("meditation", []),
			})
		"014_empty_finish":
			_bootstrap_match({
				1: ["014", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_014_empty: Dictionary = gm.engine.game_state.players[1]
			var p2_014_empty: Dictionary = gm.engine.game_state.players[2]
			p1_014_empty.dice.meditation = [{"id": 1410, "val": 5}]
			p2_014_empty.dice.defense = [{"id": 2401, "val": 6}]
			p2_014_empty.dice.attack = []
			p2_014_empty.dice.meditation = []
			var start_014_empty: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "left", "consumed_dice_ids": [1410]},
			})
			var prompt_014_empty: Dictionary = _pending_prompt(start_014_empty.get("snapshot", {}))
			var resolve_014_empty: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "014_finish", "selection": []},
			})
			var snap_014_empty: Dictionary = resolve_014_empty.get("snapshot", {})
			var unchanged_014_empty: Dictionary = gm.engine._find_die_entry(2, 2401)
			var p1_after_014_empty: Dictionary = _player_state(snap_014_empty, 1)
			var ok_014_empty: bool = str(prompt_014_empty.get("kind", "")) == "014_activation" \
				and int(unchanged_014_empty.get("die", {}).get("val", 0)) == 6 \
				and int(p1_after_014_empty.get("life", -1)) == 50 \
				and int(p1_after_014_empty.get("dice", {}).get("meditation", []).size()) == 0 \
				and _pending_prompt(snap_014_empty).is_empty()
			return _scenario_output("014_empty_finish", {
				"ok": ok_014_empty,
				"prompt_kind": str(prompt_014_empty.get("kind", "")),
				"target_die_value": int(unchanged_014_empty.get("die", {}).get("val", 0)),
				"p1_life_after": int(p1_after_014_empty.get("life", -1)),
				"p1_meditation": p1_after_014_empty.get("dice", {}).get("meditation", []),
			})
		"016_activation_prompt":
			_bootstrap_match({
				1: ["016", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_016_activation: Dictionary = gm.engine.game_state.players[1]
			p1_016_activation.dice.meditation = [{"id": 1601, "val": 5}]
			p1_016_activation.dice.attack = [{"id": 1602, "val": 2}]
			p1_016_activation.dice.defense = []
			var start_016_activation: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "left", "consumed_dice_ids": [1601]},
			})
			var prompt_016_activation: Dictionary = _pending_prompt(start_016_activation.get("snapshot", {}))
			var resolve_016_activation: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "attack", "selection": []},
			})
			var snap_016_activation: Dictionary = resolve_016_activation.get("snapshot", {})
			var ok_016_activation: bool = str(prompt_016_activation.get("kind", "")) == "016_activation" \
				and int(_player_state(snap_016_activation, 1).get("life", -1)) == 40 \
				and int(gm.engine.get_effective_will(1)) == 8 \
				and int(_player_dice_count(_player_state(snap_016_activation, 1))) == 8 \
				and int(_player_state(snap_016_activation, 1).get("dice", {}).get("attack", []).size()) == 8
			return _scenario_output("016_activation_prompt", {
				"ok": ok_016_activation,
				"prompt_kind": str(prompt_016_activation.get("kind", "")),
				"p1_life_after": int(_player_state(snap_016_activation, 1).get("life", -1)),
				"total_dice_after": _player_dice_count(_player_state(snap_016_activation, 1)),
				"effective_will": int(gm.engine.get_effective_will(1)),
				"p1_attack": _player_state(snap_016_activation, 1).get("dice", {}).get("attack", []),
			})
		"034_right_activation_store_prompt":
			_bootstrap_match({
				1: ["034", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_034_activate: Dictionary = gm.engine.game_state.players[1]
			p1_034_activate["034_store"] = [1, 5]
			gm.engine._sync_034_store_to_artifact(1)
			p1_034_activate.dice.meditation = [{"id": 34001, "val": 6}]
			var start_034_activate: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "right", "consumed_dice_ids": [34001]},
			})
			var prompt_034_activate_a: Dictionary = _pending_prompt(start_034_activate.get("snapshot", {}))
			var pick_034_activate_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "034_store_value:2", "selection": []},
			})
			var prompt_034_activate_b: Dictionary = _pending_prompt(pick_034_activate_a.get("snapshot", {}))
			var prompt_034_activate_b_ids: Array = []
			for option_variant in prompt_034_activate_b.get("options", []):
				prompt_034_activate_b_ids.append(str(Dictionary(option_variant).get("id", "")))
			var pick_034_activate_b: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "034_store_value:4", "selection": []},
			})
			var prompt_034_activate_c: Dictionary = _pending_prompt(pick_034_activate_b.get("snapshot", {}))
			var resolve_034_activate: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "034_store_value:6", "selection": []},
			})
			var snap_034_activate: Dictionary = resolve_034_activate.get("snapshot", {})
			var p1_034_activate_after: Dictionary = _player_state(snap_034_activate, 1)
			var ok_034_activate: bool = str(prompt_034_activate_a.get("kind", "")) == "034_store_setup" \
				and str(prompt_034_activate_b.get("kind", "")) == "034_store_setup" \
				and str(prompt_034_activate_c.get("kind", "")) == "034_store_setup" \
				and not prompt_034_activate_b_ids.has("034_store_value:2") \
				and p1_034_activate_after.get("034_store", []) == [2, 4, 6] \
				and str(p1_034_activate_after.get("artifacts", [])[0].get("state", "")) == "right" \
				and _pending_prompt(snap_034_activate).is_empty() \
				and int(snap_034_activate.get("phase", -1)) == gm.GamePhase.MAIN
			return _scenario_output("034_right_activation_store_prompt", {
				"ok": ok_034_activate,
				"prompt_kind": str(prompt_034_activate_a.get("kind", "")),
				"followup_prompt": str(prompt_034_activate_b.get("kind", "")),
				"final_prompt": str(prompt_034_activate_c.get("kind", "")),
				"followup_option_ids": prompt_034_activate_b_ids,
				"p1_store_after": p1_034_activate_after.get("034_store", []),
				"artifact_state": str(p1_034_activate_after.get("artifacts", [])[0].get("state", "")),
				"phase_after": int(snap_034_activate.get("phase", -1)),
			})
		"A03_activation_store_prompt":
			_bootstrap_match({
				1: ["A03", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_A03_activate: Dictionary = gm.engine.game_state.players[1]
			p1_A03_activate["034_store"] = [6, 6]
			gm.engine._sync_034_store_to_artifact(1)
			p1_A03_activate.dice.meditation = [{"id": 34011, "val": 3}]
			var start_A03_activate: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "left", "consumed_dice_ids": [34011]},
			})
			var prompt_A03_activate_a: Dictionary = _pending_prompt(start_A03_activate.get("snapshot", {}))
			var pick_A03_activate_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "034_store_value:2", "selection": []},
			})
			var prompt_A03_activate_b: Dictionary = _pending_prompt(pick_A03_activate_a.get("snapshot", {}))
			var prompt_A03_activate_b_ids: Array = []
			for option_variant in prompt_A03_activate_b.get("options", []):
				prompt_A03_activate_b_ids.append(str(Dictionary(option_variant).get("id", "")))
			var resolve_A03_activate: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "034_store_value:2", "selection": []},
			})
			var snap_A03_activate: Dictionary = resolve_A03_activate.get("snapshot", {})
			var p1_A03_activate_after: Dictionary = _player_state(snap_A03_activate, 1)
			var ok_A03_activate: bool = str(prompt_A03_activate_a.get("kind", "")) == "034_store_setup" \
				and str(prompt_A03_activate_b.get("kind", "")) == "034_store_setup" \
				and prompt_A03_activate_b_ids.has("034_store_value:2") \
				and p1_A03_activate_after.get("034_store", []) == [2, 2] \
				and str(p1_A03_activate_after.get("artifacts", [])[0].get("state", "")) == "left" \
				and _pending_prompt(snap_A03_activate).is_empty() \
				and int(snap_A03_activate.get("phase", -1)) == gm.GamePhase.MAIN
			return _scenario_output("A03_activation_store_prompt", {
				"ok": ok_A03_activate,
				"prompt_kind": str(prompt_A03_activate_a.get("kind", "")),
				"followup_prompt": str(prompt_A03_activate_b.get("kind", "")),
				"followup_option_ids": prompt_A03_activate_b_ids,
				"p1_store_after": p1_A03_activate_after.get("034_store", []),
				"artifact_state": str(p1_A03_activate_after.get("artifacts", [])[0].get("state", "")),
				"phase_after": int(snap_A03_activate.get("phase", -1)),
			})
		"017_veil_prompt":
			_bootstrap_match({
				1: ["001", "017", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.REROLL
			gm.engine.active_player_id = 2
			var p1_017: Dictionary = gm.engine.game_state.players[1]
			var p2_017: Dictionary = gm.engine.game_state.players[2]
			p1_017.artifacts[1]["state"] = "left"
			p1_017.life = 30
			p2_017.dice.defense = [{"id": 1701, "val": 4}]
			p2_017.dice.attack = []
			p2_017.dice.meditation = []
			var start_017: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 2,
				"payload": {},
			})
			var prompt_017: Dictionary = _pending_prompt(start_017.get("snapshot", {}))
			var resolve_017: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "017_discard:2:defense:1701", "selection": []},
			})
			var snap_017: Dictionary = resolve_017.get("snapshot", {})
			var ok_017: bool = str(prompt_017.get("kind", "")) == "017_veil" \
				and int(prompt_017.get("player_id", prompt_017.get("player", 0))) == 1 \
				and int(_player_state(snap_017, 1).get("life", -1)) == 28 \
				and int(_player_dice_count(_player_state(snap_017, 2))) == 0 \
				and int(snap_017.get("phase", -1)) == gm.GamePhase.REROLL
			return _scenario_output("017_veil_prompt", {
				"ok": ok_017,
				"prompt_kind": str(prompt_017.get("kind", "")),
				"prompt_player": int(prompt_017.get("player_id", prompt_017.get("player", 0))),
				"p1_life_after": int(_player_state(snap_017, 1).get("life", -1)),
				"p2_total_dice": _player_dice_count(_player_state(snap_017, 2)),
				"phase_after_prompt": int(snap_017.get("phase", -1)),
			})
		"019_choice_prompt":
			_bootstrap_match({
				1: ["019", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_019: Dictionary = gm.engine.game_state.players[1]
			var p2_019: Dictionary = gm.engine.game_state.players[2]
			p1_019.artifacts[0]["state"] = "right"
			p1_019.dice.attack = [{"id": 1901, "val": 2}]
			p1_019.dice.defense = [{"id": 1902, "val": 4}]
			p1_019.dice.meditation = []
			p2_019.dice.defense = [{"id": 2901, "val": 6}, {"id": 2902, "val": 1}]
			var start_019: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": []},
			})
			var prompt_019_cost_first: Dictionary = _pending_prompt(start_019.get("snapshot", {}))
			var pick_attack_019: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost:attack:1901", "selection": []},
			})
			var prompt_019_cost_second: Dictionary = _pending_prompt(pick_attack_019.get("snapshot", {}))
			var pick_defense_019: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost:defense:1902", "selection": []},
			})
			var prompt_019_finish: Dictionary = _pending_prompt(pick_defense_019.get("snapshot", {}))
			var finish_019: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost_finish", "selection": []},
			})
			var prompt_019_confirm: Dictionary = _pending_prompt(finish_019.get("snapshot", {}))
			var confirmed_019: Dictionary = _confirm_effect_prompts(finish_019)
			var prompt_019_choice_first: Dictionary = _pending_prompt(confirmed_019.get("snapshot", {}))
			var first_019_choice: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "discard_defense", "selection": []},
			})
			var prompt_019_target: Dictionary = _pending_prompt(first_019_choice.get("snapshot", {}))
			var choose_019_target: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_target:defense:2902", "selection": []},
			})
			var prompt_019_choice_second: Dictionary = _pending_prompt(choose_019_target.get("snapshot", {}))
			var resolve_019: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "gain_attack", "selection": []},
			})
			var snap_019: Dictionary = resolve_019.get("snapshot", {})
			var final_prompt_019: Dictionary = _pending_prompt(snap_019)
			var p1_after_019: Dictionary = _player_state(snap_019, 1)
			var p2_after_019: Dictionary = _player_state(snap_019, 2)
			var ok_019 := str(prompt_019_cost_first.get("kind", "")) == "startup_cost_selection" \
				and str(prompt_019_cost_second.get("kind", "")) == "startup_cost_selection" \
				and str(prompt_019_finish.get("kind", "")) == "startup_cost_selection" \
				and str(prompt_019_confirm.get("kind", "")) == "effect_confirmation" \
				and str(prompt_019_choice_first.get("kind", "")) == "019_choice" \
				and str(prompt_019_target.get("kind", "")) == "effect_target_selection" \
				and str(prompt_019_choice_second.get("kind", "")) == "019_choice" \
				and final_prompt_019.is_empty() \
				and str(p1_after_019.get("artifacts", [])[0].get("state", "")) == "left" \
				and int(p1_after_019.get("dice", {}).get("attack", []).size()) == 1 \
				and int(p2_after_019.get("dice", {}).get("defense", []).size()) == 1
			return _scenario_output("019_choice_prompt", {
				"ok": ok_019,
				"prompt_cost_first": str(prompt_019_cost_first.get("kind", "")),
				"prompt_cost_second": str(prompt_019_cost_second.get("kind", "")),
				"prompt_finish": str(prompt_019_finish.get("kind", "")),
				"prompt_confirm": str(prompt_019_confirm.get("kind", "")),
				"prompt_choice_first": str(prompt_019_choice_first.get("kind", "")),
				"prompt_target": str(prompt_019_target.get("kind", "")),
				"prompt_choice_second": str(prompt_019_choice_second.get("kind", "")),
				"final_prompt": str(final_prompt_019.get("kind", "")),
				"col1_state_after": str(p1_after_019.get("artifacts", [])[0].get("state", "")),
				"p1_attack": p1_after_019.get("dice", {}).get("attack", []),
				"p2_defense": p2_after_019.get("dice", {}).get("defense", []),
			})
		"019_choice_prompt_only_gain":
			_bootstrap_match({
				1: ["019", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_019_gain: Dictionary = gm.engine.game_state.players[1]
			var p2_019_gain: Dictionary = gm.engine.game_state.players[2]
			p1_019_gain.artifacts[0]["state"] = "right"
			p1_019_gain.dice.attack = [{"id": 1901, "val": 2}]
			p1_019_gain.dice.defense = [{"id": 1902, "val": 4}]
			p1_019_gain.dice.meditation = []
			p2_019_gain.dice.defense = []
			var start_019_gain: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": []},
			})
			var prompt_019_gain_cost_first: Dictionary = _pending_prompt(start_019_gain.get("snapshot", {}))
			var pick_attack_019_gain: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost:attack:1901", "selection": []},
			})
			var prompt_019_gain_cost_second: Dictionary = _pending_prompt(pick_attack_019_gain.get("snapshot", {}))
			var pick_defense_019_gain: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost:defense:1902", "selection": []},
			})
			var prompt_019_gain_finish: Dictionary = _pending_prompt(pick_defense_019_gain.get("snapshot", {}))
			var finish_019_gain: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost_finish", "selection": []},
			})
			var prompt_019_gain_confirm: Dictionary = _pending_prompt(finish_019_gain.get("snapshot", {}))
			var confirmed_019_gain: Dictionary = _confirm_effect_prompts(finish_019_gain)
			var prompt_019_gain_first: Dictionary = _pending_prompt(confirmed_019_gain.get("snapshot", {}))
			var options_019_gain_first: Array = prompt_019_gain_first.get("options", []).duplicate(true)
			var first_gain_019: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "gain_attack", "selection": []},
			})
			var prompt_019_gain_second: Dictionary = _pending_prompt(first_gain_019.get("snapshot", {}))
			var options_019_gain_second: Array = prompt_019_gain_second.get("options", []).duplicate(true)
			var resolve_019_gain: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "gain_attack", "selection": []},
			})
			var snap_019_gain: Dictionary = resolve_019_gain.get("snapshot", {})
			var p1_after_019_gain: Dictionary = _player_state(snap_019_gain, 1)
			var final_prompt_019_gain: Dictionary = _pending_prompt(snap_019_gain)
			var ok_019_gain: bool = str(prompt_019_gain_cost_first.get("kind", "")) == "startup_cost_selection" \
				and str(prompt_019_gain_cost_second.get("kind", "")) == "startup_cost_selection" \
				and str(prompt_019_gain_finish.get("kind", "")) == "startup_cost_selection" \
				and str(prompt_019_gain_confirm.get("kind", "")) == "effect_confirmation" \
				and str(prompt_019_gain_first.get("kind", "")) == "019_choice" \
				and int(options_019_gain_first.size()) == 1 \
				and str(options_019_gain_first[0].get("id", "")) == "gain_attack" \
				and str(prompt_019_gain_second.get("kind", "")) == "019_choice" \
				and int(options_019_gain_second.size()) == 1 \
				and str(options_019_gain_second[0].get("id", "")) == "gain_attack" \
				and final_prompt_019_gain.is_empty() \
				and int(p1_after_019_gain.get("dice", {}).get("attack", []).size()) == 2 \
				and str(p1_after_019_gain.get("artifacts", [])[0].get("state", "")) == "left"
			return _scenario_output("019_choice_prompt_only_gain", {
				"ok": ok_019_gain,
				"prompt_cost_first": str(prompt_019_gain_cost_first.get("kind", "")),
				"prompt_cost_second": str(prompt_019_gain_cost_second.get("kind", "")),
				"prompt_finish": str(prompt_019_gain_finish.get("kind", "")),
				"prompt_confirm": str(prompt_019_gain_confirm.get("kind", "")),
				"prompt_choice_first": str(prompt_019_gain_first.get("kind", "")),
				"first_options": options_019_gain_first,
				"prompt_choice_second": str(prompt_019_gain_second.get("kind", "")),
				"second_options": options_019_gain_second,
				"final_prompt": str(final_prompt_019_gain.get("kind", "")),
				"p1_attack": p1_after_019_gain.get("dice", {}).get("attack", []),
				"col1_state_after": str(p1_after_019_gain.get("artifacts", [])[0].get("state", "")),
			})
		"025_block_choice":
			_bootstrap_match({
				1: ["025", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_025_block: Dictionary = gm.engine.game_state.players[1]
			var p2_025_block: Dictionary = gm.engine.game_state.players[2]
			p1_025_block.artifacts[0]["state"] = "right"
			p1_025_block.dice.attack = [{"id": 2501, "val": 5}]
			p2_025_block.dice.defense = [{"id": 2502, "val": 2}]
			p2_025_block.dice.attack = [{"id": 2503, "val": 1}]
			p2_025_block.dice.meditation = []
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 5,
				"unblockable": false,
				"die_val": 5,
				"defense_zone": "defense",
				"die_id": 2501,
			}]
			var start_025_block: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": 2502},
			})
			var prompt_025_block: Dictionary = _pending_prompt(start_025_block.get("snapshot", {}))
			var resolve_025_block: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "025_discard:2:attack:2503", "selection": []},
			})
			var snap_025_block: Dictionary = resolve_025_block.get("snapshot", {})
			var ok_025_block: bool = str(prompt_025_block.get("kind", "")) == "025_block" \
				and int(_player_state(snap_025_block, 2).get("dice", {}).get("attack", []).size()) == 0 \
				and Array(snap_025_block.get("pending_attacks", [])).is_empty()
			return _scenario_output("025_block_choice", {
				"ok": ok_025_block,
				"prompt_kind": str(prompt_025_block.get("kind", "")),
				"p2_attack": _player_state(snap_025_block, 2).get("dice", {}).get("attack", []),
				"pending_attacks": snap_025_block.get("pending_attacks", []),
			})
		"031_activation_prompt":
			_bootstrap_match({
				1: ["031", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_031: Dictionary = gm.engine.game_state.players[1]
			var p2_031: Dictionary = gm.engine.game_state.players[2]
			p1_031.artifacts[0]["stacks"] = 3
			p1_031.dice.meditation = [{"id": 3101, "val": 5}]
			p2_031.dice.defense = [{"id": 3102, "val": 1}]
			p2_031.dice.attack = [{"id": 3103, "val": 4}]
			p2_031.dice.meditation = []
			var start_031: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "right", "consumed_dice_ids": [3101]},
			})
			var prompt_031: Dictionary = _pending_prompt(start_031.get("snapshot", {}))
			var first_031: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "031_pick:2:defense:3102", "selection": []},
			})
			var prompt_031_second: Dictionary = _pending_prompt(first_031.get("snapshot", {}))
			var resolve_031: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "031_pick:2:attack:3103", "selection": []},
			})
			var snap_031: Dictionary = resolve_031.get("snapshot", {})
			var ok_031: bool = str(prompt_031.get("kind", "")) == "031_purge" \
				and str(prompt_031_second.get("kind", "")) == "031_purge" \
				and int(_player_state(snap_031, 1).get("artifacts", [])[0].get("stacks", -1)) == 2 \
				and int(_player_dice_count(_player_state(snap_031, 2))) == 0
			return _scenario_output("031_activation_prompt", {
				"ok": ok_031,
				"prompt_kind": str(prompt_031.get("kind", "")),
				"followup_prompt": str(prompt_031_second.get("kind", "")),
				"stacks_after": int(_player_state(snap_031, 1).get("artifacts", [])[0].get("stacks", -1)),
				"p2_total_dice": _player_dice_count(_player_state(snap_031, 2)),
			})
		"031_activation_missing_damage":
			_bootstrap_match({
				1: ["031", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_031_missing: Dictionary = gm.engine.game_state.players[1]
			var p2_031_missing: Dictionary = gm.engine.game_state.players[2]
			p1_031_missing.artifacts[0]["stacks"] = 4
			p1_031_missing.dice.meditation = [{"id": 3111, "val": 5}]
			p2_031_missing.life = 20
			p2_031_missing.dice.defense = [{"id": 3112, "val": 2}]
			p2_031_missing.dice.attack = []
			p2_031_missing.dice.meditation = []
			var start_031_missing: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "right", "consumed_dice_ids": [3111]},
			})
			var prompt_031_missing: Dictionary = _pending_prompt(start_031_missing.get("snapshot", {}))
			var resolve_031_missing: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "031_pick:2:defense:3112", "selection": []},
			})
			var snap_031_missing: Dictionary = resolve_031_missing.get("snapshot", {})
			return _scenario_output("031_activation_missing_damage", {
				"ok": str(prompt_031_missing.get("kind", "")) == "031_purge" \
					and int(_player_state(snap_031_missing, 1).get("artifacts", [])[0].get("stacks", -1)) == 3 \
					and int(_player_state(snap_031_missing, 2).get("life", -1)) == 14 \
					and int(_player_dice_count(_player_state(snap_031_missing, 2))) == 0,
				"prompt_kind": str(prompt_031_missing.get("kind", "")),
				"stacks_after": int(_player_state(snap_031_missing, 1).get("artifacts", [])[0].get("stacks", -1)),
				"p2_life": int(_player_state(snap_031_missing, 2).get("life", -1)),
				"p2_total_dice": _player_dice_count(_player_state(snap_031_missing, 2)),
			})
		"031_activation_invalid_choice":
			_bootstrap_match({
				1: ["031", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_031_invalid: Dictionary = gm.engine.game_state.players[1]
			var p2_031_invalid: Dictionary = gm.engine.game_state.players[2]
			p1_031_invalid.artifacts[0]["stacks"] = 3
			p1_031_invalid.dice.meditation = [{"id": 3121, "val": 5}]
			p2_031_invalid.dice.defense = [{"id": 3122, "val": 1}]
			p2_031_invalid.dice.attack = [{"id": 3123, "val": 4}]
			p2_031_invalid.dice.meditation = []
			var start_031_invalid: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "right", "consumed_dice_ids": [3121]},
			})
			var invalid_031: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "031_pick:2:attack:9999", "selection": []},
			})
			var snap_031_invalid: Dictionary = invalid_031.get("snapshot", {})
			return _scenario_output("031_activation_invalid_choice", {
				"ok": str(_pending_prompt(start_031_invalid.get("snapshot", {})).get("kind", "")) == "031_purge" \
					and str(_pending_prompt(snap_031_invalid).get("kind", "")) == "031_purge" \
					and int(_player_state(snap_031_invalid, 1).get("artifacts", [])[0].get("stacks", -1)) == 2 \
					and int(_player_dice_count(_player_state(snap_031_invalid, 2))) == 2,
				"prompt_kind": str(_pending_prompt(snap_031_invalid).get("kind", "")),
				"stacks_after": int(_player_state(snap_031_invalid, 1).get("artifacts", [])[0].get("stacks", -1)),
				"p2_total_dice": _player_dice_count(_player_state(snap_031_invalid, 2)),
			})
		"031_activation_wrong_target_player":
			_bootstrap_match({
				1: ["031", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_031_wrong_target: Dictionary = gm.engine.game_state.players[1]
			var p2_031_wrong_target: Dictionary = gm.engine.game_state.players[2]
			p1_031_wrong_target.artifacts[0]["stacks"] = 3
			p1_031_wrong_target.dice.meditation = [{"id": 3131, "val": 5}]
			p1_031_wrong_target.dice.defense = [{"id": 3132, "val": 2}]
			p1_031_wrong_target.dice.attack = []
			p2_031_wrong_target.dice.defense = []
			p2_031_wrong_target.dice.attack = [{"id": 3133, "val": 4}]
			p2_031_wrong_target.dice.meditation = []
			var start_031_wrong_target: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "right", "consumed_dice_ids": [3131]},
			})
			var invalid_031_wrong_target: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "031_pick:1:defense:3132", "selection": []},
			})
			var snap_031_wrong_target: Dictionary = invalid_031_wrong_target.get("snapshot", {})
			return _scenario_output("031_activation_wrong_target_player", {
				"ok": str(_pending_prompt(start_031_wrong_target.get("snapshot", {})).get("kind", "")) == "031_purge" \
					and str(_pending_prompt(snap_031_wrong_target).get("kind", "")) == "031_purge" \
					and int(_player_dice_count(_player_state(snap_031_wrong_target, 1))) == 1 \
					and int(_player_dice_count(_player_state(snap_031_wrong_target, 2))) == 1,
				"prompt_kind": str(_pending_prompt(snap_031_wrong_target).get("kind", "")),
				"p1_total_dice": _player_dice_count(_player_state(snap_031_wrong_target, 1)),
				"p2_total_dice": _player_dice_count(_player_state(snap_031_wrong_target, 2)),
			})
		"031_left_continuous":
			_bootstrap_match({
				1: ["031", "029", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_031_left: Dictionary = gm.engine.game_state.players[1]
			var p2_031_left: Dictionary = gm.engine.game_state.players[2]
			p1_031_left.artifacts[0]["state"] = "left"
			p1_031_left.artifacts[0]["stacks"] = 2
			p1_031_left.life = 20
			p1_031_left.dice.attack = [{"id": 3131, "val": 4}, {"id": 3132, "val": 5}]
			p1_031_left.dice.defense = []
			p1_031_left.dice.meditation = []
			p2_031_left.life = 20
			p2_031_left.dice.defense = [{"id": 3133, "val": 1}]
			p2_031_left.dice.attack = []
			p2_031_left.dice.meditation = []
			gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [3131]},
			})
			var blocked_031: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": 3133},
			})
			var snap_blocked_031: Dictionary = blocked_031.get("snapshot", {})
			gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [3132]},
			})
			var hit_031: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var snap_hit_031: Dictionary = hit_031.get("snapshot", {})
			return _scenario_output("031_left_continuous", {
				"ok": int(_player_state(snap_blocked_031, 1).get("artifacts", [])[0].get("stacks", -1)) == 3 \
					and int(_player_state(snap_blocked_031, 1).get("life", -1)) == 20 \
					and int(_player_state(snap_hit_031, 1).get("artifacts", [])[0].get("stacks", -1)) == 4 \
					and int(_player_state(snap_hit_031, 1).get("life", -1)) == 16 \
					and int(_player_state(snap_hit_031, 2).get("life", -1)) == 15,
				"blocked_stacks": int(_player_state(snap_blocked_031, 1).get("artifacts", [])[0].get("stacks", -1)),
				"blocked_life": int(_player_state(snap_blocked_031, 1).get("life", -1)),
				"hit_stacks": int(_player_state(snap_hit_031, 1).get("artifacts", [])[0].get("stacks", -1)),
				"p1_life_after_hit": int(_player_state(snap_hit_031, 1).get("life", -1)),
				"p2_life_after_hit": int(_player_state(snap_hit_031, 2).get("life", -1)),
			})
		"035_left_discard_prompt":
			_bootstrap_match({
				1: ["001", "035", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_035_left: Dictionary = gm.engine.game_state.players[1]
			p1_035_left.artifacts[1]["state"] = "left"
			p1_035_left.dice.defense = [{"id": 3501, "val": 2}]
			p1_035_left.dice.attack = [{"id": 3502, "val": 5}]
			p1_035_left.dice.meditation = []
			var start_035_left: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var prompt_035_left: Dictionary = _pending_prompt(start_035_left.get("snapshot", {}))
			var first_035_left: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "035_burn:1:defense:3501", "selection": []},
			})
			var prompt_035_left_second: Dictionary = _pending_prompt(first_035_left.get("snapshot", {}))
			var resolve_035_left: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "035_burn:1:attack:3502", "selection": []},
			})
			var snap_035_left: Dictionary = resolve_035_left.get("snapshot", {})
			var ok_035_left: bool = str(prompt_035_left.get("kind", "")) == "035_burn" \
				and str(prompt_035_left_second.get("kind", "")) == "035_burn" \
				and int(_player_dice_count(_player_state(snap_035_left, 1))) == 0 \
				and int(snap_035_left.get("phase", -1)) == gm.GamePhase.MAIN
			return _scenario_output("035_left_discard_prompt", {
				"ok": ok_035_left,
				"prompt_kind": str(prompt_035_left.get("kind", "")),
				"followup_prompt": str(prompt_035_left_second.get("kind", "")),
				"p1_total_dice": _player_dice_count(_player_state(snap_035_left, 1)),
				"phase_after_prompt": int(snap_035_left.get("phase", -1)),
			})
		"035_left_invalid_choice":
			_bootstrap_match({
				1: ["001", "035", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_035_left_invalid: Dictionary = gm.engine.game_state.players[1]
			p1_035_left_invalid.artifacts[1]["state"] = "left"
			p1_035_left_invalid.dice.defense = [{"id": 3511, "val": 2}]
			p1_035_left_invalid.dice.attack = [{"id": 3512, "val": 5}]
			p1_035_left_invalid.dice.meditation = []
			var start_035_left_invalid: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var invalid_035_left: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "bad", "selection": []},
			})
			var snap_035_left_invalid: Dictionary = invalid_035_left.get("snapshot", {})
			return _scenario_output("035_left_invalid_choice", {
				"ok": str(_pending_prompt(start_035_left_invalid.get("snapshot", {})).get("kind", "")) == "035_burn" \
					and str(_pending_prompt(snap_035_left_invalid).get("kind", "")) == "035_burn" \
					and int(_player_dice_count(_player_state(snap_035_left_invalid, 1))) == 2,
				"prompt_kind": str(_pending_prompt(snap_035_left_invalid).get("kind", "")),
				"p1_total_dice": _player_dice_count(_player_state(snap_035_left_invalid, 1)),
			})
		"035_left_continuous":
			_bootstrap_match({
				1: ["001", "035", "003"],
				2: ["004", "005", "006"],
			})
			var p1_035_continuous: Dictionary = gm.engine.game_state.players[1]
			p1_035_continuous.artifacts[1]["state"] = "left"
			var speed_035: int = gm.engine.get_effective_speed(1)
			var will_035: int = gm.engine.get_effective_will(1)
			return _scenario_output("035_left_continuous", {
				"ok": speed_035 == 7 and will_035 == 9,
				"speed": speed_035,
				"will": will_035,
			})
		"A02_supply_prompt":
			_bootstrap_match({
				1: ["A02", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.SUPPLY
			gm.engine.active_player_id = 1
			var p1_A02: Dictionary = gm.engine.game_state.players[1]
			var p2_A02: Dictionary = gm.engine.game_state.players[2]
			p1_A02.artifacts[0]["state"] = "right"
			p1_A02.dice.defense = []
			p1_A02.dice.attack = []
			p1_A02.dice.meditation = []
			var will_A02 := int(gm.engine.get_effective_will(1))
			for i in range(max(will_A02 - 2, 0)):
				p1_A02.dice.defense.append({"id": 4200 + i, "val": (i % 6) + 1})
			p2_A02.dice.defense = [{"id": 4201, "val": 4}]
			p2_A02.dice.attack = []
			p2_A02.dice.meditation = []
			var pre_draw_count_A02 := _player_dice_count(_player_state(gm.engine.get_snapshot(), 1))
			gm.engine._handle_supply_phase()
			var supply_snap_A02: Dictionary = gm.engine.get_snapshot()
			var prompt_A02: Dictionary = _pending_prompt(supply_snap_A02)
			var resolve_A02: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "A02_defense:4201", "selection": []},
			})
			var snap_A02: Dictionary = resolve_A02.get("snapshot", {})
			var draw_count_A02 := _player_dice_count(_player_state(supply_snap_A02, 1)) - pre_draw_count_A02
			var ok_A02: bool = str(prompt_A02.get("kind", "")) == "A02_supply" \
				and int(draw_count_A02) == 2 \
				and int(_player_state(snap_A02, 2).get("dice", {}).get("defense", []).size()) == 0 \
				and int(_player_state(snap_A02, 2).get("life", -1)) == 48
			return _scenario_output("A02_supply_prompt", {
				"ok": ok_A02,
				"prompt_kind": str(prompt_A02.get("kind", "")),
				"draw_count": draw_count_A02,
				"p2_defense": _player_state(snap_A02, 2).get("dice", {}).get("defense", []),
				"p2_life_after": int(_player_state(snap_A02, 2).get("life", -1)),
			})
		"016_sacrifice_choice":
			_bootstrap_match({
				1: ["016", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_016: Dictionary = gm.engine.game_state.players[1]
			p1_016.artifacts[0]["state"] = "right"
			var start_016: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 1, "consumed_dice_ids": []},
			})
			var prompt_016: Dictionary = _pending_prompt(start_016.get("snapshot", {}))
			var resolved_016: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "gain_power", "selection": []},
			})
			var snap_016: Dictionary = resolved_016.get("snapshot", {})
			return _scenario_output("016_sacrifice_choice", {
				"prompt_kind": str(prompt_016.get("kind", "")),
				"life_after_cost": int(_player_state(snap_016, 1).get("life", -1)),
				"damage_buff": int(_player_state(snap_016, 1).get("016_dmg_buff", 0)),
			})
		"025_any_zone_attack":
			_bootstrap_match({
				1: ["025", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_025: Dictionary = gm.engine.game_state.players[1]
			var p2_025: Dictionary = gm.engine.game_state.players[2]
			p1_025.artifacts[0]["state"] = "left"
			p1_025.dice.defense = [{"id": 1025, "val": 2}]
			p1_025.dice.attack = []
			p1_025.dice.meditation = []
			p2_025.dice.defense = [{"id": 2025, "val": 4}]
			p2_025.dice.attack = []
			p2_025.dice.meditation = []
			var attack_025: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [1025]},
			})
			var snap_025: Dictionary = attack_025.get("snapshot", {})
			return _scenario_output("025_any_zone_attack", {
				"pending_attacks": snap_025.get("pending_attacks", []),
				"p1_defense": _player_state(snap_025, 1).get("dice", {}).get("defense", []),
			})
		"035_zone_reroll":
			_bootstrap_match({
				1: ["001", "035", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_035: Dictionary = gm.engine.game_state.players[1]
			var p2_035: Dictionary = gm.engine.game_state.players[2]
			p1_035.artifacts[1]["state"] = "right"
			p1_035.dice.meditation = [{"id": 1035, "val": 5}, {"id": 1036, "val": 5}]
			p2_035.dice.defense = [{"id": 2035, "val": 1}, {"id": 2036, "val": 6}]
			var start_035: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [1035, 1036]},
			})
			var confirmed_035: Dictionary = _confirm_effect_prompts(start_035)
			var prompt_035: Dictionary = _pending_prompt(confirmed_035.get("snapshot", {}))
			var resolved_035: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "035_zone:2:defense", "selection": []},
			})
			var snap_035: Dictionary = resolved_035.get("snapshot", {})
			return _scenario_output("035_zone_reroll", {
				"prompt_kind": str(prompt_035.get("kind", "")),
				"p2_life_after": int(_player_state(snap_035, 2).get("life", -1)),
				"rerolled_ids": _player_state(snap_035, 2).get("_last_rerolled_dice", []),
				"p2_dice": _player_state(snap_035, 2).get("dice", {}),
			})
		"035_zone_invalid_choice":
			_bootstrap_match({
				1: ["001", "035", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_035_invalid_zone: Dictionary = gm.engine.game_state.players[1]
			var p2_035_invalid_zone: Dictionary = gm.engine.game_state.players[2]
			p1_035_invalid_zone.artifacts[1]["state"] = "right"
			p1_035_invalid_zone.dice.meditation = [{"id": 1045, "val": 5}, {"id": 1046, "val": 5}]
			p2_035_invalid_zone.life = 20
			p2_035_invalid_zone.dice.defense = [{"id": 2045, "val": 1}]
			var start_035_invalid_zone: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [1045, 1046]},
			})
			var confirmed_035_invalid_zone: Dictionary = _confirm_effect_prompts(start_035_invalid_zone)
			var invalid_035_zone: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "bad", "selection": []},
			})
			var snap_035_invalid_zone: Dictionary = invalid_035_zone.get("snapshot", {})
			return _scenario_output("035_zone_invalid_choice", {
				"ok": str(_pending_prompt(confirmed_035_invalid_zone.get("snapshot", {})).get("kind", "")) == "035_zone_reroll" \
					and str(_pending_prompt(snap_035_invalid_zone).get("kind", "")) == "035_zone_reroll" \
					and int(_player_state(snap_035_invalid_zone, 2).get("life", -1)) == 15,
				"prompt_kind": str(_pending_prompt(snap_035_invalid_zone).get("kind", "")),
				"p2_life_after_invalid": int(_player_state(snap_035_invalid_zone, 2).get("life", -1)),
			})
		"036_charge_choice":
			_bootstrap_match({
				1: ["001", "029", "036"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_036: Dictionary = gm.engine.game_state.players[1]
			var p2_036: Dictionary = gm.engine.game_state.players[2]
			p1_036.artifacts[2]["charge"] = 3
			p1_036.artifacts[2]["active"] = false
			p1_036.dice.meditation = [{"id": 1037, "val": 5}]
			p2_036.dice.attack = [{"id": 2037, "val": 4}]
			var start_036: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [1037]},
			})
			var prompt_036: Dictionary = _pending_prompt(start_036.get("snapshot", {}))
			var resolved_036: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "036_charge:2:attack:2037", "selection": []},
			})
			var snap_036: Dictionary = resolved_036.get("snapshot", {})
			var p2_attack_036: Array = _player_state(snap_036, 2).get("dice", {}).get("attack", [])
			return _scenario_output("036_charge_choice", {
				"ok": str(prompt_036.get("kind", "")) == "036_charge_choice" and p2_attack_036.is_empty() and int(_player_state(snap_036, 2).get("life", -1)) == 53,
				"prompt_kind": str(prompt_036.get("kind", "")),
				"p2_attack": p2_attack_036,
				"p2_life_after": int(_player_state(snap_036, 2).get("life", -1)),
			})
		"036_charge_invalid_choice":
			_bootstrap_match({
				1: ["001", "029", "036"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_036_invalid_charge: Dictionary = gm.engine.game_state.players[1]
			var p2_036_invalid_charge: Dictionary = gm.engine.game_state.players[2]
			p1_036_invalid_charge.artifacts[2]["charge"] = 3
			p1_036_invalid_charge.artifacts[2]["active"] = false
			p1_036_invalid_charge.dice.meditation = [{"id": 1038, "val": 5}]
			p2_036_invalid_charge.dice.attack = [{"id": 2038, "val": 4}]
			var start_036_invalid_charge: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [1038]},
			})
			var invalid_036_charge: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "bad", "selection": []},
			})
			var snap_036_invalid_charge: Dictionary = invalid_036_charge.get("snapshot", {})
			return _scenario_output("036_charge_invalid_choice", {
				"ok": str(_pending_prompt(start_036_invalid_charge.get("snapshot", {})).get("kind", "")) == "036_charge_choice" \
					and str(_pending_prompt(snap_036_invalid_charge).get("kind", "")) == "036_charge_choice" \
					and int(_player_state(snap_036_invalid_charge, 2).get("life", -1)) == 50 \
					and int(_player_state(snap_036_invalid_charge, 2).get("dice", {}).get("attack", []).size()) == 1,
				"prompt_kind": str(_pending_prompt(snap_036_invalid_charge).get("kind", "")),
				"p2_life_after_invalid": int(_player_state(snap_036_invalid_charge, 2).get("life", -1)),
				"p2_attack_count": int(_player_state(snap_036_invalid_charge, 2).get("dice", {}).get("attack", []).size()),
			})
		"020_cancel_attacker_choice":
			_bootstrap_match({
				1: ["004", "005", "006"],
				2: ["001", "020", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p2_020: Dictionary = gm.engine.game_state.players[2]
			p2_020.artifacts[1]["state"] = "left"
			p2_020.artifacts[1]["stacks"] = 1
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 5,
				"unblockable": false,
				"die_val": 5,
				"defense_zone": "defense",
			}]
			var start_020: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var prompt_020: Dictionary = _pending_prompt(start_020.get("snapshot", {}))
			var resolved_020: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "cancel", "selection": []},
			})
			var snap_020: Dictionary = resolved_020.get("snapshot", {})
			return _scenario_output("020_cancel_attacker_choice", {
				"prompt_player": int(prompt_020.get("player_id", prompt_020.get("player", 0))),
				"p2_life_after": int(_player_state(snap_020, 2).get("life", -1)),
				"stacks_after": int(_player_state(snap_020, 2).get("artifacts", [])[1].get("stacks", -1)),
			})
		"A04_cancel_owner_choice":
			_bootstrap_match({
				1: ["004", "005", "006"],
				2: ["001", "A04", "003"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p2_a04: Dictionary = gm.engine.game_state.players[2]
			p2_a04.artifacts[1]["state"] = "left"
			p2_a04.artifacts[1]["stacks"] = 2
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 5,
				"unblockable": false,
				"die_val": 5,
				"defense_zone": "defense",
			}]
			var start_a04: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var prompt_a04: Dictionary = _pending_prompt(start_a04.get("snapshot", {}))
			var resolved_a04: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "cancel", "selection": []},
			})
			var snap_a04: Dictionary = resolved_a04.get("snapshot", {})
			return _scenario_output("A04_cancel_owner_choice", {
				"prompt_player": int(prompt_a04.get("player_id", prompt_a04.get("player", 0))),
				"p2_life_after": int(_player_state(snap_a04, 2).get("life", -1)),
				"stacks_after": int(_player_state(snap_a04, 2).get("artifacts", [])[1].get("stacks", -1)),
			})
		"timing_guard_cross_player":
			var guard_payload := {}
			var guard_ok := true

			_bootstrap_match({
				1: ["004", "029", "003"],
				2: ["001", "005", "006"],
			})
			var p1_guard_004: Dictionary = gm.engine.game_state.players[1]
			p1_guard_004.artifacts[0]["state"] = "right"
			p1_guard_004.dice.attack = [{"id": 4001, "val": 3}]
			p1_guard_004.dice.meditation = [{"id": 4002, "val": 5}]
			gm.engine._dispatch_timing("attack_blocked", {
				"player_id": 2,
				"opponent_id": 1,
				"attack": {"attacker": 2, "die_id": 9401, "die_val": 4, "is_virtual": false},
				"base_damage": 4,
				"defense_zone": "defense",
			})
			guard_payload["004_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			_bootstrap_match({
				1: ["025", "029", "003"],
				2: ["004", "005", "006"],
			})
			var p1_guard_025: Dictionary = gm.engine.game_state.players[1]
			var p2_guard_025: Dictionary = gm.engine.game_state.players[2]
			p1_guard_025.artifacts[0]["state"] = "right"
			p2_guard_025.dice.attack = [{"id": 2501, "val": 1}]
			gm.engine._dispatch_timing("attack_blocked", {
				"player_id": 2,
				"opponent_id": 1,
				"attack": {"attacker": 2, "die_id": 9501, "die_val": 5, "is_virtual": false},
				"base_damage": 5,
				"defense_zone": "defense",
			})
			guard_payload["025_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			_bootstrap_match({
				1: ["010", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.game_state.players[1].artifacts[0]["state"] = "right"
			gm.engine._dispatch_timing("supply_after", {
				"player_id": 2,
				"opponent_id": 1,
				"draw_count": 2,
			})
			guard_payload["010_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			_bootstrap_match({
				1: ["A02", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.game_state.players[1].artifacts[0]["state"] = "right"
			gm.engine.game_state.players[2].dice.defense = [{"id": 4201, "val": 4}]
			gm.engine._dispatch_timing("supply_after", {
				"player_id": 2,
				"opponent_id": 1,
				"draw_count": 2,
			})
			guard_payload["A02_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			_bootstrap_match({
				1: ["011", "029", "003"],
				2: ["004", "005", "006"],
			})
			var p1_guard_011: Dictionary = gm.engine.game_state.players[1]
			p1_guard_011.artifacts[0]["state"] = "left"
			p1_guard_011.dice.meditation = [{"id": 1101, "val": 3}]
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 5,
				"unblockable": false,
				"die_val": 5,
				"die_id": 1102,
				"defense_zone": "defense",
			}]
			gm.engine._dispatch_timing("attack_created", {
				"player_id": 1,
				"opponent_id": 2,
				"attack_index": 0,
				"attack": gm.engine.game_state.pending_attacks[0].duplicate(true),
			})
			guard_payload["011_left_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			_bootstrap_match({
				1: ["001", "017", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.game_state.players[1].artifacts[1]["state"] = "left"
			gm.engine.game_state.players[2].dice.attack = [{"id": 1701, "val": 2}]
			gm.engine._dispatch_timing("reroll_end", {
				"player_id": 1,
				"opponent_id": 2,
			})
			guard_payload["017_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			_bootstrap_match({
				1: ["001", "026", "003"],
				2: ["004", "005", "006"],
			})
			var p1_guard_026_left: Dictionary = gm.engine.game_state.players[1]
			p1_guard_026_left.artifacts[1]["state"] = "left"
			p1_guard_026_left.dice.attack = [{"id": 2601, "val": 3}]
			gm.engine._dispatch_timing("reroll_end", {
				"player_id": 2,
				"opponent_id": 1,
			})
			guard_payload["026_left_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			_bootstrap_match({
				1: ["001", "026", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.game_state.players[1].artifacts[1]["state"] = "right"
			gm.engine._dispatch_timing("skill_cost_paid", {
				"player_id": 2,
				"opponent_id": 1,
				"consumed_count": 1,
			})
			guard_payload["026_right_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			_bootstrap_match({
				1: ["001", "032", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.game_state.players[1].artifacts[1]["state"] = "left"
			gm.engine._dispatch_timing("main_phase_end", {
				"player_id": 2,
				"opponent_id": 1,
			})
			guard_payload["032_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			_bootstrap_match({
				1: ["001", "035", "003"],
				2: ["004", "005", "006"],
			})
			var p1_guard_035: Dictionary = gm.engine.game_state.players[1]
			p1_guard_035.artifacts[1]["state"] = "left"
			p1_guard_035.dice.defense = [{"id": 3501, "val": 2}]
			p1_guard_035.dice.attack = [{"id": 3502, "val": 5}]
			gm.engine._dispatch_timing("main_phase_start", {
				"player_id": 2,
				"opponent_id": 1,
			})
			guard_payload["035_prompt"] = str(_pending_prompt(gm.engine.get_snapshot()).get("kind", ""))

			for key_guard in guard_payload.keys():
				if str(guard_payload.get(key_guard, "")) != "":
					guard_ok = false
					break
			guard_payload["ok"] = guard_ok
			return _scenario_output("timing_guard_cross_player", guard_payload)
		"010_trigger_confirmation":
			_bootstrap_match({
				1: ["010", "002", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.SUPPLY
			gm.engine.active_player_id = 1
			var p1_010_trigger: Dictionary = gm.engine.game_state.players[1]
			var p2_010_trigger: Dictionary = gm.engine.game_state.players[2]
			p1_010_trigger.artifacts[0]["state"] = "right"
			p1_010_trigger.life = 40
			p2_010_trigger.life = 50
			p1_010_trigger.dice.defense = [{"id": 1001, "val": 1}, {"id": 1002, "val": 2}]
			p1_010_trigger.dice.attack = [{"id": 1003, "val": 3}, {"id": 1004, "val": 4}]
			p1_010_trigger.dice.meditation = [{"id": 1005, "val": 5}]
			gm.engine._handle_supply_phase()
			var snap_010_before: Dictionary = gm.engine.get_snapshot()
			var prompt_010_trigger: Dictionary = _pending_prompt(snap_010_before)
			var resolved_010_trigger: Dictionary = _confirm_effect_prompts({"snapshot": snap_010_before})
			var snap_010_trigger: Dictionary = resolved_010_trigger.get("snapshot", {})
			return _scenario_output("010_trigger_confirmation", {
				"prompt_kind": str(prompt_010_trigger.get("kind", "")),
				"prompt_player": int(prompt_010_trigger.get("player_id", prompt_010_trigger.get("player", 0))),
				"p1_life_after": int(_player_state(snap_010_trigger, 1).get("life", -1)),
				"p2_life_after": int(_player_state(snap_010_trigger, 2).get("life", -1)),
			})
		"011_trigger_confirmation":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "011", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_011_trigger: Dictionary = gm.engine.game_state.players[1]
			var p2_011_trigger: Dictionary = gm.engine.game_state.players[2]
			p1_011_trigger.dice.attack = [{"id": 1101, "val": 6}]
			p1_011_trigger.dice.defense = []
			p1_011_trigger.dice.meditation = []
			p2_011_trigger.artifacts[1]["state"] = "left"
			p2_011_trigger.dice.defense = []
			p2_011_trigger.dice.attack = []
			p2_011_trigger.dice.meditation = [{"id": 2101, "val": 3}]
			var start_011_trigger: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [1101]},
			})
			var prompt_011_trigger: Dictionary = _pending_prompt(start_011_trigger.get("snapshot", {}))
			var confirmed_011_trigger: Dictionary = _confirm_effect_prompts(start_011_trigger)
			var cost_prompt_011_trigger: Dictionary = _pending_prompt(confirmed_011_trigger.get("snapshot", {}))
			var resolved_011_trigger: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "effect_cost:meditation:2101", "selection": []},
			})
			var snap_011_trigger: Dictionary = resolved_011_trigger.get("snapshot", {})
			var pending_011: Array = snap_011_trigger.get("pending_attacks", [])
			return _scenario_output("011_trigger_confirmation", {
				"prompt_kind": str(prompt_011_trigger.get("kind", "")),
				"cost_prompt_kind": str(cost_prompt_011_trigger.get("kind", "")),
				"prompt_player": int(prompt_011_trigger.get("player_id", prompt_011_trigger.get("player", 0))),
				"pending_attack": pending_011[0] if not pending_011.is_empty() else {},
				"p2_meditation_left": _player_state(snap_011_trigger, 2).get("dice", {}).get("meditation", []),
			})
		"019_trigger_confirmation":
			_bootstrap_match({
				1: ["019", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_019_trigger: Dictionary = gm.engine.game_state.players[1]
			var p2_019_trigger: Dictionary = gm.engine.game_state.players[2]
			p1_019_trigger.artifacts[0]["state"] = "left"
			p1_019_trigger.dice.attack = [{"id": 1901, "val": 4}]
			p1_019_trigger.dice.defense = []
			p1_019_trigger.dice.meditation = []
			p2_019_trigger.dice.defense = []
			p2_019_trigger.dice.attack = []
			p2_019_trigger.dice.meditation = []
			var start_019_trigger: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [1901]},
			})
			var resolve_019_trigger: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var prompt_019_trigger: Dictionary = _pending_prompt(resolve_019_trigger.get("snapshot", {}))
			var confirmed_019_trigger: Dictionary = _confirm_effect_prompts(resolve_019_trigger)
			var snap_019_trigger: Dictionary = confirmed_019_trigger.get("snapshot", {})
			return _scenario_output("019_trigger_confirmation", {
				"attack_prompt_kind": str(_pending_prompt(start_019_trigger.get("snapshot", {})).get("kind", "")),
				"prompt_kind": str(prompt_019_trigger.get("kind", "")),
				"free_dust_rise": int(_player_state(snap_019_trigger, 1).get("free_dust_rise", -1)),
				"used_flag": int(_player_state(snap_019_trigger, 1).get("019_used", -1)),
			})
		"022_trigger_choice":
			_bootstrap_match({
				1: ["022", "002", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_022_trigger: Dictionary = gm.engine.game_state.players[1]
			var p2_022_trigger: Dictionary = gm.engine.game_state.players[2]
			p1_022_trigger.artifacts[0]["state"] = "right"
			p1_022_trigger.artifacts[0]["stacks"] = 2
			p1_022_trigger.dice.attack = [{"id": 2201, "val": 4}]
			p1_022_trigger.dice.defense = []
			p1_022_trigger.dice.meditation = []
			p2_022_trigger.dice.defense = [{"id": 2202, "val": 2}]
			var start_022_trigger: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [2201]},
			})
			var prompt_022_confirm: Dictionary = _pending_prompt(start_022_trigger.get("snapshot", {}))
			var confirmed_022_trigger: Dictionary = _confirm_effect_prompts(start_022_trigger)
			var prompt_022_choice: Dictionary = _pending_prompt(confirmed_022_trigger.get("snapshot", {}))
			var resolved_022_trigger: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "precise", "selection": []},
			})
			var snap_022_trigger: Dictionary = resolved_022_trigger.get("snapshot", {})
			var pending_022: Array = snap_022_trigger.get("pending_attacks", [])
			return _scenario_output("022_trigger_choice", {
				"confirm_prompt": str(prompt_022_confirm.get("kind", "")),
				"choice_prompt": str(prompt_022_choice.get("kind", "")),
				"pending_attack": pending_022[0] if not pending_022.is_empty() else {},
				"stacks_after": int(_player_state(snap_022_trigger, 1).get("artifacts", [])[0].get("stacks", -1)),
			})
		"034_cancel_attack":
			_bootstrap_match({
				1: ["034", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 2
			var p1_034_attack: Dictionary = gm.engine.game_state.players[1]
			var p2_034_attack: Dictionary = gm.engine.game_state.players[2]
			p1_034_attack.artifacts[0]["state"] = "right"
			p1_034_attack["034_store"] = [4, 6]
			gm.engine._sync_034_store_to_artifact(1)
			p2_034_attack.dice.attack = [{"id": 3401, "val": 4}]
			p2_034_attack.dice.defense = []
			p2_034_attack.dice.meditation = []
			var start_034_attack: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 2,
				"payload": {"attack_dice_ids": [3401]},
			})
			var prompt_034_attack: Dictionary = _pending_prompt(start_034_attack.get("snapshot", {}))
			var resolved_034_attack: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "034_cancel_store:0", "selection": []},
			})
			var snap_034_attack: Dictionary = resolved_034_attack.get("snapshot", {})
			var ok_034_attack: bool = str(prompt_034_attack.get("kind", "")) == "034_cancel_choice" \
				and int(snap_034_attack.get("pending_attacks", []).size()) == 0 \
				and _player_state(snap_034_attack, 1).get("034_store", []) == [6] \
				and _player_state(snap_034_attack, 2).get("dice", {}).get("attack", []) == []
			return _scenario_output("034_cancel_attack", {
				"ok": ok_034_attack,
				"prompt_kind": str(prompt_034_attack.get("kind", "")),
				"pending_attacks": snap_034_attack.get("pending_attacks", []),
				"p1_store_after": _player_state(snap_034_attack, 1).get("034_store", []),
				"p2_attack_after": _player_state(snap_034_attack, 2).get("dice", {}).get("attack", []),
			})
		"034_cancel_defense":
			_bootstrap_match({
				1: ["034", "029", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_034_defense: Dictionary = gm.engine.game_state.players[1]
			var p2_034_defense: Dictionary = gm.engine.game_state.players[2]
			p1_034_defense.artifacts[0]["state"] = "right"
			p1_034_defense["034_store"] = [2, 6]
			gm.engine._sync_034_store_to_artifact(1)
			p1_034_defense.dice.attack = [{"id": 3411, "val": 4}]
			p1_034_defense.dice.defense = []
			p1_034_defense.dice.meditation = []
			p2_034_defense.dice.defense = [{"id": 3412, "val": 2}]
			p2_034_defense.dice.attack = []
			p2_034_defense.dice.meditation = []
			gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [3411]},
			})
			var defend_034: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": 3412},
			})
			var prompt_034_defense: Dictionary = _pending_prompt(defend_034.get("snapshot", {}))
			var resolved_034_defense: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "034_cancel_store:0", "selection": []},
			})
			var snap_034_defense: Dictionary = resolved_034_defense.get("snapshot", {})
			var ok_034_defense: bool = str(prompt_034_defense.get("kind", "")) == "034_cancel_choice" \
				and int(snap_034_defense.get("pending_attacks", []).size()) == 0 \
				and _player_state(snap_034_defense, 1).get("034_store", []) == [6] \
				and _player_state(snap_034_defense, 2).get("dice", {}).get("defense", []) == [] \
				and int(_player_state(snap_034_defense, 2).get("life", -1)) == 46
			return _scenario_output("034_cancel_defense", {
				"ok": ok_034_defense,
				"prompt_kind": str(prompt_034_defense.get("kind", "")),
				"p1_store_after": _player_state(snap_034_defense, 1).get("034_store", []),
				"p2_defense_after": _player_state(snap_034_defense, 2).get("dice", {}).get("defense", []),
				"p2_life_after": int(_player_state(snap_034_defense, 2).get("life", -1)),
			})
		"034_store_startup_cost":
			_bootstrap_match({
				1: ["034", "005", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_034_store_startup: Dictionary = gm.engine.game_state.players[1]
			p1_034_store_startup.artifacts[0]["state"] = "left"
			p1_034_store_startup.artifacts[1]["state"] = "right"
			p1_034_store_startup["034_store"] = [2, 6]
			gm.engine._sync_034_store_to_artifact(1)
			p1_034_store_startup.dice.attack = []
			p1_034_store_startup.dice.defense = []
			p1_034_store_startup.dice.meditation = []
			var start_034_store_startup: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": []},
			})
			var prompt_034_store_startup: Dictionary = _pending_prompt(start_034_store_startup.get("snapshot", {}))
			var first_034_store_startup: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost_store:0", "selection": []},
			})
			var followup_034_store_startup: Dictionary = _pending_prompt(first_034_store_startup.get("snapshot", {}))
			var resolve_034_store_startup: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost_store:1", "selection": []},
			})
			var confirm_prompt_034_store_startup: Dictionary = _pending_prompt(resolve_034_store_startup.get("snapshot", {}))
			var confirmed_034_store_startup: Dictionary = _confirm_effect_prompts(resolve_034_store_startup)
			var snap_034_store_startup: Dictionary = confirmed_034_store_startup.get("snapshot", {})
			var p1_after_034_store_startup: Dictionary = _player_state(snap_034_store_startup, 1)
			return _scenario_output("034_store_startup_cost", {
				"ok": str(prompt_034_store_startup.get("kind", "")) == "startup_cost_selection" \
					and str(followup_034_store_startup.get("kind", "")) == "startup_cost_selection" \
					and str(confirm_prompt_034_store_startup.get("kind", "")) == "effect_confirmation" \
					and _pending_prompt(snap_034_store_startup).is_empty() \
					and p1_after_034_store_startup.get("034_store", []) == [] \
					and int(p1_after_034_store_startup.get("dice", {}).get("defense", []).size()) == 2 \
					and int(p1_after_034_store_startup.get("dice", {}).get("meditation", []).size()) == 1,
				"prompt_kind": str(prompt_034_store_startup.get("kind", "")),
				"followup_prompt": str(followup_034_store_startup.get("kind", "")),
				"confirm_prompt": str(confirm_prompt_034_store_startup.get("kind", "")),
				"p1_store_after": p1_after_034_store_startup.get("034_store", []),
				"p1_defense": p1_after_034_store_startup.get("dice", {}).get("defense", []),
				"p1_meditation": p1_after_034_store_startup.get("dice", {}).get("meditation", []),
			})
		"034_store_attack_use":
			_bootstrap_match({
				1: ["034", "005", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_034_store_attack: Dictionary = gm.engine.game_state.players[1]
			p1_034_store_attack.artifacts[0]["state"] = "left"
			p1_034_store_attack["034_store"] = [2]
			gm.engine._sync_034_store_to_artifact(1)
			p1_034_store_attack.dice.attack = []
			p1_034_store_attack.dice.defense = []
			p1_034_store_attack.dice.meditation = []
			var start_034_store_attack: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": []},
			})
			var prompt_034_store_attack: Dictionary = _pending_prompt(start_034_store_attack.get("snapshot", {}))
			var choose_034_store_attack: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "attack_use_store:0", "selection": []},
			})
			var finish_prompt_034_store_attack: Dictionary = _pending_prompt(choose_034_store_attack.get("snapshot", {}))
			var resolve_034_store_attack: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "attack_use_finish", "selection": []},
			})
			var snap_034_store_attack: Dictionary = resolve_034_store_attack.get("snapshot", {})
			var pending_034_store_attack: Array = snap_034_store_attack.get("pending_attacks", [])
			return _scenario_output("034_store_attack_use", {
				"ok": str(prompt_034_store_attack.get("kind", "")) == "attack_use_selection" \
					and str(finish_prompt_034_store_attack.get("kind", "")) == "attack_use_selection" \
					and _player_state(snap_034_store_attack, 1).get("034_store", []) == [] \
					and pending_034_store_attack.size() == 1 \
					and int(pending_034_store_attack[0].get("die_val", -1)) == 2,
				"prompt_kind": str(prompt_034_store_attack.get("kind", "")),
				"finish_prompt": str(finish_prompt_034_store_attack.get("kind", "")),
				"p1_store_after": _player_state(snap_034_store_attack, 1).get("034_store", []),
				"pending_attack": pending_034_store_attack[0] if not pending_034_store_attack.is_empty() else {},
			})
		"034_store_defense_use":
			_bootstrap_match({
				1: ["001", "005", "003"],
				2: ["034", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_034_store_defense: Dictionary = gm.engine.game_state.players[1]
			var p2_034_store_defense: Dictionary = gm.engine.game_state.players[2]
			p2_034_store_defense.artifacts[0]["state"] = "left"
			p2_034_store_defense["034_store"] = [3]
			gm.engine._sync_034_store_to_artifact(2)
			p1_034_store_defense.dice.attack = [{"id": 3431, "val": 4}]
			p1_034_store_defense.dice.defense = []
			p1_034_store_defense.dice.meditation = []
			p2_034_store_defense.dice.attack = []
			p2_034_store_defense.dice.defense = []
			p2_034_store_defense.dice.meditation = []
			gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": [3431]},
			})
			var defend_034_store_defense: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var prompt_034_store_defense: Dictionary = _pending_prompt(defend_034_store_defense.get("snapshot", {}))
			var resolve_034_store_defense: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "defense_use_store:0", "selection": []},
			})
			var snap_034_store_defense: Dictionary = resolve_034_store_defense.get("snapshot", {})
			return _scenario_output("034_store_defense_use", {
				"ok": str(prompt_034_store_defense.get("kind", "")) == "defense_use_selection" \
					and snap_034_store_defense.get("pending_attacks", []).is_empty() \
					and int(_player_state(snap_034_store_defense, 2).get("life", -1)) == 50 \
					and _player_state(snap_034_store_defense, 2).get("034_store", []) == [],
				"prompt_kind": str(prompt_034_store_defense.get("kind", "")),
				"p2_store_after": _player_state(snap_034_store_defense, 2).get("034_store", []),
				"pending_attacks_after": snap_034_store_defense.get("pending_attacks", []),
				"p2_life_after": int(_player_state(snap_034_store_defense, 2).get("life", -1)),
			})
		"034_store_effect_cost":
			_bootstrap_match({
				1: ["034", "011", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 2
			var p1_034_store_effect: Dictionary = gm.engine.game_state.players[1]
			var p2_034_store_effect: Dictionary = gm.engine.game_state.players[2]
			p1_034_store_effect.artifacts[0]["state"] = "left"
			p1_034_store_effect.artifacts[1]["state"] = "left"
			p1_034_store_effect["034_store"] = [3]
			gm.engine._sync_034_store_to_artifact(1)
			p1_034_store_effect.dice.defense = []
			p1_034_store_effect.dice.attack = []
			p1_034_store_effect.dice.meditation = []
			p2_034_store_effect.dice.attack = [{"id": 3441, "val": 6}]
			p2_034_store_effect.dice.defense = []
			p2_034_store_effect.dice.meditation = []
			var start_034_store_effect: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 2,
				"payload": {"attack_dice_ids": [3441]},
			})
			var confirm_prompt_034_store_effect: Dictionary = _pending_prompt(start_034_store_effect.get("snapshot", {}))
			var confirmed_034_store_effect: Dictionary = _confirm_effect_prompts(start_034_store_effect)
			var cost_prompt_034_store_effect: Dictionary = _pending_prompt(confirmed_034_store_effect.get("snapshot", {}))
			var resolve_034_store_effect: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost_store:0", "selection": []},
			})
			var snap_034_store_effect: Dictionary = resolve_034_store_effect.get("snapshot", {})
			var pending_034_store_effect: Array = snap_034_store_effect.get("pending_attacks", [])
			return _scenario_output("034_store_effect_cost", {
				"ok": str(confirm_prompt_034_store_effect.get("kind", "")) == "effect_confirmation" \
					and str(cost_prompt_034_store_effect.get("kind", "")) == "effect_die_selection" \
					and _player_state(snap_034_store_effect, 1).get("034_store", []) == [] \
					and pending_034_store_effect.size() == 1 \
					and bool(pending_034_store_effect[0].get("011_halved", false)),
				"confirm_prompt": str(confirm_prompt_034_store_effect.get("kind", "")),
				"cost_prompt": str(cost_prompt_034_store_effect.get("kind", "")),
				"p1_store_after": _player_state(snap_034_store_effect, 1).get("034_store", []),
				"pending_attack": pending_034_store_effect[0] if not pending_034_store_effect.is_empty() else {},
			})
		"dust_rise_requires_explicit_die":
			_bootstrap_match({
				1: ["001", "002", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_dust_rise: Dictionary = gm.engine.game_state.players[1]
			p1_dust_rise.dice.meditation = [{"id": 9801, "val": 5}]
			var no_die_result: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": []},
			})
			var no_die_snap: Dictionary = no_die_result.get("snapshot", {})
			var invalid_die_result: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [9999]},
			})
			var invalid_die_snap: Dictionary = invalid_die_result.get("snapshot", {})
			return _scenario_output("dust_rise_requires_explicit_die", {
				"no_die_phase": int(no_die_snap.get("phase", -1)),
				"no_die_charge": int(_player_state(no_die_snap, 1).get("artifacts", [])[2].get("charge", -1)),
				"no_die_meditation": _player_state(no_die_snap, 1).get("dice", {}).get("meditation", []),
				"invalid_die_phase": int(invalid_die_snap.get("phase", -1)),
				"invalid_die_charge": int(_player_state(invalid_die_snap, 1).get("artifacts", [])[2].get("charge", -1)),
				"invalid_die_meditation": _player_state(invalid_die_snap, 1).get("dice", {}).get("meditation", []),
			})
		"dust_mark_prompts_artifact_choice":
			_bootstrap_match({
				1: ["001", "002", "006"],
				2: ["004", "005", "003"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_dust_mark_prompt: Dictionary = gm.engine.game_state.players[1]
			p1_dust_mark_prompt["has_dust_mark"] = true
			var prompt_dust_mark: Dictionary = gm.engine.dispatch({
				"type": "use_dust_mark",
				"player_id": 1,
				"payload": {},
			})
			var snap_dust_mark: Dictionary = prompt_dust_mark.get("snapshot", {})
			var pending_dust_mark: Dictionary = _pending_prompt(snap_dust_mark)
			return _scenario_output("dust_mark_prompts_artifact_choice", {
				"ok": str(pending_dust_mark.get("kind", "")) == "dust_mark_artifact_choice" \
					and not bool(_player_state(snap_dust_mark, 1).get("has_dust_mark", true)) \
					and int(_player_state(snap_dust_mark, 1).get("extra_dust_rise", -1)) == 1 \
					and int(pending_dust_mark.get("options", []).size()) >= 3,
				"prompt_kind": str(pending_dust_mark.get("kind", "")),
				"options": pending_dust_mark.get("options", []),
				"has_dust_mark": bool(_player_state(snap_dust_mark, 1).get("has_dust_mark", true)),
				"extra_dust_rise": int(_player_state(snap_dust_mark, 1).get("extra_dust_rise", -1)),
			})
		"dust_mark_col12_side_prompt":
			_bootstrap_match({
				1: ["001", "002", "006"],
				2: ["004", "005", "003"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_dust_mark_side: Dictionary = gm.engine.game_state.players[1]
			p1_dust_mark_side["has_dust_mark"] = true
			p1_dust_mark_side.artifacts[0]["state"] = "left"
			var start_dust_mark_side: Dictionary = gm.engine.dispatch({
				"type": "use_dust_mark",
				"player_id": 1,
				"payload": {},
			})
			var after_pick_dust_mark_side: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "dust_mark_col:1", "selection": []},
			})
			var side_prompt_dust_mark: Dictionary = _pending_prompt(after_pick_dust_mark_side.get("snapshot", {}))
			var resolve_dust_mark_side: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "right", "selection": []},
			})
			var snap_dust_mark_side: Dictionary = resolve_dust_mark_side.get("snapshot", {})
			var finish_dust_mark_side: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var finish_snap_dust_mark_side: Dictionary = finish_dust_mark_side.get("snapshot", {})
			return _scenario_output("dust_mark_col12_side_prompt", {
				"ok": str(_pending_prompt(start_dust_mark_side.get("snapshot", {})).get("kind", "")) == "dust_mark_artifact_choice" \
					and str(side_prompt_dust_mark.get("kind", "")) == "artifact_side_choice" \
					and int(side_prompt_dust_mark.get("options", []).size()) == 1 \
					and str(_player_state(snap_dust_mark_side, 1).get("artifacts", [])[0].get("state", "")) == "right" \
					and not bool(_player_state(snap_dust_mark_side, 1).get("_dust_rise_done_this_turn", false)) \
					and int(_player_state(snap_dust_mark_side, 1).get("extra_dust_rise", -1)) == 0 \
					and int(snap_dust_mark_side.get("phase", -1)) == gm.GamePhase.DUST_RISE \
					and int(finish_snap_dust_mark_side.get("phase", -1)) == gm.GamePhase.MAIN,
				"side_prompt": str(side_prompt_dust_mark.get("kind", "")),
				"side_options": side_prompt_dust_mark.get("options", []),
				"col1_state": str(_player_state(snap_dust_mark_side, 1).get("artifacts", [])[0].get("state", "")),
				"done_after_action": bool(_player_state(snap_dust_mark_side, 1).get("_dust_rise_done_this_turn", false)),
				"extra_dust_rise": int(_player_state(snap_dust_mark_side, 1).get("extra_dust_rise", -1)),
				"phase_after_action": int(snap_dust_mark_side.get("phase", -1)),
				"phase_after_finish": int(finish_snap_dust_mark_side.get("phase", -1)),
			})
		"dust_mark_col3_free_charge":
			_bootstrap_match({
				1: ["001", "002", "006"],
				2: ["004", "005", "003"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_dust_mark_charge: Dictionary = gm.engine.game_state.players[1]
			p1_dust_mark_charge["has_dust_mark"] = true
			p1_dust_mark_charge.artifacts[2]["charge"] = 0
			p1_dust_mark_charge.artifacts[2]["active"] = false
			p1_dust_mark_charge.dice.meditation = []
			var start_dust_mark_charge: Dictionary = gm.engine.dispatch({
				"type": "use_dust_mark",
				"player_id": 1,
				"payload": {},
			})
			var resolve_dust_mark_charge: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "dust_mark_col:3", "selection": []},
			})
			var snap_dust_mark_charge: Dictionary = resolve_dust_mark_charge.get("snapshot", {})
			var finish_dust_mark_charge: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var finish_snap_dust_mark_charge: Dictionary = finish_dust_mark_charge.get("snapshot", {})
			return _scenario_output("dust_mark_col3_free_charge", {
				"ok": str(_pending_prompt(start_dust_mark_charge.get("snapshot", {})).get("kind", "")) == "dust_mark_artifact_choice" \
					and int(_player_state(snap_dust_mark_charge, 1).get("artifacts", [])[2].get("charge", -1)) == 1 \
					and not bool(_player_state(snap_dust_mark_charge, 1).get("_dust_rise_done_this_turn", false)) \
					and int(_player_state(snap_dust_mark_charge, 1).get("extra_dust_rise", -1)) == 0 \
					and int(snap_dust_mark_charge.get("phase", -1)) == gm.GamePhase.DUST_RISE \
					and int(finish_snap_dust_mark_charge.get("phase", -1)) == gm.GamePhase.MAIN,
				"charge": int(_player_state(snap_dust_mark_charge, 1).get("artifacts", [])[2].get("charge", -1)),
				"done_after_action": bool(_player_state(snap_dust_mark_charge, 1).get("_dust_rise_done_this_turn", false)),
				"extra_dust_rise": int(_player_state(snap_dust_mark_charge, 1).get("extra_dust_rise", -1)),
				"phase_after_action": int(snap_dust_mark_charge.get("phase", -1)),
				"phase_after_finish": int(finish_snap_dust_mark_charge.get("phase", -1)),
			})
		"dust_mark_then_paid_dust_rise":
			_bootstrap_match({
				1: ["001", "002", "006"],
				2: ["004", "005", "003"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_dust_mark_then_paid: Dictionary = gm.engine.game_state.players[1]
			p1_dust_mark_then_paid["has_dust_mark"] = true
			p1_dust_mark_then_paid.artifacts[0]["state"] = "left"
			p1_dust_mark_then_paid.artifacts[2]["charge"] = 0
			p1_dust_mark_then_paid.artifacts[2]["active"] = false
			p1_dust_mark_then_paid.dice.meditation = [{"id": 9821, "val": 3}, {"id": 9822, "val": 6}]
			gm.engine.dispatch({
				"type": "use_dust_mark",
				"player_id": 1,
				"payload": {},
			})
			gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "dust_mark_col:1", "selection": []},
			})
			var resolve_dust_mark_then_paid: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "right", "selection": []},
			})
			var snap_after_dust_mark_then_paid: Dictionary = resolve_dust_mark_then_paid.get("snapshot", {})
			var p1_after_dust_mark_then_paid: Dictionary = _player_state(snap_after_dust_mark_then_paid, 1)
			var paid_dust_rise_after_mark: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [9821]},
			})
			var paid_snap_after_mark: Dictionary = paid_dust_rise_after_mark.get("snapshot", {})
			var p1_after_paid_mark: Dictionary = _player_state(paid_snap_after_mark, 1)
			var finish_dust_mark_then_paid: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var finish_snap_dust_mark_then_paid: Dictionary = finish_dust_mark_then_paid.get("snapshot", {})
			return _scenario_output("dust_mark_then_paid_dust_rise", {
				"ok": not bool(p1_after_dust_mark_then_paid.get("_dust_rise_done_this_turn", false)) \
					and int(p1_after_dust_mark_then_paid.get("extra_dust_rise", -1)) == 0 \
					and str(p1_after_dust_mark_then_paid.get("artifacts", [])[0].get("state", "")) == "right" \
					and int(paid_snap_after_mark.get("phase", -1)) == gm.GamePhase.DUST_RISE \
					and bool(p1_after_paid_mark.get("_dust_rise_done_this_turn", false)) \
					and int(p1_after_paid_mark.get("artifacts", [])[2].get("charge", -1)) == 1 \
					and int(p1_after_paid_mark.get("dice", {}).get("meditation", []).size()) == 1 \
					and int(finish_snap_dust_mark_then_paid.get("phase", -1)) == gm.GamePhase.MAIN,
				"done_after_dust_mark": bool(p1_after_dust_mark_then_paid.get("_dust_rise_done_this_turn", false)),
				"charge_after_paid": int(p1_after_paid_mark.get("artifacts", [])[2].get("charge", -1)),
				"meditation_after_paid": p1_after_paid_mark.get("dice", {}).get("meditation", []),
				"phase_after_paid": int(paid_snap_after_mark.get("phase", -1)),
				"phase_after_finish": int(finish_snap_dust_mark_then_paid.get("phase", -1)),
			})
		"dust_rise_keeps_phase_with_unused_dust_mark":
			_bootstrap_match({
				1: ["001", "002", "006"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_unused_dust_mark: Dictionary = gm.engine.game_state.players[1]
			p1_unused_dust_mark["has_dust_mark"] = true
			p1_unused_dust_mark.artifacts[2]["charge"] = 0
			p1_unused_dust_mark.artifacts[2]["active"] = false
			p1_unused_dust_mark.dice.meditation = [{"id": 9811, "val": 2}, {"id": 9812, "val": 5}]
			var first_unused_dust_mark: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [9811]},
			})
			var first_snap_unused_dust_mark: Dictionary = first_unused_dust_mark.get("snapshot", {})
			var p1_after_first_unused_dust_mark: Dictionary = _player_state(first_snap_unused_dust_mark, 1)
			var second_unused_dust_mark: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_activate_side",
				"player_id": 1,
				"payload": {"col_idx": 1, "side": "left", "consumed_dice_ids": [9812]},
			})
			var second_snap_unused_dust_mark: Dictionary = second_unused_dust_mark.get("snapshot", {})
			var p1_after_second_unused_dust_mark: Dictionary = _player_state(second_snap_unused_dust_mark, 1)
			var finish_unused_dust_mark: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var finish_snap_unused_dust_mark: Dictionary = finish_unused_dust_mark.get("snapshot", {})
			return _scenario_output("dust_rise_keeps_phase_with_unused_dust_mark", {
				"ok": int(first_snap_unused_dust_mark.get("phase", -1)) == gm.GamePhase.DUST_RISE \
					and bool(p1_after_first_unused_dust_mark.get("has_dust_mark", false)) \
					and bool(p1_after_first_unused_dust_mark.get("_dust_rise_done_this_turn", false)) \
					and int(p1_after_first_unused_dust_mark.get("artifacts", [])[2].get("charge", -1)) == 1 \
					and int(p1_after_first_unused_dust_mark.get("dice", {}).get("meditation", []).size()) == 1 \
					and int(second_snap_unused_dust_mark.get("phase", -1)) == gm.GamePhase.DUST_RISE \
					and str(p1_after_second_unused_dust_mark.get("artifacts", [])[0].get("state", "")) == "inactive" \
					and int(p1_after_second_unused_dust_mark.get("dice", {}).get("meditation", []).size()) == 1 \
					and int(finish_snap_unused_dust_mark.get("phase", -1)) == gm.GamePhase.MAIN,
				"phase_after_first": int(first_snap_unused_dust_mark.get("phase", -1)),
				"phase_after_second": int(second_snap_unused_dust_mark.get("phase", -1)),
				"phase_after_finish": int(finish_snap_unused_dust_mark.get("phase", -1)),
				"has_dust_mark_after_first": bool(p1_after_first_unused_dust_mark.get("has_dust_mark", false)),
				"col1_state_after_second": str(p1_after_second_unused_dust_mark.get("artifacts", [])[0].get("state", "")),
				"meditation_after_second": p1_after_second_unused_dust_mark.get("dice", {}).get("meditation", []),
			})
		"010_true_sword_startup":
			_bootstrap_match({
				1: ["010", "032", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_010_startup: Dictionary = gm.engine.game_state.players[1]
			p1_010_startup.artifacts[0]["state"] = "left"
			p1_010_startup.artifacts[1]["state"] = "right"
			p1_010_startup.dice.defense = [{"id": 9101, "val": 1}]
			p1_010_startup.dice.attack = []
			p1_010_startup.dice.meditation = [{"id": 9102, "val": 2}, {"id": 9103, "val": 6}]
			var start_010_startup: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": []},
			})
			var startup_prompt_010: Dictionary = _pending_prompt(start_010_startup.get("snapshot", {}))
			var begin_sword_010: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "startup_cost_true_sword", "selection": []},
			})
			var source_prompt_010_a: Dictionary = _pending_prompt(begin_sword_010.get("snapshot", {}))
			var pick_source_010_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_source:9101", "selection": []},
			})
			var source_prompt_010_b: Dictionary = _pending_prompt(pick_source_010_a.get("snapshot", {}))
			var pick_source_010_b: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_source:9102", "selection": []},
			})
			var zone_prompt_010: Dictionary = _pending_prompt(pick_source_010_b.get("snapshot", {}))
			var resolved_010_startup: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_zone:attack", "selection": []},
			})
			var finalized_010_startup: Dictionary = _confirm_effect_prompts(resolved_010_startup)
			var snap_010_startup: Dictionary = finalized_010_startup.get("snapshot", {})
			return _scenario_output("010_true_sword_startup", {
				"startup_prompt": str(startup_prompt_010.get("kind", "")),
				"source_prompt_a": str(source_prompt_010_a.get("kind", "")),
				"source_prompt_b": str(source_prompt_010_b.get("kind", "")),
				"zone_prompt": str(zone_prompt_010.get("kind", "")),
				"pending_prompt_after": str(_pending_prompt(snap_010_startup).get("kind", "")),
				"p1_defense_after": _player_state(snap_010_startup, 1).get("dice", {}).get("defense", []),
				"p1_attack_after": _player_state(snap_010_startup, 1).get("dice", {}).get("attack", []),
				"p1_meditation_after": _player_state(snap_010_startup, 1).get("dice", {}).get("meditation", []),
			})
		"010_true_sword_dust_rise":
			_bootstrap_match({
				1: ["010", "002", "006"],
				2: ["004", "005", "003"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_010_dust: Dictionary = gm.engine.game_state.players[1]
			p1_010_dust.artifacts[0]["state"] = "left"
			p1_010_dust.dice.defense = []
			p1_010_dust.dice.attack = [{"id": 9201, "val": 3}, {"id": 9202, "val": 4}]
			p1_010_dust.dice.meditation = []
			var start_010_dust: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": []},
			})
			var payment_prompt_010: Dictionary = _pending_prompt(start_010_dust.get("snapshot", {}))
			var begin_sword_010_dust: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost_true_sword", "selection": []},
			})
			var sword_prompt_010_dust_a: Dictionary = _pending_prompt(begin_sword_010_dust.get("snapshot", {}))
			var pick_source_010_dust_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_source:9201", "selection": []},
			})
			var sword_prompt_010_dust_b: Dictionary = _pending_prompt(pick_source_010_dust_a.get("snapshot", {}))
			var pick_source_010_dust_b: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_source:9202", "selection": []},
			})
			var sword_zone_010_dust: Dictionary = _pending_prompt(pick_source_010_dust_b.get("snapshot", {}))
			var resolved_010_dust: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_zone:meditation", "selection": []},
			})
			var snap_010_dust: Dictionary = resolved_010_dust.get("snapshot", {})
			return _scenario_output("010_true_sword_dust_rise", {
				"payment_prompt": str(payment_prompt_010.get("kind", "")),
				"sword_prompt_a": str(sword_prompt_010_dust_a.get("kind", "")),
				"sword_prompt_b": str(sword_prompt_010_dust_b.get("kind", "")),
				"sword_zone_prompt": str(sword_zone_010_dust.get("kind", "")),
				"pending_prompt_after": str(_pending_prompt(snap_010_dust).get("kind", "")),
				"phase_after": int(snap_010_dust.get("phase", -1)),
				"charge_after": int(_player_state(snap_010_dust, 1).get("artifacts", [])[2].get("charge", -1)),
				"p1_attack_after": _player_state(snap_010_dust, 1).get("dice", {}).get("attack", []),
			})
		"010_true_sword_effect_cost":
			_bootstrap_match({
				1: ["010", "008", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_010_effect: Dictionary = gm.engine.game_state.players[1]
			p1_010_effect.artifacts[0]["state"] = "left"
			p1_010_effect.artifacts[1]["state"] = "right"
			p1_010_effect.dice.meditation = [{"id": 9301, "val": 2}, {"id": 9302, "val": 5}]
			p1_010_effect.dice.defense = [{"id": 9303, "val": 1}, {"id": 9304, "val": 6}]
			p1_010_effect.dice.attack = [{"id": 9305, "val": 3}, {"id": 9306, "val": 4}]
			var start_010_effect: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [9301, 9302]},
			})
			var after_confirm_010_effect: Dictionary = _confirm_effect_prompts(start_010_effect)
			var effect_prompt_010: Dictionary = _pending_prompt(after_confirm_010_effect.get("snapshot", {}))
			var pick_defense_010: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost:defense:9303", "selection": []},
			})
			var after_begin_010_effect: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost_true_sword", "selection": []},
			})
			var sword_prompt_010_effect_a: Dictionary = _pending_prompt(after_begin_010_effect.get("snapshot", {}))
			var pick_source_010_effect_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_source:9305", "selection": []},
			})
			var sword_prompt_010_effect_b: Dictionary = _pending_prompt(pick_source_010_effect_a.get("snapshot", {}))
			var pick_source_010_effect_b: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_source:9306", "selection": []},
			})
			var sword_zone_010_effect: Dictionary = _pending_prompt(pick_source_010_effect_b.get("snapshot", {}))
			var resolved_010_effect: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_zone:defense", "selection": []},
			})
			var snap_010_effect: Dictionary = resolved_010_effect.get("snapshot", {})
			return _scenario_output("010_true_sword_effect_cost", {
				"effect_prompt": str(effect_prompt_010.get("kind", "")),
				"after_first_pick_prompt": str(_pending_prompt(pick_defense_010.get("snapshot", {})).get("kind", "")),
				"sword_prompt_a": str(sword_prompt_010_effect_a.get("kind", "")),
				"sword_prompt_b": str(sword_prompt_010_effect_b.get("kind", "")),
				"sword_zone_prompt": str(sword_zone_010_effect.get("kind", "")),
				"pending_prompt_after": str(_pending_prompt(snap_010_effect).get("kind", "")),
				"p1_defense_count_after": int(_player_state(snap_010_effect, 1).get("dice", {}).get("defense", []).size()),
				"p1_attack_after": _player_state(snap_010_effect, 1).get("dice", {}).get("attack", []),
				"p1_damage_buff": int(_player_state(snap_010_effect, 1).get("008_dmg_buff", 0)),
			})
		"010_true_sword_attack":
			_bootstrap_match({
				1: ["010", "002", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_010_attack: Dictionary = gm.engine.game_state.players[1]
			p1_010_attack.artifacts[0]["state"] = "left"
			p1_010_attack.dice.defense = [{"id": 9401, "val": 2}]
			p1_010_attack.dice.attack = []
			p1_010_attack.dice.meditation = [{"id": 9402, "val": 6}]
			var start_010_attack: Dictionary = gm.engine.dispatch({
				"type": "declare_attack",
				"player_id": 1,
				"payload": {"attack_dice_ids": []},
			})
			var prompt_010_attack: Dictionary = _pending_prompt(start_010_attack.get("snapshot", {}))
			var begin_010_attack: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "attack_use_true_sword", "selection": []},
			})
			var prompt_010_attack_a: Dictionary = _pending_prompt(begin_010_attack.get("snapshot", {}))
			var pick_010_attack_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_source:9401", "selection": []},
			})
			var prompt_010_attack_b: Dictionary = _pending_prompt(pick_010_attack_a.get("snapshot", {}))
			var pick_010_attack_b: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_source:9402", "selection": []},
			})
			var prompt_010_attack_zone: Dictionary = _pending_prompt(pick_010_attack_b.get("snapshot", {}))
			var resolved_010_attack: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "true_sword_zone:attack", "selection": []},
			})
			var finish_prompt_010_attack: Dictionary = _pending_prompt(resolved_010_attack.get("snapshot", {}))
			var finalized_010_attack: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "attack_use_finish", "selection": []},
			})
			var snap_010_attack_mid: Dictionary = finalized_010_attack.get("snapshot", {})
			var defend_010_attack: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var snap_010_attack: Dictionary = defend_010_attack.get("snapshot", {})
			var pending_attacks_010: Array = snap_010_attack_mid.get("pending_attacks", [])
			var first_attack_010: Dictionary = pending_attacks_010[0] if not pending_attacks_010.is_empty() else {}
			return _scenario_output("010_true_sword_attack", {
				"prompt_kind": str(prompt_010_attack.get("kind", "")),
				"source_prompt_a": str(prompt_010_attack_a.get("kind", "")),
				"source_prompt_b": str(prompt_010_attack_b.get("kind", "")),
				"zone_prompt": str(prompt_010_attack_zone.get("kind", "")),
				"finish_prompt": str(finish_prompt_010_attack.get("kind", "")),
				"pending_prompt_after_create": str(_pending_prompt(snap_010_attack_mid).get("kind", "")),
				"pending_attack_virtual": bool(first_attack_010.get("is_virtual", false)),
				"pending_attack_val": int(first_attack_010.get("die_val", -1)),
				"p2_life_after": int(_player_state(snap_010_attack, 2).get("life", -1)),
			})
		"010_true_sword_defense":
			_bootstrap_match({
				1: ["004", "002", "003"],
				2: ["010", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p2_010_defense: Dictionary = gm.engine.game_state.players[2]
			p2_010_defense.artifacts[0]["state"] = "left"
			p2_010_defense.dice.defense = []
			p2_010_defense.dice.attack = [{"id": 9501, "val": 3}]
			p2_010_defense.dice.meditation = [{"id": 9502, "val": 4}]
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 5,
				"unblockable": false,
				"die_val": 5,
				"die_id": 19901,
				"defense_zone": "defense",
			}]
			var start_010_defense: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var prompt_010_defense: Dictionary = _pending_prompt(start_010_defense.get("snapshot", {}))
			var begin_010_defense: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "defense_use_true_sword", "selection": []},
			})
			var prompt_010_defense_a: Dictionary = _pending_prompt(begin_010_defense.get("snapshot", {}))
			var pick_010_defense_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "true_sword_source:9501", "selection": []},
			})
			var prompt_010_defense_b: Dictionary = _pending_prompt(pick_010_defense_a.get("snapshot", {}))
			var pick_010_defense_b: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "true_sword_source:9502", "selection": []},
			})
			var prompt_010_defense_zone: Dictionary = _pending_prompt(pick_010_defense_b.get("snapshot", {}))
			var resolved_010_defense: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "true_sword_zone:defense", "selection": []},
			})
			var snap_010_defense: Dictionary = resolved_010_defense.get("snapshot", {})
			return _scenario_output("010_true_sword_defense", {
				"prompt_kind": str(prompt_010_defense.get("kind", "")),
				"source_prompt_a": str(prompt_010_defense_a.get("kind", "")),
				"source_prompt_b": str(prompt_010_defense_b.get("kind", "")),
				"zone_prompt": str(prompt_010_defense_zone.get("kind", "")),
				"pending_prompt_after": str(_pending_prompt(snap_010_defense).get("kind", "")),
				"pending_attacks_after": snap_010_defense.get("pending_attacks", []),
				"p2_life_after": int(_player_state(snap_010_defense, 2).get("life", -1)),
				"p2_attack_after": _player_state(snap_010_defense, 2).get("dice", {}).get("attack", []),
				"p2_meditation_after": _player_state(snap_010_defense, 2).get("dice", {}).get("meditation", []),
			})
		"034_cancel_true_sword_defense":
			_bootstrap_match({
				1: ["034", "002", "003"],
				2: ["010", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_034_true: Dictionary = gm.engine.game_state.players[1]
			var p2_034_true: Dictionary = gm.engine.game_state.players[2]
			p1_034_true.artifacts[0]["state"] = "right"
			p1_034_true["034_store"] = [6]
			p1_034_true.artifacts[0]["stored_dice"] = [6]
			p2_034_true.artifacts[0]["state"] = "left"
			p2_034_true.dice.defense = []
			p2_034_true.dice.attack = [{"id": 9601, "val": 3}]
			p2_034_true.dice.meditation = [{"id": 9602, "val": 4}]
			gm.engine.game_state["pending_attacks"] = [{
				"attacker": 1,
				"damage": 5,
				"unblockable": false,
				"die_val": 5,
				"die_id": 29901,
				"defense_zone": "defense",
			}]
			var start_034_true: Dictionary = gm.engine.dispatch({
				"type": "defend_attack",
				"player_id": 2,
				"payload": {"defend_dice_id": -1},
			})
			var begin_034_true: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "defense_use_true_sword", "selection": []},
			})
			var pick_034_true_a: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "true_sword_source:9601", "selection": []},
			})
			var pick_034_true_b: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "true_sword_source:9602", "selection": []},
			})
			var after_true_034: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 2,
				"payload": {"choice": "true_sword_zone:defense", "selection": []},
			})
			var cancel_prompt_034_true: Dictionary = _pending_prompt(after_true_034.get("snapshot", {}))
			var resolved_034_true: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "034_cancel_store:0", "selection": []},
			})
			var snap_034_true: Dictionary = resolved_034_true.get("snapshot", {})
			return _scenario_output("034_cancel_true_sword_defense", {
				"initial_prompt": str(_pending_prompt(start_034_true.get("snapshot", {})).get("kind", "")),
				"cancel_prompt": str(cancel_prompt_034_true.get("kind", "")),
				"pending_prompt_after": str(_pending_prompt(snap_034_true).get("kind", "")),
				"p1_store_after": _player_state(snap_034_true, 1).get("034_store", []),
				"p2_life_after": int(_player_state(snap_034_true, 2).get("life", -1)),
				"pending_attacks_after": snap_034_true.get("pending_attacks", []),
			})
		"008_right_requires_defense_selection":
			_bootstrap_match({
				1: ["001", "008", "003"],
				2: ["004", "005", "006"],
			})
			gm.engine.current_phase = gm.GamePhase.MAIN
			gm.engine.active_player_id = 1
			var p1_008: Dictionary = gm.engine.game_state.players[1]
			p1_008.artifacts[1]["state"] = "right"
			p1_008.dice.meditation = [{"id": 8801, "val": 2}, {"id": 8802, "val": 5}]
			p1_008.dice.defense = [{"id": 8803, "val": 1}, {"id": 8804, "val": 6}]
			p1_008.dice.attack = []
			var start_008: Dictionary = gm.engine.dispatch({
				"type": "use_skill",
				"player_id": 1,
				"payload": {"artifact_col": 2, "consumed_dice_ids": [8801, 8802]},
			})
			var confirm_008: Dictionary = _pending_prompt(start_008.get("snapshot", {}))
			var after_confirm_008: Dictionary = _confirm_effect_prompts(start_008)
			var cost_prompt_008: Dictionary = _pending_prompt(after_confirm_008.get("snapshot", {}))
			var pick_one_008: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost:defense:8803", "selection": []},
			})
			var resolved_008: Dictionary = gm.engine.dispatch({
				"type": "respond_prompt",
				"player_id": 1,
				"payload": {"choice": "effect_cost:defense:8804", "selection": []},
			})
			var snap_008: Dictionary = resolved_008.get("snapshot", {})
			return _scenario_output("008_right_requires_defense_selection", {
				"confirm_prompt": str(confirm_008.get("kind", "")),
				"cost_prompt": str(cost_prompt_008.get("kind", "")),
				"after_first_pick_prompt": str(_pending_prompt(pick_one_008.get("snapshot", {})).get("kind", "")),
				"p1_defense_after": _player_state(snap_008, 1).get("dice", {}).get("defense", []),
				"p1_damage_buff": int(_player_state(snap_008, 1).get("008_dmg_buff", 0)),
			})
		"013_extra_reroll_phase":
			_bootstrap_match({
				1: ["013", "029", "003"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.REROLL
			gm.engine.active_player_id = 2
			var p1_013: Dictionary = gm.engine.game_state.players[1]
			var p2_013: Dictionary = gm.engine.game_state.players[2]
			p1_013.artifacts[0]["state"] = "right"
			p1_013["reroll_actions_left"] = 0
			p2_013["reroll_actions_left"] = 1
			var start_013: Dictionary = gm.engine.dispatch({
				"type": "finish_reroll",
				"player_id": 2,
				"payload": {},
			})
			var snap_013_start: Dictionary = start_013.get("snapshot", {})
			var finish_013: Dictionary = gm.engine.dispatch({
				"type": "finish_reroll",
				"player_id": 1,
				"payload": {},
			})
			var snap_013_finish: Dictionary = finish_013.get("snapshot", {})
			return _scenario_output("013_extra_reroll_phase", {
				"ok": int(snap_013_start.get("phase", -1)) == gm.GamePhase.REROLL \
					and int(snap_013_start.get("reroll_override_player_id", -1)) == 1 \
					and int(snap_013_finish.get("phase", -1)) == gm.GamePhase.DUST_RISE \
					and int(snap_013_finish.get("active_player_id", -1)) == 2,
				"start_phase": int(snap_013_start.get("phase", -1)),
				"override_player": int(snap_013_start.get("reroll_override_player_id", -1)),
				"finish_phase": int(snap_013_finish.get("phase", -1)),
				"active_player_after": int(snap_013_finish.get("active_player_id", -1)),
			})
		"c3_continuous_requires_active":
			_bootstrap_match({
				1: ["004", "005", "012"],
				2: ["001", "002", "003"],
			})
			var p1_c3_gate: Dictionary = gm.engine.game_state.players[1]
			p1_c3_gate.dice.meditation = [{"id": 9101, "val": 3}, {"id": 9102, "val": 4}, {"id": 9103, "val": 5}, {"id": 9104, "val": 6}]
			p1_c3_gate.artifacts[2]["active"] = false
			var inactive_speed := int(gm.engine.get_effective_speed(1))
			var inactive_will := int(gm.engine.get_effective_will(1))
			p1_c3_gate.artifacts[2]["active"] = true
			var active_speed := int(gm.engine.get_effective_speed(1))
			var active_will := int(gm.engine.get_effective_will(1))
			return _scenario_output("c3_continuous_requires_active", {
				"ok": inactive_speed == 4 and inactive_will == 8 and active_speed == 7 and active_will == 9,
				"inactive_speed": inactive_speed,
				"inactive_will": inactive_will,
				"active_speed": active_speed,
				"active_will": active_will,
			})
		"021_charge_cap":
			_bootstrap_match({
				1: ["001", "029", "021"],
				2: ["004", "005", "006"],
			})
			if gm.engine.game_state.has("opening_reroll_pending"):
				gm.engine.game_state.erase("opening_reroll_pending")
			gm.engine.current_phase = gm.GamePhase.DUST_RISE
			gm.engine.active_player_id = 1
			var p1_021_cap: Dictionary = gm.engine.game_state.players[1]
			p1_021_cap.artifacts[2]["active"] = true
			p1_021_cap.artifacts[2]["charge"] = 1
			p1_021_cap.artifacts[2]["stacks"] = 5
			p1_021_cap.dice.meditation = [{"id": 9210, "val": 5}]
			var result_021_cap: Dictionary = gm.engine.dispatch({
				"type": "dust_rise_charge",
				"player_id": 1,
				"payload": {"consumed_dice_ids": [9210]},
			})
			var snap_021_cap: Dictionary = result_021_cap.get("snapshot", {})
			return _scenario_output("021_charge_cap", {
				"ok": int(_player_state(snap_021_cap, 1).get("artifacts", [])[2].get("charge", -1)) == 1 \
					and int(_player_state(snap_021_cap, 1).get("artifacts", [])[2].get("stacks", -1)) == 5 \
					and int(_player_state(snap_021_cap, 1).get("dice", {}).get("meditation", []).size()) == 1 \
					and int(snap_021_cap.get("phase", -1)) == gm.GamePhase.DUST_RISE,
				"charge": int(_player_state(snap_021_cap, 1).get("artifacts", [])[2].get("charge", -1)),
				"stacks": int(_player_state(snap_021_cap, 1).get("artifacts", [])[2].get("stacks", -1)),
				"meditation": _player_state(snap_021_cap, 1).get("dice", {}).get("meditation", []),
				"phase": int(snap_021_cap.get("phase", -1)),
			})
		"replay_entry":
			_bootstrap_match()
			var before_count: int = gm.engine.get_replay_entries().size()
			var result_replay: Dictionary = gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			var after_entries: Array = gm.engine.get_replay_entries()
			var last_entry: Dictionary = after_entries[after_entries.size() - 1]
			return _scenario_output("replay_entry", {
				"before_count": before_count,
				"after_count": after_entries.size(),
				"last_action": last_entry.get("action", {}),
				"last_hash": last_entry.get("snapshot_hash", ""),
				"log_path": gm.get_match_log_path(),
				"winner_id": int(result_replay.get("winner_id", -1)),
			})
		"replay_file_roundtrip":
			_bootstrap_match()
			gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 1,
				"payload": {},
			})
			gm.engine.dispatch({
				"type": "advance_phase",
				"player_id": 2,
				"payload": {},
			})
			var log_path: String = gm.get_match_log_path()
			var verification: Dictionary = _verify_replay_file(log_path)
			return _scenario_output("replay_file_roundtrip", verification)
		_:
			print("Unknown scenario: %s" % name)
			return 1

func _replay_log(path: String) -> int:
	var verification: Dictionary = _verify_replay_file(path)
	print(JSON.stringify(verification))
	return int(verification.get("code", 1))
