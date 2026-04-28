extends RefCounted

const TimingPointRef = preload("res://Scripts/Core/TimingPoint.gd")

func collect_effects(engine, timing_point: String, context: Dictionary = {}) -> Array:
	var effects: Array = []
	var player_ids: Array = []
	if context.has("player_id"):
		player_ids.append(int(context.get("player_id", 0)))
	if context.has("opponent_id"):
		var opp_id := int(context.get("opponent_id", 0))
		if opp_id != 0 and not player_ids.has(opp_id):
			player_ids.append(opp_id)
	if player_ids.is_empty() and engine.game_state.has("players"):
		for pid_variant in engine.game_state.players.keys():
			player_ids.append(int(pid_variant))
	for pid in player_ids:
		if not engine.game_state.players.has(pid):
			continue
		var p_state: Dictionary = engine.game_state.players[pid]
		for col_idx in [1, 2, 3]:
			if not p_state.has("loadout") or p_state.loadout.size() < col_idx:
				continue
			var raw_id := str(p_state.loadout[col_idx - 1])
			var clean_id := raw_id
			var slot := "ultimate" if col_idx == 3 else str(p_state.artifacts[col_idx - 1].get("state", "inactive"))
			if slot == "inactive":
				continue
			if col_idx == 3:
				var art_state_c3: Dictionary = p_state.artifacts[2]
				var c3_active := bool(art_state_c3.get("active", false))
				var allow_inactive_c3 := timing_point == TimingPointRef.DUST_RISE_CHARGE or timing_point == TimingPointRef.ULTIMATE_DECLARE
				if not c3_active and not allow_inactive_c3:
					continue
			if timing_point == TimingPointRef.DUST_RISE_ACTIVATE:
				if pid != int(context.get("player_id", 0)):
					continue
				if context.has("artifact_col") and int(context.get("artifact_col", 0)) != col_idx:
					continue
			var timing_profile: Dictionary = engine.card_catalog.get_timing_profile(raw_id, slot)
			if timing_profile.is_empty():
				continue
			var timing_points: Array = timing_profile.get("timing_points", [])
			if not timing_points.has(timing_point):
				continue
			effects.append({
				"player_id": pid,
				"opponent_id": engine._other_player_id(pid),
				"card_id": clean_id,
				"raw_card_id": raw_id,
				"slot": slot,
				"artifact_col": col_idx,
				"timing_point": timing_point,
				"effect_kind": str(timing_profile.get("effect_kind", "")),
				"prompt_kind": str(timing_profile.get("prompt_kind", "")),
				"needs_prompt": bool(timing_profile.get("needs_prompt", false)),
				"notes": Array(timing_profile.get("notes", [])).duplicate(true),
			})
	return effects

func _consume_selected_player_dice(engine, player_id: int, selected_ids: Array, consume_zones: Array = []) -> Array:
	return engine._consume_selected_cost_entries(player_id, selected_ids, consume_zones)

func _remove_selected_target_dice(engine, target_player_id: int, selected_ids: Array, allowed_zones: Array = []) -> Array:
	var removed: Array = []
	for die_id_variant in selected_ids:
		var die_id: int = int(die_id_variant)
		var entry: Dictionary = engine._find_die_entry(target_player_id, die_id)
		if entry.is_empty():
			return []
		var zone: String = str(entry.get("zone", ""))
		if not allowed_zones.is_empty() and not allowed_zones.has(zone):
			return []
		var die_obj: Dictionary = engine._remove_die_from_zone(target_player_id, zone, die_id)
		if die_obj.is_empty():
			return []
		if zone == "defense" or zone == "meditation":
			engine._skill_logic().on_zone_dice_consumed(target_player_id, zone, 1, engine.game_state)
		removed.append({
			"zone": zone,
			"die": die_obj.duplicate(true),
		})
	return removed

func _context_attack_owner_id(context: Dictionary) -> int:
	var attack: Dictionary = context.get("attack", {})
	if not attack.is_empty():
		return int(attack.get("attacker", context.get("player_id", 0)))
	return int(context.get("player_id", 0))

func _is_context_player(effect_spec: Dictionary, context: Dictionary) -> bool:
	return int(effect_spec.get("player_id", 0)) == int(context.get("player_id", 0))

func _is_context_opponent(effect_spec: Dictionary, context: Dictionary) -> bool:
	return int(effect_spec.get("player_id", 0)) == int(context.get("opponent_id", 0))

func _is_physical_attack_die_context(effect_spec: Dictionary, context: Dictionary, require_owner: bool = true) -> bool:
	var attack: Dictionary = context.get("attack", {})
	if attack.is_empty():
		return false
	if bool(attack.get("is_virtual", false)):
		return false
	var die_id := int(attack.get("die_id", context.get("die_id", -1)))
	if die_id <= 0:
		return false
	if require_owner and int(effect_spec.get("player_id", 0)) != _context_attack_owner_id(context):
		return false
	return true

func _clear_028_turn_state(p_state: Dictionary):
	p_state.erase("028_turn_block_zone")
	p_state.erase("028_turn_hits_left")
	p_state.erase("028_turn_force_value")

func _clear_A05_turn_state(p_state: Dictionary):
	p_state.erase("A05_turn_block_zone")
	p_state.erase("A05_turn_hits_left")
	p_state.erase("A05_turn_damage_bonus")

func _append_unique_attack_store(engine, player_id: int, artifact_col: int, die_id: int, die_val: int):
	if not engine.game_state.players.has(player_id):
		return
	var artifact_index := artifact_col - 1
	if artifact_index < 0:
		return
	var p_state: Dictionary = engine.game_state.players[player_id]
	if artifact_index >= p_state.artifacts.size():
		return
	var art_state: Dictionary = p_state.artifacts[artifact_index]
	var stored_dice: Array = art_state.get("stored_dice", []).duplicate(true)
	for stored_variant in stored_dice:
		var stored_die: Dictionary = Dictionary(stored_variant)
		if int(stored_die.get("val", 0)) == die_val:
			return
	stored_dice.append({
		"id": die_id,
		"val": die_val,
		"type": "attack",
	})
	art_state["stored_dice"] = stored_dice

func resolve_effect(engine, effect_spec: Dictionary, context: Dictionary = {}) -> Array:
	var events: Array = []
	var card_id := str(effect_spec.get("card_id", ""))
	var slot := str(effect_spec.get("slot", ""))
	var timing_point := str(effect_spec.get("timing_point", ""))
	match "%s|%s|%s" % [card_id, slot, timing_point]:
		"010|right|supply_after":
			if _is_context_player(effect_spec, context) and int(context.get("draw_count", 0)) <= 3:
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(int(effect_spec.get("player_id", 0)), card_id, slot, "trigger", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": int(effect_spec.get("player_id", 0))}
						})
				else:
					var trigger_player_010 := int(effect_spec.get("player_id", 0))
					engine._skill_logic()._deal_true_damage_from(trigger_player_010, engine._other_player_id(trigger_player_010), 3, engine.game_state)
					engine._skill_logic()._heal(trigger_player_010, 2, engine.game_state)
		"009|ultimate|true_damage_before":
			var defender_009 := int(effect_spec.get("player_id", 0))
			var source_009 := int(context.get("source_id", context.get("opponent_id", 0)))
			var damage_009 := int(context.get("damage", 0))
			if _is_context_player(effect_spec, context) and source_009 != defender_009 and damage_009 > 0 and engine._queue_009_true_damage_prompt(defender_009, source_009, damage_009):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "009_true_damage_choice", "player_id": defender_009}
				})
		"011|left|attack_created":
			var defender_011_left := int(effect_spec.get("player_id", 0))
			var attack_index_011 := int(context.get("attack_index", 0))
			var profile_011_left := {
				"allowed_zones": ["meditation"],
				"min_count": 1,
				"max_count": 1,
				"exact_by_zone": {"meditation": 1},
				"max_by_zone": {"meditation": 1},
				"auto_finish_on_max": true,
				"allow_true_sword": true,
				"allow_stored_dice": true,
			}
			if _is_context_opponent(effect_spec, context) and _is_physical_attack_die_context(effect_spec, context, false) and engine.game_state.has("pending_attacks") and attack_index_011 >= 0 and attack_index_011 < engine.game_state.pending_attacks.size() and engine._count_available_effect_cost_choices(defender_011_left, profile_011_left) >= 1:
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(defender_011_left, card_id, slot, "trigger", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": defender_011_left}
						})
				else:
					var selected_011_left: Array = context.get("selected_dice_ids", []).duplicate()
					if selected_011_left.is_empty():
						if engine._queue_effect_cost_selection_prompt(
							defender_011_left,
							card_id,
							"顿悟[灵能屏障]：选择 1 枚冥想骰，将本次攻击伤害减半",
							profile_011_left,
							"timing_effect",
							{
								"effect_spec": effect_spec.duplicate(true),
								"context": context.duplicate(true),
							}
						):
							events.append({
								"type": "prompt_requested",
								"payload": {"kind": "effect_die_selection", "player_id": defender_011_left}
							})
					elif engine._effect_cost_selection_is_valid(defender_011_left, selected_011_left, profile_011_left, true):
						var removed_011_left: Array = engine._consume_selected_cost_entries(defender_011_left, selected_011_left, ["meditation"])
						if removed_011_left.size() == 1 and attack_index_011 < engine.game_state.pending_attacks.size():
							engine.game_state.pending_attacks[attack_index_011]["011_halved"] = true
		"011|right|skill_cost_paid":
			var trigger_player_011 := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context) and int(context.get("consumed_count", 0)) > 0 and not bool(engine.game_state.players[trigger_player_011].get("011_trigger_used", false)):
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_011, card_id, slot, "trigger", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_011}
						})
				else:
					engine._skill_logic()._deal_true_damage_from(trigger_player_011, engine._other_player_id(trigger_player_011), int(context.get("consumed_count", 0)), engine.game_state)
					engine.game_state.players[trigger_player_011]["011_trigger_used"] = true
		"031|left|damage_after":
			var trigger_player_031_left := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context) and engine.game_state.players.has(trigger_player_031_left):
				var artifact_index_031 := int(effect_spec.get("artifact_col", 1)) - 1
				if artifact_index_031 >= 0 and artifact_index_031 < engine.game_state.players[trigger_player_031_left].artifacts.size():
					var art_state_031: Dictionary = engine.game_state.players[trigger_player_031_left].artifacts[artifact_index_031]
					art_state_031["stacks"] = min(int(art_state_031.get("stacks", 0)) + 1, 7)
					var damage_031 := int(context.get("damage", 0))
					if damage_031 > 0:
						events.append_array(engine._skill_logic()._deal_true_damage_from(
							trigger_player_031_left,
							trigger_player_031_left,
							int(art_state_031.get("stacks", 0)),
							engine.game_state
						))
		"013|left|damage_after":
			var trigger_player_013_left := int(effect_spec.get("player_id", 0))
			var profile_013_left := {
				"allowed_zones": ["meditation"],
				"min_count": 2,
				"max_count": 2,
				"exact_by_zone": {"meditation": 2},
				"max_by_zone": {"meditation": 2},
				"auto_finish_on_max": true,
				"allow_true_sword": true,
				"allow_stored_dice": true,
			}
			if _is_physical_attack_die_context(effect_spec, context) and engine._count_available_effect_cost_choices(trigger_player_013_left, profile_013_left) >= 2:
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_013_left, card_id, slot, "trigger", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_013_left}
						})
				else:
					var selected_013_left: Array = context.get("selected_dice_ids", []).duplicate()
					if selected_013_left.is_empty():
						if engine._queue_effect_cost_selection_prompt(
							trigger_player_013_left,
							card_id,
							"鸣雷[电刑]：选择 2 枚冥想骰，依次发起 1、2、3 点虚拟攻击",
							profile_013_left,
							"timing_effect",
							{
								"effect_spec": effect_spec.duplicate(true),
								"context": context.duplicate(true),
							}
						):
							events.append({
								"type": "prompt_requested",
								"payload": {"kind": "effect_die_selection", "player_id": trigger_player_013_left}
							})
					elif engine._effect_cost_selection_is_valid(trigger_player_013_left, selected_013_left, profile_013_left, true):
						var removed_013_left: Array = engine._consume_selected_cost_entries(trigger_player_013_left, selected_013_left, ["meditation"])
						if removed_013_left.size() == 2:
							engine._skill_logic()._queue_virtual_attacks(trigger_player_013_left, [{"dmg": 1}, {"dmg": 2}, {"dmg": 3}], engine.game_state)
		"013|right|attack_blocked":
			var trigger_player_013_right := int(effect_spec.get("player_id", 0))
			var move_count_013: int = min(2, engine.game_state.players[trigger_player_013_right].dice.meditation.size())
			if _is_physical_attack_die_context(effect_spec, context) and move_count_013 > 0:
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_013_right, card_id, slot, "trigger", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_013_right}
						})
				else:
					var selected_013_right: Array = context.get("selected_dice_ids", []).duplicate()
					var profile_013_right := {
						"allowed_zones": ["meditation"],
						"min_count": 1,
						"max_count": move_count_013,
						"max_by_zone": {"meditation": move_count_013},
						"auto_finish_on_max": false,
					}
					if selected_013_right.is_empty():
						if engine._queue_effect_cost_selection_prompt(
							trigger_player_013_right,
							card_id,
							"鸣雷[雷暴]：选择 1 至 2 枚冥想骰，将其移动到攻击区",
							profile_013_right,
							"timing_effect",
							{
								"effect_spec": effect_spec.duplicate(true),
								"context": context.duplicate(true),
							}
						):
							events.append({
								"type": "prompt_requested",
								"payload": {"kind": "effect_die_selection", "player_id": trigger_player_013_right}
							})
					elif engine._effect_cost_selection_is_valid(trigger_player_013_right, selected_013_right, profile_013_right, true):
						for die_id_013_variant in selected_013_right:
							engine._move_die_to_zone(trigger_player_013_right, int(die_id_013_variant), "attack")
		"A08|left|damage_after":
			var trigger_player_A08_left := int(effect_spec.get("player_id", 0))
			var profile_A08_left := {
				"allowed_zones": ["meditation"],
				"min_count": 2,
				"max_count": 2,
				"exact_by_zone": {"meditation": 2},
				"max_by_zone": {"meditation": 2},
				"auto_finish_on_max": true,
				"allow_true_sword": true,
				"allow_stored_dice": true,
			}
			if _is_physical_attack_die_context(effect_spec, context) and engine._count_available_effect_cost_choices(trigger_player_A08_left, profile_A08_left) >= 2:
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_A08_left, card_id, slot, "trigger", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_A08_left}
						})
				else:
					var selected_A08_left: Array = context.get("selected_dice_ids", []).duplicate()
					if selected_A08_left.is_empty():
						if engine._queue_effect_cost_selection_prompt(
							trigger_player_A08_left,
							card_id,
							"灵界鸣雷[电刑]：选择 2 枚冥想骰，依次发起 1、3、6 点虚拟攻击",
							profile_A08_left,
							"timing_effect",
							{
								"effect_spec": effect_spec.duplicate(true),
								"context": context.duplicate(true),
							}
						):
							events.append({
								"type": "prompt_requested",
								"payload": {"kind": "effect_die_selection", "player_id": trigger_player_A08_left}
							})
					elif engine._effect_cost_selection_is_valid(trigger_player_A08_left, selected_A08_left, profile_A08_left, true):
						var removed_A08_left: Array = engine._consume_selected_cost_entries(trigger_player_A08_left, selected_A08_left, ["meditation"])
						if removed_A08_left.size() == 2:
							engine._skill_logic()._queue_virtual_attacks(trigger_player_A08_left, [{"dmg": 1}, {"dmg": 3}, {"dmg": 6}], engine.game_state)
		"A08|right|attack_blocked":
			var trigger_player_A08_right := int(effect_spec.get("player_id", 0))
			var move_count_A08: int = min(2, engine.game_state.players[trigger_player_A08_right].dice.meditation.size())
			if _is_physical_attack_die_context(effect_spec, context) and move_count_A08 > 0:
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_A08_right, card_id, slot, "trigger", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_A08_right}
						})
				else:
					var selected_A08_right: Array = context.get("selected_dice_ids", []).duplicate()
					var profile_A08_right := {
						"allowed_zones": ["meditation"],
						"min_count": 1,
						"max_count": move_count_A08,
						"max_by_zone": {"meditation": move_count_A08},
						"auto_finish_on_max": false,
					}
					if selected_A08_right.is_empty():
						if engine._queue_effect_cost_selection_prompt(
							trigger_player_A08_right,
							card_id,
							"灵界鸣雷[雷暴]：选择 1 至 2 枚冥想骰，将其移动到攻击区",
							profile_A08_right,
							"timing_effect",
							{
								"effect_spec": effect_spec.duplicate(true),
								"context": context.duplicate(true),
							}
						):
							events.append({
								"type": "prompt_requested",
								"payload": {"kind": "effect_die_selection", "player_id": trigger_player_A08_right}
							})
					elif engine._effect_cost_selection_is_valid(trigger_player_A08_right, selected_A08_right, profile_A08_right, true):
						for die_id_A08_variant in selected_A08_right:
							engine._move_die_to_zone(trigger_player_A08_right, int(die_id_A08_variant), "attack")
		"019|left|damage_after":
			var trigger_player_019 := int(effect_spec.get("player_id", 0))
			if _is_physical_attack_die_context(effect_spec, context) and int(context.get("damage", 0)) > 0 and int(engine.game_state.players[trigger_player_019].get("019_used", 0)) == 0:
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_019, card_id, slot, "trigger", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_019}
						})
				else:
					engine.game_state.players[trigger_player_019]["019_used"] = 1
					engine.game_state.players[trigger_player_019]["free_dust_rise"] = int(engine.game_state.players[trigger_player_019].get("free_dust_rise", 0)) + 1
		"022|right|attack_created":
			var trigger_player_022 := int(effect_spec.get("player_id", 0))
			var p_state_022: Dictionary = engine.game_state.players[trigger_player_022]
			var attack_index_022 := int(context.get("attack_index", 0))
			if _is_physical_attack_die_context(effect_spec, context) and int(p_state_022.artifacts[0].get("stacks", 0)) > 0 and attack_index_022 >= 0 and engine.game_state.has("pending_attacks") and attack_index_022 < engine.game_state.pending_attacks.size():
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_022, card_id, slot, "trigger", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_022}
						})
				elif engine._queue_022_attack_choice_prompt(trigger_player_022, attack_index_022):
					events.append({
						"type": "prompt_requested",
						"payload": {"kind": "022_attack_choice", "player_id": trigger_player_022}
					})
		"014|left|dust_rise_activate":
			if engine._queue_014_activation_prompt_cn(int(effect_spec.get("player_id", 0)), "left"):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "014_activation", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"014|right|dust_rise_activate":
			if engine._queue_014_activation_prompt_cn(int(effect_spec.get("player_id", 0)), "right"):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "014_activation", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"020|left|dust_rise_activate", "020|right|dust_rise_activate", "A04|left|dust_rise_activate", "A04|right|dust_rise_activate":
			var trigger_player_020 := int(effect_spec.get("player_id", 0))
			if engine.game_state.players.has(trigger_player_020):
				engine.game_state.players[trigger_player_020].artifacts[1]["stacks"] = 2
		"028|left|dust_rise_activate":
			var trigger_player_028_left := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context):
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_028_left, card_id, slot, "activation", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_028_left}
						})
				else:
					var p_state_028_left: Dictionary = engine.game_state.players[trigger_player_028_left]
					p_state_028_left["028_turn_block_zone"] = "meditation"
					p_state_028_left["028_turn_hits_left"] = 2
					p_state_028_left["028_turn_force_value"] = 6
		"028|right|dust_rise_activate":
			var trigger_player_028_right := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context):
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_028_right, card_id, slot, "activation", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_028_right}
						})
				else:
					var p_state_028_right: Dictionary = engine.game_state.players[trigger_player_028_right]
					p_state_028_right["028_turn_block_zone"] = "attack"
					p_state_028_right["028_turn_hits_left"] = 2
					p_state_028_right["028_turn_force_value"] = 6
		"A05|left|dust_rise_activate":
			var trigger_player_A05_left := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context):
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_A05_left, card_id, slot, "activation", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_A05_left}
						})
				else:
					var p_state_A05_left: Dictionary = engine.game_state.players[trigger_player_A05_left]
					p_state_A05_left["A05_turn_block_zone"] = "meditation"
					p_state_A05_left["A05_turn_hits_left"] = 2
					p_state_A05_left["A05_turn_damage_bonus"] = 3
		"A05|right|dust_rise_activate":
			var trigger_player_A05_right := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context):
				if not bool(context.get("confirmed", false)):
					if engine._queue_effect_confirmation_prompt(trigger_player_A05_right, card_id, slot, "activation", "timing_effect", {
						"effect_spec": effect_spec.duplicate(true),
						"context": context.duplicate(true),
					}):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_confirmation", "player_id": trigger_player_A05_right}
						})
				else:
					var p_state_A05_right: Dictionary = engine.game_state.players[trigger_player_A05_right]
					p_state_A05_right["A05_turn_block_zone"] = "attack"
					p_state_A05_right["A05_turn_hits_left"] = 2
					p_state_A05_right["A05_turn_damage_bonus"] = 3
		"016|left|dust_rise_activate":
			if engine._queue_016_activation_prompt_cn(int(effect_spec.get("player_id", 0))):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "016_activation", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"017|left|reroll_end":
			if _is_context_opponent(effect_spec, context) and engine._queue_017_veil_prompt_cn(int(effect_spec.get("player_id", 0))):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "017_veil", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"013|right|reroll_end":
			var trigger_player_013_reroll := int(effect_spec.get("player_id", 0))
			if _is_context_opponent(effect_spec, context):
				engine.game_state["reroll_override_pending_player_id"] = trigger_player_013_reroll
		"034|left|dust_rise_activate", "034|right|dust_rise_activate", "A03|left|dust_rise_activate", "A03|right|dust_rise_activate":
			var trigger_player_034_setup := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context) and engine._queue_034_store_setup_prompt(trigger_player_034_setup, card_id, slot, []):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "034_store_setup", "player_id": trigger_player_034_setup}
				})
		"034|right|attack_created", "A03|right|attack_created":
			var trigger_player_034_attack := int(effect_spec.get("player_id", 0))
			var attack_034: Dictionary = context.get("attack", {}).duplicate(true)
			var trigger_value_034_attack := int(attack_034.get("die_val", context.get("die_val", 0)))
			if _is_context_opponent(effect_spec, context) and _is_physical_attack_die_context(effect_spec, context, false) and trigger_value_034_attack > 0 and engine._queue_034_cancel_prompt_cn(trigger_player_034_attack, card_id, "attack", trigger_value_034_attack, {
				"attack": attack_034.duplicate(true),
			}):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "034_cancel_choice", "player_id": trigger_player_034_attack}
				})
		"034|right|defense_check", "A03|right|defense_check":
			var trigger_player_034_defense := int(effect_spec.get("player_id", 0))
			var defense_value_034 := int(context.get("defend_die_val", 0))
			if _is_context_opponent(effect_spec, context) and str(context.get("defense_zone", "")) == "defense" and defense_value_034 > 0 and engine._queue_034_cancel_prompt_cn(trigger_player_034_defense, card_id, "defense", defense_value_034, {
				"defender_id": int(context.get("player_id", 0)),
				"defend_dice_id": int(context.get("defend_dice_id", -1)),
				"defend_selection": context.get("defend_selection", context.get("defend_dice_id", -1)),
				"attack": context.get("attack", {}).duplicate(true),
			}):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "034_cancel_choice", "player_id": trigger_player_034_defense}
				})
		"032|left|main_phase_end":
			if _is_context_player(effect_spec, context) and engine._queue_032_declare_zone_prompt(int(effect_spec.get("player_id", 0))):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "032_declare_zone", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"001|right|damage_after":
			var damage := int(context.get("damage", 0))
			if _is_physical_attack_die_context(effect_spec, context) and damage > 0:
				events.append_array(_resolve_001_raincut(engine, effect_spec, context))
		"028|left|damage_after", "028|right|damage_after":
			var trigger_player_028_damage := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context) and _is_physical_attack_die_context(effect_spec, context) and int(context.get("damage", 0)) > 0:
				var p_state_028_damage: Dictionary = engine.game_state.players[trigger_player_028_damage]
				if int(p_state_028_damage.get("028_turn_hits_left", 0)) > 0:
					var hits_left_028: int = max(int(p_state_028_damage.get("028_turn_hits_left", 0)) - 1, 0)
					p_state_028_damage["028_turn_hits_left"] = hits_left_028
					if hits_left_028 <= 0:
						p_state_028_damage["force_end_main"] = true
		"A05|left|damage_after", "A05|right|damage_after":
			var trigger_player_A05_damage := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context) and _is_physical_attack_die_context(effect_spec, context) and int(context.get("damage", 0)) > 0:
				var p_state_A05_damage: Dictionary = engine.game_state.players[trigger_player_A05_damage]
				if int(p_state_A05_damage.get("A05_turn_hits_left", 0)) > 0:
					var hits_left_A05: int = max(int(p_state_A05_damage.get("A05_turn_hits_left", 0)) - 1, 0)
					p_state_A05_damage["A05_turn_hits_left"] = hits_left_A05
					if hits_left_A05 <= 0:
						p_state_A05_damage["force_end_main"] = true
		"A06|left|damage_after":
			var trigger_player_A06_left := int(effect_spec.get("player_id", 0))
			if _is_context_player(effect_spec, context) and _is_physical_attack_die_context(effect_spec, context) and int(context.get("damage", 0)) > 0:
				var attack_A06: Dictionary = context.get("attack", {}).duplicate(true)
				var die_id_A06 := int(attack_A06.get("die_id", context.get("die_id", 0)))
				var die_val_A06 := int(attack_A06.get("die_val", context.get("die_val", 0)))
				if die_id_A06 > 0 and die_val_A06 > 0:
					_append_unique_attack_store(engine, trigger_player_A06_left, int(effect_spec.get("artifact_col", 1)), die_id_A06, die_val_A06)
		"004|right|attack_blocked":
			if _is_physical_attack_die_context(effect_spec, context):
				events.append_array(_resolve_004_fengmang_cn(engine, effect_spec, context))
		"025|right|attack_blocked":
			var attack_val := int(context.get("attack", {}).get("die_val", context.get("attack_val", 0)))
			if _is_physical_attack_die_context(effect_spec, context) and engine._queue_025_block_prompt_cn(int(effect_spec.get("player_id", 0)), attack_val):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "025_block", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"026|left|reroll_end":
			if _is_context_player(effect_spec, context) and engine._queue_026_reroll_end_prompt(int(effect_spec.get("player_id", 0))):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "026_reroll_end", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"026|right|skill_cost_paid":
			if _is_context_player(effect_spec, context) and int(context.get("consumed_count", 0)) > 0 and engine._queue_026_pressure_prompt(int(effect_spec.get("player_id", 0))):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "026_pressure", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"029|right|dust_rise_activate":
			if engine._queue_029_intervention_prompt(int(effect_spec.get("player_id", 0)), []):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "029_intervention", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"031|right|dust_rise_activate":
			var player_id_031 := int(effect_spec.get("player_id", 0))
			var col_idx_031 := int(effect_spec.get("artifact_col", 1))
			var art_state_031: Dictionary = engine.game_state.players[player_id_031].artifacts[col_idx_031 - 1]
			var total_required_031: int = max(int(art_state_031.get("stacks", 0)) - 1, 0)
			art_state_031["stacks"] = total_required_031
			if total_required_031 > 0:
				if engine._queue_031_purge_prompt_cn(player_id_031, total_required_031, []):
					events.append({
						"type": "prompt_requested",
						"payload": {"kind": "031_purge", "player_id": player_id_031}
					})
				else:
					events.append_array(engine._finalize_031_purge_prompt(player_id_031, total_required_031, []))
		"035|left|main_phase_start":
			if _is_context_player(effect_spec, context) and engine._queue_035_burn_prompt_cn(int(effect_spec.get("player_id", 0)), 2, []):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "035_burn", "player_id": int(effect_spec.get("player_id", 0))}
				})
		"028|left|turn_end", "028|right|turn_end":
			if _is_context_player(effect_spec, context):
				_clear_028_turn_state(engine.game_state.players[int(effect_spec.get("player_id", 0))])
		"A05|left|turn_end", "A05|right|turn_end":
			if _is_context_player(effect_spec, context):
				_clear_A05_turn_state(engine.game_state.players[int(effect_spec.get("player_id", 0))])
		"A02|right|supply_after":
			if _is_context_player(effect_spec, context) and int(context.get("draw_count", 0)) <= 3 and engine._queue_A02_supply_prompt_cn(int(effect_spec.get("player_id", 0))):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "A02_supply", "player_id": int(effect_spec.get("player_id", 0))}
				})
	return events

func resolve_startup(engine, player_id: int, card_id: String, side: String, consumed_vals: Array, context: Dictionary = {}) -> Array:
	var events: Array = []
	if not bool(context.get("confirmed", false)):
		if engine._queue_effect_confirmation_prompt(player_id, card_id, side, "startup", "startup", {
			"consumed_vals": consumed_vals.duplicate(),
			"context": context.duplicate(true),
		}):
			return [{
				"type": "prompt_requested",
				"payload": {"kind": "effect_confirmation", "player_id": player_id}
			}]
	var consumed_by_zone: Dictionary = context.get("consumed_by_zone", {}).duplicate(true)
	var consumed_count := int(context.get("consumed_count", consumed_vals.size()))
	match "%s|%s" % [card_id, side]:
		"001|left":
			var opp_id: int = engine._other_player_id(player_id)
			var discard_count: int = min(consumed_vals.size(), 3)
			var available_001_left: int = min(discard_count, engine.game_state.players[opp_id].dice.defense.size())
			if available_001_left > 0:
				var selected_001_left: Array = context.get("selected_dice_ids", []).duplicate()
				var profile_001_left := {
					"allowed_zones": ["defense"],
					"min_count": available_001_left,
					"max_count": available_001_left,
					"exact_by_zone": {"defense": available_001_left},
					"max_by_zone": {"defense": available_001_left},
					"auto_finish_on_max": true,
				}
				if selected_001_left.is_empty():
					if engine._queue_effect_target_selection_prompt(
						player_id,
						opp_id,
						card_id,
						"雨切[中央突破]：选择对方要弃置的防御骰",
						profile_001_left,
						"startup",
						{
							"player_id": player_id,
							"card_id": card_id,
							"side": side,
							"consumed_vals": consumed_vals.duplicate(),
							"context": context.duplicate(true),
						}
					):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_target_selection", "player_id": player_id}
						})
						return events
				elif engine._effect_target_selection_is_valid(opp_id, selected_001_left, profile_001_left, true):
					_remove_selected_target_dice(engine, opp_id, selected_001_left, ["defense"])
			if consumed_vals.size() == 3:
				engine.game_state.players[player_id]["001_unblockable"] = true
		"002|right":
			if consumed_vals.size() == 3:
				var new_dice: Array = []
				for _i in range(4):
					new_dice.append(randi() % 6 + 1)
				new_dice.sort()
				engine._skill_logic()._add_die_to_zone(engine.game_state.players[player_id], "attack", int(new_dice[0]), engine.game_state)
				engine._skill_logic()._add_die_to_zone(engine.game_state.players[player_id], "attack", int(new_dice[3]), engine.game_state)
				engine._skill_logic()._add_die_to_zone(engine.game_state.players[player_id], "defense", int(new_dice[1]), engine.game_state)
				engine._skill_logic()._add_die_to_zone(engine.game_state.players[player_id], "defense", int(new_dice[2]), engine.game_state)
				engine.game_state.players[player_id]["002_dmg_buff"] = int(engine.game_state.players[player_id].get("002_dmg_buff", 0)) + 1
		"007|left":
			if int(consumed_by_zone.get("defense", 0)) > 0 and int(consumed_by_zone.get("attack", 0)) > 0 and int(consumed_by_zone.get("meditation", 0)) > 0:
				var opp_007_left: int = engine._other_player_id(player_id)
				var exact_by_zone_007_left := {}
				var allowed_zones_007_left: Array = []
				for zone_007_left in ["defense", "attack", "meditation"]:
					if engine.game_state.players[opp_007_left].dice[zone_007_left].size() > 0:
						exact_by_zone_007_left[zone_007_left] = 1
						allowed_zones_007_left.append(zone_007_left)
				if not exact_by_zone_007_left.is_empty():
					var selected_007_left: Array = context.get("selected_dice_ids", []).duplicate()
					var profile_007_left := {
						"allowed_zones": allowed_zones_007_left.duplicate(),
						"min_count": exact_by_zone_007_left.size(),
						"max_count": exact_by_zone_007_left.size(),
						"exact_by_zone": exact_by_zone_007_left.duplicate(true),
						"max_by_zone": exact_by_zone_007_left.duplicate(true),
						"auto_finish_on_max": true,
					}
					if selected_007_left.is_empty():
						if engine._queue_effect_target_selection_prompt(
							player_id,
							opp_007_left,
							card_id,
							"主宰[战争横扫]：选择对方要弃置的攻击、防御、冥想骰",
							profile_007_left,
							"startup",
							{
								"player_id": player_id,
								"card_id": card_id,
								"side": side,
								"consumed_vals": consumed_vals.duplicate(),
								"context": context.duplicate(true),
							}
						):
							events.append({
								"type": "prompt_requested",
								"payload": {"kind": "effect_target_selection", "player_id": player_id}
							})
							return events
					elif engine._effect_target_selection_is_valid(opp_007_left, selected_007_left, profile_007_left, true):
						_remove_selected_target_dice(engine, opp_007_left, selected_007_left, allowed_zones_007_left)
				engine._skill_logic()._deal_true_damage_from(player_id, opp_007_left, int(floor(float(_sum_values(consumed_vals)) / 2.0)), engine.game_state)
		"004|left":
			var art_state: Dictionary = engine.game_state.players[player_id].artifacts[0]
			art_state["stacks"] = min(int(art_state.get("stacks", 0)) + 1, 3)
		"007|right":
			if consumed_count == 4 and _consumed_single_zone(consumed_by_zone):
				var opp_007_right: int = engine._other_player_id(player_id)
				var target_zone_007 := _first_consumed_zone(consumed_by_zone)
				if target_zone_007 != "":
					var available_007_right: int = min(4, engine.game_state.players[opp_007_right].dice[target_zone_007].size())
					if available_007_right > 0:
						var selected_007_right: Array = context.get("selected_dice_ids", []).duplicate()
						var profile_007_right := {
							"allowed_zones": [target_zone_007],
							"min_count": available_007_right,
							"max_count": available_007_right,
							"exact_by_zone": {target_zone_007: available_007_right},
							"max_by_zone": {target_zone_007: available_007_right},
							"auto_finish_on_max": true,
						}
						if selected_007_right.is_empty():
							if engine._queue_effect_target_selection_prompt(
								player_id,
								opp_007_right,
								card_id,
								"主宰[震荡斩击]：选择对方要弃置的同区域能力骰",
								profile_007_right,
								"startup",
								{
									"player_id": player_id,
									"card_id": card_id,
									"side": side,
									"consumed_vals": consumed_vals.duplicate(),
									"context": context.duplicate(true),
								}
							):
								events.append({
									"type": "prompt_requested",
									"payload": {"kind": "effect_target_selection", "player_id": player_id}
								})
								return events
						elif engine._effect_target_selection_is_valid(opp_007_right, selected_007_right, profile_007_right, true):
							_remove_selected_target_dice(engine, opp_007_right, selected_007_right, [target_zone_007])
					engine._skill_logic()._deal_true_damage_from(player_id, opp_007_right, int(floor(float(_sum_values(consumed_vals)) / 2.0)), engine.game_state)
		"011|left":
			if int(consumed_by_zone.get("defense", 0)) > 0:
				engine._skill_logic()._add_random_dice(engine.game_state.players[player_id], "meditation", int(consumed_by_zone.get("defense", 0)) * 2, engine.game_state)
		"011|right":
			if int(consumed_by_zone.get("attack", 0)) > 0:
				engine._skill_logic()._add_random_dice(engine.game_state.players[player_id], "meditation", int(consumed_by_zone.get("attack", 0)) * 2, engine.game_state)
		"005|left":
			events.append_array(_queue_005_shadow_strike_cn(engine, player_id))
		"005|right":
			engine._skill_logic()._add_random_dice(engine.game_state.players[player_id], "defense", 2, engine.game_state)
			engine._skill_logic()._add_random_dice(engine.game_state.players[player_id], "meditation", 1, engine.game_state)
		"008|right":
			var defense_available_008: int = min(2, engine.game_state.players[player_id].dice.defense.size())
			if defense_available_008 > 0:
				var selected_008_right: Array = context.get("selected_dice_ids", []).duplicate()
				var profile_008_right := {
					"allowed_zones": ["defense"],
					"min_count": defense_available_008,
					"max_count": defense_available_008,
					"exact_by_zone": {"defense": defense_available_008},
					"max_by_zone": {"defense": defense_available_008},
					"auto_finish_on_max": true,
				}
				if selected_008_right.is_empty():
					if engine._queue_effect_cost_selection_prompt(
						player_id,
						card_id,
						"铁壁[王家之拳]：选择要弃置的防御骰",
						profile_008_right,
						"startup",
						{
							"player_id": player_id,
							"card_id": card_id,
							"side": side,
							"consumed_vals": consumed_vals.duplicate(),
							"context": context.duplicate(true),
						}
					):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_die_selection", "player_id": player_id}
						})
						return events
				elif engine._effect_cost_selection_is_valid(player_id, selected_008_right, profile_008_right, true):
					var removed_008_right: Array = _consume_selected_player_dice(engine, player_id, selected_008_right, ["defense"])
					var missing_008_right: int = 2 - removed_008_right.size()
					if missing_008_right > 0:
						engine._skill_logic()._deal_true_damage_from(player_id, player_id, 2 * missing_008_right, engine.game_state)
					engine._skill_logic()._add_random_dice(engine.game_state.players[player_id], "defense", 4, engine.game_state)
					engine.game_state.players[player_id]["008_dmg_buff"] = 1
			else:
				engine._skill_logic()._deal_true_damage_from(player_id, player_id, 4, engine.game_state)
				engine._skill_logic()._add_random_dice(engine.game_state.players[player_id], "defense", 4, engine.game_state)
				engine.game_state.players[player_id]["008_dmg_buff"] = 1
		"016|right":
			events.append_array(_queue_016_sacrifice_choice_cn(engine, player_id))
		"019|right":
			if consumed_count > 0 and engine._queue_019_choice_prompt_cn(player_id, consumed_count):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "019_choice", "player_id": player_id}
				})
			else:
				events.append_array(engine._finalize_019_choice(player_id))
		"017|right":
			if int(consumed_by_zone.get("meditation", 0)) > 0:
				engine._skill_logic()._add_random_dice(engine.game_state.players[player_id], "attack", int(consumed_by_zone.get("meditation", 0)), engine.game_state)
		"022|left":
			if consumed_count > 0 and (consumed_count == 1 or _is_sequential_values(consumed_vals)):
				var art_state_022: Dictionary = engine.game_state.players[player_id].artifacts[0]
				art_state_022["stacks"] = min(int(art_state_022.get("stacks", 0)) + consumed_count, 6)
		"023|left":
			if consumed_vals.size() > 0 and engine._queue_023_fear_response_prompt(player_id, int(consumed_vals[0])):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "023_fear_response", "player_id": engine._other_player_id(player_id)}
				})
		"023|right":
			if engine._queue_023_resonance_die_prompt(player_id):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "023_resonance_die", "player_id": player_id}
				})
		"032|right":
			engine._skill_logic()._add_random_dice(engine.game_state.players[player_id], "meditation", 2, engine.game_state)
		"035|right":
			events.append_array(_queue_035_zone_reroll_cn(engine, player_id))
	return events

func _sum_values(values: Array) -> int:
	var total := 0
	for value in values:
		total += int(value)
	return total

func _consumed_single_zone(consumed_by_zone: Dictionary) -> bool:
	var non_zero := 0
	for zone in ["defense", "attack", "meditation"]:
		if int(consumed_by_zone.get(zone, 0)) > 0:
			non_zero += 1
	return non_zero == 1

func _first_consumed_zone(consumed_by_zone: Dictionary) -> String:
	for zone in ["defense", "attack", "meditation"]:
		if int(consumed_by_zone.get(zone, 0)) > 0:
			return zone
	return ""

func _is_sequential_values(values: Array) -> bool:
	if values.size() <= 1:
		return true
	var sorted_values: Array = values.duplicate()
	sorted_values.sort()
	for i in range(1, sorted_values.size()):
		if int(sorted_values[i]) != int(sorted_values[i - 1]) + 1:
			return false
	return true

func resolve_ultimate(engine, player_id: int, card_id: String, consumed_vals: Array, context: Dictionary = {}) -> Array:
	var events: Array = []
	if card_id == "036":
		var missing_036: Array = engine._get_036_missing_values()
		if not missing_036.is_empty():
			engine._append_history("ultimate_unavailable", {
				"player_id": player_id,
				"card_id": card_id,
				"missing_values": missing_036.duplicate(),
			})
			return events
	if not bool(context.get("confirmed", false)):
		if engine._queue_effect_confirmation_prompt(player_id, card_id, "ultimate", "ultimate", "ultimate", {
			"consumed_vals": consumed_vals.duplicate(),
			"context": context.duplicate(true),
		}):
			return [{
				"type": "prompt_requested",
				"payload": {"kind": "effect_confirmation", "player_id": player_id}
			}]
	if card_id == "018":
		return engine._start_018_forced_ultimate(player_id)
	var p_state: Dictionary = engine.game_state.players[player_id]
	var opp_id: int = engine._other_player_id(player_id)
	var opp_state: Dictionary = engine.game_state.players[opp_id]
	var art_state: Dictionary = p_state.artifacts[2]
	var resolved_consumed_vals: Array = consumed_vals.duplicate()
	var resolved_context: Dictionary = context.duplicate(true)
	if card_id == "006" and resolved_consumed_vals.size() != 1:
		var selected_cost_006: Array = resolved_context.get("selected_dice_ids", []).duplicate(true)
		var cost_profile_006 := {
			"allowed_zones": ["attack"],
			"min_count": 1,
			"max_count": 1,
			"exact_by_zone": {"attack": 1},
			"max_by_zone": {"attack": 1},
			"auto_finish_on_max": true,
			"allow_true_sword": true,
		}
		if selected_cost_006.is_empty():
			if engine._queue_effect_cost_selection_prompt(
				player_id,
				card_id,
				"完杀[零时枭首]：选择 1 枚攻击骰作为必杀消耗",
				cost_profile_006,
				"ultimate",
				{
					"player_id": player_id,
					"card_id": card_id,
					"consumed_vals": [],
					"context": context.duplicate(true),
				}
			):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "effect_die_selection", "player_id": player_id}
				})
			return events
		if not engine._effect_cost_selection_is_valid(player_id, selected_cost_006, cost_profile_006, true):
			if engine._queue_effect_cost_selection_prompt(
				player_id,
				card_id,
				"完杀[零时枭首]：选择 1 枚攻击骰作为必杀消耗",
				cost_profile_006,
				"ultimate",
				{
					"player_id": player_id,
					"card_id": card_id,
					"consumed_vals": [],
					"context": context.duplicate(true),
				}
			):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "effect_die_selection", "player_id": player_id}
				})
			return events
		var removed_cost_006: Array = engine._consume_selected_cost_entries(player_id, selected_cost_006, ["attack"])
		if removed_cost_006.size() != 1:
			if engine._queue_effect_cost_selection_prompt(
				player_id,
				card_id,
				"完杀[零时枭首]：选择 1 枚攻击骰作为必杀消耗",
				cost_profile_006,
				"ultimate",
				{
					"player_id": player_id,
					"card_id": card_id,
					"consumed_vals": [],
					"context": context.duplicate(true),
				}
			):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "effect_die_selection", "player_id": player_id}
				})
			return events
		resolved_consumed_vals.append(int(removed_cost_006[0].get("die", {}).get("val", 0)))
		resolved_context.erase("selected_dice_ids")
	if card_id == "036":
		art_state["active"] = false
		art_state["charge"] = 0
		p_state["ultimate_used"] = true
		if engine._queue_036_keep_prompt(player_id, 1, {}):
			events.append({
				"type": "prompt_requested",
				"payload": {"kind": "036_keep_choice", "player_id": player_id}
			})
		return events
	if card_id == "006":
		art_state["active"] = false
		art_state["charge"] = 0
		p_state["ultimate_used"] = true
		var x_006 := int(resolved_consumed_vals[0])
		var available_006: int = min(x_006, opp_state.dice.defense.size())
		if available_006 > 0:
			var selected_006: Array = resolved_context.get("selected_dice_ids", []).duplicate()
			var profile_006 := {
				"allowed_zones": ["defense"],
				"min_count": available_006,
				"max_count": available_006,
				"exact_by_zone": {"defense": available_006},
				"max_by_zone": {"defense": available_006},
				"auto_finish_on_max": true,
			}
			if selected_006.is_empty():
				if engine._queue_effect_target_selection_prompt(
					player_id,
					opp_id,
					card_id,
					"完杀[零时枭首]：选择对方要弃置的防御骰",
					profile_006,
					"ultimate",
					{
						"player_id": player_id,
						"card_id": card_id,
						"consumed_vals": resolved_consumed_vals.duplicate(),
						"context": resolved_context.duplicate(true),
					}
				):
					events.append({
						"type": "prompt_requested",
						"payload": {"kind": "effect_target_selection", "player_id": player_id}
					})
					return events
			elif engine._effect_target_selection_is_valid(opp_id, selected_006, profile_006, true):
				_remove_selected_target_dice(engine, opp_id, selected_006, ["defense"])
		if opp_state.dice.defense.size() > 0:
			engine._skill_logic()._add_random_dice(p_state, "attack", x_006, engine.game_state)
		return events
	art_state["active"] = false
	art_state["charge"] = 0
	p_state["ultimate_used"] = true
	match card_id:
		"003":
			var self_discard_counts: Dictionary = context.get("self_discard_counts", {}).duplicate(true)
			if self_discard_counts.is_empty():
				self_discard_counts = {
					"attack": p_state.dice.attack.size(),
					"defense": p_state.dice.defense.size(),
					"meditation": p_state.dice.meditation.size(),
				}
				p_state.dice.attack.clear()
				p_state.dice.defense.clear()
				p_state.dice.meditation.clear()
			var required_by_zone_003 := {}
			var allowed_zones_003: Array = []
			var total_self_removed_003 := 0
			for zone_003 in ["attack", "defense", "meditation"]:
				var self_count_003: int = int(self_discard_counts.get(zone_003, 0))
				total_self_removed_003 += self_count_003
				var required_003: int = min(self_count_003, opp_state.dice[zone_003].size())
				if required_003 > 0:
					required_by_zone_003[zone_003] = required_003
					allowed_zones_003.append(zone_003)
			var total_target_removed_003 := 0
			if not required_by_zone_003.is_empty():
				var selected_003: Array = context.get("opponent_selected_dice_ids", []).duplicate()
				var total_required_003 := 0
				for zone_required_003_variant in required_by_zone_003.keys():
					var zone_required_003: String = str(zone_required_003_variant)
					total_required_003 += int(required_by_zone_003.get(zone_required_003, 0))
				var profile_003 := {
					"allowed_zones": allowed_zones_003.duplicate(),
					"min_count": total_required_003,
					"max_count": total_required_003,
					"exact_by_zone": required_by_zone_003.duplicate(true),
					"max_by_zone": required_by_zone_003.duplicate(true),
					"auto_finish_on_max": true,
				}
				if selected_003.is_empty():
					if engine._queue_effect_target_selection_prompt(
						player_id,
						opp_id,
						card_id,
						"明镜[斩神剑]：选择对方要弃置的能力骰",
						profile_003,
						"ultimate",
						{
							"player_id": player_id,
							"card_id": card_id,
							"consumed_vals": consumed_vals.duplicate(),
							"selected_ids_key": "opponent_selected_dice_ids",
							"context": context.merged({
								"self_discard_counts": self_discard_counts.duplicate(true),
							}, true),
						}
					):
						events.append({
							"type": "prompt_requested",
							"payload": {"kind": "effect_target_selection", "player_id": player_id}
						})
						return events
				elif engine._effect_target_selection_is_valid(opp_id, selected_003, profile_003, true):
					var removed_003: Array = _remove_selected_target_dice(engine, opp_id, selected_003, allowed_zones_003)
					total_target_removed_003 = removed_003.size()
			var total: int = total_self_removed_003 + total_target_removed_003
			engine._skill_logic()._deal_true_damage_from(player_id, opp_id, total, engine.game_state)
			engine._skill_logic()._add_random_dice(p_state, "defense", 3, engine.game_state)
		"006":
			if consumed_vals.size() == 1:
				var x := int(consumed_vals[0])
				var available_006: int = min(x, opp_state.dice.defense.size())
				if available_006 > 0:
					var selected_006: Array = context.get("selected_dice_ids", []).duplicate()
					var profile_006 := {
						"allowed_zones": ["defense"],
						"min_count": available_006,
						"max_count": available_006,
						"exact_by_zone": {"defense": available_006},
						"max_by_zone": {"defense": available_006},
						"auto_finish_on_max": true,
					}
					if selected_006.is_empty():
						if engine._queue_effect_target_selection_prompt(
							player_id,
							opp_id,
							card_id,
							"完杀[零时枭首]：选择对方要弃置的防御骰",
							profile_006,
							"ultimate",
							{
								"player_id": player_id,
								"card_id": card_id,
								"consumed_vals": consumed_vals.duplicate(),
								"context": context.duplicate(true),
							}
						):
							events.append({
								"type": "prompt_requested",
								"payload": {"kind": "effect_target_selection", "player_id": player_id}
							})
							return events
					elif engine._effect_target_selection_is_valid(opp_id, selected_006, profile_006, true):
						_remove_selected_target_dice(engine, opp_id, selected_006, ["defense"])
				if opp_state.dice.defense.size() > 0:
					engine._skill_logic()._add_random_dice(p_state, "attack", x, engine.game_state)
		"009", "A01":
			p_state.dice.attack.clear()
			p_state.dice.defense.clear()
			p_state.dice.meditation.clear()
			while engine._skill_logic()._dice_total_count(p_state) < engine._get_player_will(player_id):
				engine._skill_logic()._add_random_dice(p_state, "defense", 1, engine.game_state)
			p_state["force_end_main"] = true
		"012":
			if engine._queue_012_ultimate_die_prompt(player_id, 0):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "012_ultimate_move", "player_id": player_id}
				})
		"015":
			var missing_life_015: int = max(50 - int(p_state.get("life", 0)), 0)
			var add_015: int = min(int(missing_life_015 / 10), 4)
			art_state["stacks"] = min(int(art_state.get("stacks", 0)) + add_015, 4)
		"024":
			if engine._queue_024_ultimate_direction_prompt(player_id):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "024_ultimate_direction", "player_id": player_id}
				})
		"027":
			var stored_dice_027: Array = []
			if consumed_vals.size() == 3:
				for value_027 in range(1, 7):
					p_state["dice_id_counter"] = int(p_state.get("dice_id_counter", 0)) + 1
					stored_dice_027.append(engine._build_027_stored_die(
						player_id,
						int(p_state.get("dice_id_counter", 0)),
						value_027
					))
			art_state["stored_dice"] = stored_dice_027
			p_state["027_pending_attack_triggers"] = 0
		"030":
			if consumed_vals.size() == 4:
				engine._skill_logic()._add_random_dice(p_state, "attack", 3, engine.game_state)
				engine._skill_logic()._add_random_dice(p_state, "defense", 3, engine.game_state)
				engine._skill_logic()._heal(player_id, 10, engine.game_state)
				p_state["030_continuous_disabled"] = true
		"A07":
			if opp_state.dice.defense.size() >= p_state.dice.attack.size():
				while opp_state.dice.defense.size() > p_state.dice.attack.size():
					opp_state.dice.defense.pop_front()
				engine.game_state["disable_continuous_until_turn_end"] = true
		_:
			engine._skill_logic().execute_ultimate(player_id, card_id, consumed_vals, engine.game_state)
	return events

func resolve_charge(engine, player_id: int, card_id: String, was_active: bool, context: Dictionary = {}) -> Array:
	var events: Array = []
	match card_id:
		"003":
			engine.game_state.players[player_id]["extra_dust_rise"] = int(engine.game_state.players[player_id].get("extra_dust_rise", 0)) + 1
		"006":
			var charge: int = int(engine.game_state.players[player_id].artifacts[2].get("charge", 0))
			engine._skill_logic()._add_die_to_zone(engine.game_state.players[player_id], "attack", charge, engine.game_state)
		"009":
			var opponent_id_009: int = engine._other_player_id(player_id)
			var selected_009: Array = context.get("selected_dice_ids", []).duplicate()
			var profile_009 := {
				"allowed_zones": ["attack"],
				"min_count": 1,
				"max_count": 1,
				"exact_by_zone": {"attack": 1},
				"max_by_zone": {"attack": 1},
				"auto_finish_on_max": true,
			}
			if selected_009.is_empty():
				if engine._queue_effect_target_selection_prompt(
					player_id,
					opponent_id_009,
					card_id,
					"孤王[高塔铁幕]：选择对方 1 枚攻击骰，将其点数改为 1。",
					profile_009,
					"charge",
					{
						"player_id": player_id,
						"card_id": card_id,
						"was_active": was_active,
						"context": context.duplicate(true),
					}
				):
					events.append({
						"type": "prompt_requested",
						"payload": {"kind": "effect_target_selection", "player_id": player_id}
					})
			elif engine._effect_target_selection_is_valid(opponent_id_009, selected_009, profile_009, true):
				engine._set_die_value_keep_zone(opponent_id_009, int(selected_009[0]), 1)
		"021":
			var art_state: Dictionary = engine.game_state.players[player_id].artifacts[2]
			var req_021: int = max(int(art_state.get("req", 1)), 1)
			# 021 的 charge 只表示第三列是否完成充能；active 后继续充能改为叠 stacks。
			if bool(art_state.get("active", false)):
				art_state["charge"] = min(int(art_state.get("charge", 0)), req_021)
			var stacks_021: int = int(art_state.get("stacks", 0))
			if not was_active and bool(art_state.get("active", false)):
				# 首次完全充能：进 active、计数 +1，然后承受 8 点真实伤害。
				stacks_021 = min(stacks_021 + 1, 5)
				art_state["stacks"] = stacks_021
				engine._skill_logic()._deal_true_damage(player_id, 8, engine.game_state)
			elif was_active:
				# 已激活后再次尘起充能：不再推进 charge，而是继续叠层并按当前层数回血。
				stacks_021 = min(stacks_021 + 1, 5)
				art_state["stacks"] = stacks_021
				engine._skill_logic()._heal(player_id, stacks_021, engine.game_state)
		"024":
			if engine._queue_024_die_prompt(player_id):
				events.append({
					"type": "prompt_requested",
					"payload": {"kind": "select_die_then_zone", "player_id": player_id}
				})
		"027":
			engine.game_state["027_reroll_punish_until"] = int(engine.game_state.get("turn", engine.game_state.get("turn_count", 1))) + 1
		"033":
			var opponent_id_033: int = engine._other_player_id(player_id)
			var opponent_state_033: Dictionary = engine.game_state.players[opponent_id_033]
			var player_state_033: Dictionary = engine.game_state.players[player_id]
			while int(opponent_state_033.get("life", 0)) % 10 != 0:
				opponent_state_033["life"] = int(opponent_state_033.get("life", 0)) - 1
			while int(player_state_033.get("life", 0)) % 10 != 0:
				player_state_033["life"] = int(player_state_033.get("life", 0)) + 1
		"036":
			events.append_array(_queue_036_charge_choice_cn(engine, player_id))
		"A01":
			engine._skill_logic()._queue_virtual_attacks(player_id, [{"dmg": 5}], engine.game_state)
			engine._skill_logic()._queue_virtual_attacks(engine._other_player_id(player_id), [{"dmg": 3}, {"dmg": 3}], engine.game_state)
		"A07":
			var charge_A07: int = int(engine.game_state.players[player_id].artifacts[2].get("charge", 0))
			engine._skill_logic()._add_die_to_zone(engine.game_state.players[player_id], "defense", charge_A07, engine.game_state)
		_:
			engine._skill_logic().apply_charge_effect(player_id, engine.game_state)
	return events

func _resolve_004_fengmang_cn(engine, effect_spec: Dictionary, context: Dictionary) -> Array:
	var events: Array = []
	var attacker_id := int(effect_spec.get("player_id", 0))
	var defender_id := int(effect_spec.get("opponent_id", 0))
	var p_state: Dictionary = engine.game_state.players[attacker_id]
	if p_state.dice.attack.is_empty() or p_state.dice.meditation.is_empty():
		return events
	var effect_id: String = engine._enqueue_pending_effect({
		"kind": "004_block_cancel_choice",
		"attacker_id": attacker_id,
		"defender_id": defender_id,
		"attack": context.get("attack", {}).duplicate(true),
		"base_damage": int(context.get("base_damage", 0)),
		"defense_zone": str(context.get("defense_zone", "defense")),
	})
	var prompt := {
		"id": "004_block_cancel_choice",
		"player_id": attacker_id,
		"player": attacker_id,
		"kind": "004_block_cancel_choice",
		"source_card": "004",
		"options": [
			{"id": "cancel_block", "label": "取消当前抵挡，并追加 2 点真实伤害"},
			{"id": "skip", "label": "保留当前抵挡"},
		],
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {"effect_id": effect_id},
		"label": "不详[锋芒]：是否消耗 1 枚攻击骰和 1 枚冥想骰来取消当前抵挡？",
	}
	engine._enqueue_prompt(prompt)
	events.append({
		"type": "prompt_requested",
		"payload": {"kind": "004_block_cancel_choice", "player_id": attacker_id}
	})
	return events

func _queue_005_shadow_strike_cn(engine, player_id: int) -> Array:
	var options: Array = engine._collect_player_dice_options(player_id, "005_die", 2)
	if options.is_empty():
		return []
	var effect_id: String = engine._enqueue_pending_effect({
		"kind": "005_shadow_strike",
		"player_id": player_id,
	})
	var prompt := {
		"id": "005_shadow_strike",
		"player_id": player_id,
		"player": player_id,
		"kind": "005_shadow_strike",
		"source_card": "005",
		"options": options,
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {"effect_id": effect_id, "stage": "choose_die"},
		"label": "影掠[影袭]：选择 1 枚点数至少为 2 的能力骰，降低点数后重新分区并发动虚拟攻击。",
	}
	engine._enqueue_prompt(prompt)
	return [{
		"type": "prompt_requested",
		"payload": {"kind": "005_shadow_strike", "player_id": player_id}
	}]

func _queue_016_sacrifice_choice_cn(engine, player_id: int) -> Array:
	var events: Array = []
	engine._skill_logic()._deal_true_damage_from(player_id, player_id, 4, engine.game_state)
	if engine.check_game_over():
		return events
	var effect_id: String = engine._enqueue_pending_effect({
		"kind": "016_sacrifice_choice",
		"player_id": player_id,
	})
	var prompt := {
		"id": "016_sacrifice_choice",
		"player_id": player_id,
		"player": player_id,
		"kind": "016_sacrifice_choice",
		"source_card": "016",
		"options": [
			{"id": "gain_dice", "label": "获得 3 枚随机能力骰"},
			{"id": "gain_power", "label": "本回合攻击伤害 +2"},
		],
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {"effect_id": effect_id},
		"label": "死焰：选择牺牲之后的收益。",
	}
	engine._enqueue_prompt(prompt)
	events.append({
		"type": "prompt_requested",
		"payload": {"kind": "016_sacrifice_choice", "player_id": player_id}
	})
	return events

func _queue_035_zone_reroll_cn(engine, player_id: int) -> Array:
	var events: Array = []
	var opponent_id: int = engine._other_player_id(player_id)
	engine._skill_logic()._deal_true_damage_from(player_id, opponent_id, 5, engine.game_state)
	if engine.check_game_over():
		return events
	if engine._queue_035_zone_reroll_prompt_cn(player_id):
		events.append({
			"type": "prompt_requested",
			"payload": {"kind": "035_zone_reroll", "player_id": player_id}
		})
	return events

func _queue_036_charge_choice_cn(engine, player_id: int) -> Array:
	var options: Array = engine._collect_all_dice_options("036_charge")
	if options.is_empty():
		return []
	var effect_id: String = engine._enqueue_pending_effect({
		"kind": "036_charge_choice",
		"player_id": player_id,
	})
	var prompt := {
		"id": "036_charge_choice",
		"player_id": player_id,
		"player": player_id,
		"kind": "036_charge_choice",
		"source_card": "036",
		"options": options,
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {"effect_id": effect_id},
		"label": "无相：选择任意玩家 1 枚能力骰弃置，并令该玩家回复 3 点生命。",
	}
	engine._enqueue_prompt(prompt)
	return [{
		"type": "prompt_requested",
		"payload": {"kind": "036_charge_choice", "player_id": player_id}
	}]

func _resolve_001_raincut(engine, effect_spec: Dictionary, context: Dictionary) -> Array:
	var events: Array = []
	var player_id := int(effect_spec.get("player_id", 0))
	var p_state: Dictionary = engine.game_state.players[player_id]
	var used := int(p_state.get("001_triggers_used", 0))
	if used >= 3:
		return events
	if not engine.game_state.has("pending_attacker_settlements"):
		engine.game_state["pending_attacker_settlements"] = []
	engine.game_state.pending_attacker_settlements.append({
		"type": "raincut_move",
		"player": player_id,
		"die_val": int(context.get("die_val", 0)),
	})
	p_state["001_triggers_used"] = used + 1
	events.append({
		"type": "timing_effect_queued",
		"payload": {"card_id": "001", "timing_point": TimingPointRef.DAMAGE_AFTER}
	})
	return events

func _resolve_004_fengmang(engine, effect_spec: Dictionary, context: Dictionary) -> Array:
	var events: Array = []
	var attacker_id := int(effect_spec.get("player_id", 0))
	var defender_id := int(effect_spec.get("opponent_id", 0))
	var p_state: Dictionary = engine.game_state.players[attacker_id]
	if p_state.dice.attack.is_empty() or p_state.dice.meditation.is_empty():
		return events
	var effect_id: String = engine._enqueue_pending_effect({
		"kind": "004_block_cancel_choice",
		"attacker_id": attacker_id,
		"defender_id": defender_id,
		"attack": context.get("attack", {}).duplicate(true),
		"base_damage": int(context.get("base_damage", 0)),
		"defense_zone": str(context.get("defense_zone", "defense")),
	})
	var prompt := {
		"id": "004_block_cancel_choice",
		"player_id": attacker_id,
		"player": attacker_id,
		"kind": "004_block_cancel_choice",
		"source_card": "004",
		"options": [
			{"id": "cancel_block", "label": "取消当前抵挡并追加 2 点真实伤害"},
			{"id": "skip", "label": "保留当前抵挡"},
		],
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {"effect_id": effect_id},
		"label": "不详[锋芒]：是否消耗 1 枚攻击骰和 1 枚冥想骰来取消当前抵挡？",
	}
	engine._enqueue_prompt(prompt)
	events.append({
		"type": "prompt_requested",
		"payload": {"kind": "004_block_cancel_choice", "player_id": attacker_id}
	})
	return events

func _queue_005_shadow_strike(engine, player_id: int) -> Array:
	var options: Array = engine._collect_player_dice_options(player_id, "005_die", 2)
	if options.is_empty():
		return []
	var effect_id: String = engine._enqueue_pending_effect({
		"kind": "005_shadow_strike",
		"player_id": player_id,
	})
	var prompt := {
		"id": "005_shadow_strike",
		"player_id": player_id,
		"player": player_id,
		"kind": "005_shadow_strike",
		"source_card": "005",
		"options": options,
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {"effect_id": effect_id, "stage": "choose_die"},
		"label": "影掠[影袭]：选择 1 枚点数至少为 2 的能力骰，降低点数后重分区并发动虚拟攻击。",
	}
	engine._enqueue_prompt(prompt)
	return [{
		"type": "prompt_requested",
		"payload": {"kind": "005_shadow_strike", "player_id": player_id}
	}]

func _queue_016_sacrifice_choice(engine, player_id: int) -> Array:
	var events: Array = []
	engine._skill_logic()._deal_true_damage_from(player_id, player_id, 4, engine.game_state)
	if engine.check_game_over():
		return events
	var effect_id: String = engine._enqueue_pending_effect({
		"kind": "016_sacrifice_choice",
		"player_id": player_id,
	})
	var prompt := {
		"id": "016_sacrifice_choice",
		"player_id": player_id,
		"player": player_id,
		"kind": "016_sacrifice_choice",
		"source_card": "016",
		"options": [
			{"id": "gain_dice", "label": "获得 3 枚随机能力骰"},
			{"id": "gain_power", "label": "本回合攻击伤害 +2"},
		],
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {"effect_id": effect_id},
		"label": "死契：选择牺牲后的收益。",
	}
	engine._enqueue_prompt(prompt)
	events.append({
		"type": "prompt_requested",
		"payload": {"kind": "016_sacrifice_choice", "player_id": player_id}
	})
	return events

func _queue_035_zone_reroll(engine, player_id: int) -> Array:
	var events: Array = []
	var opponent_id: int = engine._other_player_id(player_id)
	engine._skill_logic()._deal_true_damage_from(player_id, opponent_id, 5, engine.game_state)
	if engine.check_game_over():
		return events
	var effect_id: String = engine._enqueue_pending_effect({
		"kind": "035_zone_reroll",
		"player_id": player_id,
	})
	var options: Array = []
	for pid in [player_id, opponent_id]:
		for zone in ["defense", "attack", "meditation"]:
			options.append({
				"id": "035_zone:%d:%s" % [pid, zone],
				"label": "重掷 P%d 的%s区" % [pid, engine._zone_label(zone)],
			})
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
	engine._enqueue_prompt(prompt)
	events.append({
		"type": "prompt_requested",
		"payload": {"kind": "035_zone_reroll", "player_id": player_id}
	})
	return events

func _queue_036_charge_choice(engine, player_id: int) -> Array:
	var options: Array = engine._collect_all_dice_options("036_charge")
	if options.is_empty():
		return []
	var effect_id: String = engine._enqueue_pending_effect({
		"kind": "036_charge_choice",
		"player_id": player_id,
	})
	var prompt := {
		"id": "036_charge_choice",
		"player_id": player_id,
		"player": player_id,
		"kind": "036_charge_choice",
		"source_card": "036",
		"options": options,
		"min_select": 1,
		"max_select": 1,
		"can_skip": false,
		"context": {"effect_id": effect_id},
		"label": "无相：选择任意玩家 1 枚能力骰弃置，并令该玩家回复 3 点生命。",
	}
	engine._enqueue_prompt(prompt)
	return [{
		"type": "prompt_requested",
		"payload": {"kind": "036_charge_choice", "player_id": player_id}
	}]
