extends Node

var engine = null

func _other_player_id(player_id: int, game_state: Dictionary) -> int:
	for pid in game_state.players.keys():
		if int(pid) != player_id:
			return int(pid)
	return 0

func _zone_list(p_state: Dictionary, zone: String) -> Array:
	return p_state.dice[zone]

func _dice_total_count(p_state: Dictionary) -> int:
	return p_state.dice.defense.size() + p_state.dice.attack.size() + p_state.dice.meditation.size()

func _new_die(p_state: Dictionary, val: int) -> Dictionary:
	p_state.dice_id_counter += 1
	return {"id": p_state.dice_id_counter, "val": val}

func _add_die_to_zone(p_state: Dictionary, zone: String, val: int, game_state: Dictionary):
	var die_obj = _new_die(p_state, val)
	p_state.dice[zone].append(die_obj)
	p_state["_last_new_dice"] = [die_obj.id]

func _add_random_dice(p_state: Dictionary, zone: String, count: int, game_state: Dictionary):
	var new_ids = []
	for i in range(count):
		var val = randi() % 6 + 1
		var die_obj = _new_die(p_state, val)
		p_state.dice[zone].append(die_obj)
		new_ids.append(die_obj.id)
	if new_ids.size() > 0:
		p_state["_last_new_dice"] = new_ids

func _discard_from_zone(p_state: Dictionary, zone: String, count: int) -> Array:
	var removed = []
	for i in range(min(count, p_state.dice[zone].size())):
		removed.append(p_state.dice[zone].pop_front())
	return removed

func _discard_any(p_state: Dictionary, count: int) -> Array:
	var removed = []
	var zones = ["defense", "attack", "meditation"]
	while count > 0:
		var did = false
		for z in zones:
			if p_state.dice[z].size() > 0:
				removed.append(p_state.dice[z].pop_front())
				count -= 1
				did = true
				break
		if not did:
			break
	return removed

func _find_die_index(p_state: Dictionary, zone: String, die_id: int) -> int:
	for i in range(p_state.dice[zone].size()):
		if int(p_state.dice[zone][i].id) == die_id:
			return i
	return -1

func _remove_die_by_id(p_state: Dictionary, die_id: int) -> Dictionary:
	for z in ["defense", "attack", "meditation"]:
		var idx = _find_die_index(p_state, z, die_id)
		if idx != -1:
			return p_state.dice[z].pop_at(idx)
	return {}

func _move_die_by_id(p_state: Dictionary, die_id: int, to_zone: String) -> bool:
	var die_obj = _remove_die_by_id(p_state, die_id)
	if die_obj.is_empty():
		return false
	p_state.dice[to_zone].append(die_obj)
	return true

func _reassign_zone_by_value(p_state: Dictionary, die_obj: Dictionary):
	var dist = p_state.dice_distribution
	var val = int(die_obj.val)
	var zone = "defense"
	if dist.has(val):
		zone = dist[val]
	elif dist.has(str(val)):
		zone = dist[str(val)]
	p_state.dice[zone].append(die_obj)

func _normalize_all_dice_by_distribution(p_state: Dictionary):
	var all_dice = []
	for z in ["defense", "attack", "meditation"]:
		for d in p_state.dice[z]:
			all_dice.append({"id": int(d.id), "val": int(d.val)})
		p_state.dice[z].clear()
	for die_obj in all_dice:
		_reassign_zone_by_value(p_state, die_obj)

func _sync_034_store_visual(p_state: Dictionary):
	if not p_state.has("artifacts") or p_state.artifacts.size() < 1:
		return
	var values: Array = p_state.get("034_store", [])
	var rendered: Array = []
	for i in range(values.size()):
		rendered.append({
			"id": -100 - i,
			"val": int(values[i]),
			"type": "meditation",
		})
	p_state.artifacts[0]["stored_dice"] = rendered

func _deal_true_damage(target_id: int, amount: int, game_state: Dictionary) -> Array:
	if amount <= 0:
		return []
	if engine != null and engine.has_method("_queue_or_apply_true_damage_from"):
		return engine._queue_or_apply_true_damage_from(target_id, target_id, amount, false, false)
	var t_state = game_state.players[target_id]
	t_state.life -= amount
	return []

func _deal_true_damage_from(source_id: int, target_id: int, amount: int, game_state: Dictionary) -> Array:
	if amount <= 0:
		return []
	if engine != null and engine.has_method("_queue_or_apply_true_damage_from"):
		return engine._queue_or_apply_true_damage_from(source_id, target_id, amount, true, true)
	return _deal_true_damage(target_id, amount, game_state)

func _zone_by_val(p_state: Dictionary, val: int) -> String:
	var dist = p_state.dice_distribution
	if dist.has(val):
		return str(dist[val])
	if dist.has(str(val)):
		return str(dist[str(val)])
	return "defense"

func _heal(target_id: int, amount: int, game_state: Dictionary):
	if amount <= 0:
		return
	var t_state = game_state.players[target_id]
	t_state.life += amount

func _ceil_div(a: int, b: int) -> int:
	return int((a + b - 1) / b)

func _floor_div(a: int, b: int) -> int:
	return int(a / b)

func collect_attack_damage_hints(player_id: int, game_state: Dictionary) -> Array:
	var p_state = game_state.players[player_id]
	var hints = []
	var col1 = _get_clean_id_from_col(player_id, 1, game_state)
	var col1_side = _get_active_side(player_id, 1, game_state)
	var col2 = _get_clean_id_from_col(player_id, 2, game_state)
	var col2_side = _get_active_side(player_id, 2, game_state)
	var col3 = _get_clean_id_from_col(player_id, 3, game_state)
	if int(p_state.get("016_dmg_buff", 0)) > 0:
		hints.append("016 damage +" + str(int(p_state.get("016_dmg_buff", 0))))
	if int(p_state.get("002_dmg_buff", 0)) > 0:
		hints.append("游龙[龙腾万丈]增伤+" + str(int(p_state.get("002_dmg_buff", 0))))
	if int(p_state.get("008_dmg_buff", 0)) > 0:
		hints.append("铁壁[王家之拳]增伤+" + str(int(p_state.get("008_dmg_buff", 0))))
	if int(p_state.get("023_dmg_buff", 0)) > 0:
		hints.append("蛇蝎[畏惧]增伤+" + str(int(p_state.get("023_dmg_buff", 0))))
	if col1 == "004" and col1_side == "right" and int(p_state.artifacts[0].get("stacks", 0)) > 0:
		hints.append("不详[锋芒]计数增伤+" + str(int(p_state.artifacts[0].get("stacks", 0))))
	if col2 == "020" and col2_side == "left" and int(p_state.artifacts[1].get("stacks", 0)) > 0:
		hints.append("兽魂[熊之心]增伤+" + str(int(p_state.artifacts[1].get("stacks", 0))))
	if col2 == "A04" and col2_side == "left" and int(p_state.artifacts[1].get("stacks", 0)) > 0:
		hints.append("灵界熊魂增伤+" + str(int(p_state.artifacts[1].get("stacks", 0))))
	if col3 == "015" and _is_col3_active(player_id, game_state, "015") and int(p_state.artifacts[2].get("stacks", 0)) > 0:
		hints.append("残响计数增伤+" + str(int(p_state.artifacts[2].get("stacks", 0))))
	if col3 == "021" and _is_col3_active(player_id, game_state, "021") and int(p_state.artifacts[2].get("stacks", 0)) >= 1:
		hints.append("决意1层效果增伤+1")
	if col3 == "030" and _is_col3_active(player_id, game_state, "030") and not bool(p_state.get("030_continuous_disabled", false)) and int(p_state.get("attacks_this_turn", 0)) == 0:
		hints.append("救赎首攻增伤+3")
	if col1 == "025" and int(p_state.get("attacks_this_turn", 0)) == 1:
		hints.append("屠虎第二次攻击增伤+2")
	if int(p_state.get("A05_turn_damage_bonus", 0)) > 0:
		hints.append("天罚[深空之火]增伤+%d" % int(p_state.get("A05_turn_damage_bonus", 0)))
	return hints

func _get_clean_id(card_id: String) -> String:
	return card_id

func _get_clean_id_from_col(player_id: int, col: int, game_state: Dictionary) -> String:
	var p_state = game_state.players[player_id]
	if not p_state.has("loadout") or p_state.loadout.size() < col:
		return ""
	var c_id = p_state.loadout[col - 1]
	return _get_clean_id(c_id)

func _get_active_side(player_id: int, col_idx: int, game_state: Dictionary) -> String:
	var p_state = game_state.players[player_id]
	if not p_state.has("artifacts"):
		return "inactive"
	return str(p_state.artifacts[col_idx - 1].get("state", "inactive"))

func _is_col3_active(player_id: int, game_state: Dictionary, expected_card_id: String = "") -> bool:
	if not game_state.players.has(player_id):
		return false
	var p_state = game_state.players[player_id]
	if not p_state.has("artifacts") or p_state.artifacts.size() < 3:
		return false
	if expected_card_id != "" and _get_clean_id_from_col(player_id, 3, game_state) != expected_card_id:
		return false
	return bool(p_state.artifacts[2].get("active", false))

func on_turn_start(player_id: int, game_state: Dictionary):
	var p_state = game_state.players[player_id]
	p_state["attacks_this_turn"] = 0
	p_state["damage_hits_this_turn"] = 0
	p_state["skill_trigger_used"] = {}
	p_state["019_used"] = 0
	p_state["011_trigger_used"] = false
	p_state["008_dmg_buff"] = 0
	p_state["016_dmg_buff"] = 0
	p_state["023_dmg_buff"] = 0
	p_state["027_pending_attack_triggers"] = 0
	p_state["force_end_main"] = false
	for pid in game_state.players.keys():
		var state_loop: Dictionary = game_state.players[int(pid)]
		state_loop["018_damaged_this_turn"] = false
		state_loop["A06_gain_this_turn"] = 0
		state_loop.erase("028_turn_block_zone")
		state_loop.erase("028_turn_hits_left")
		state_loop.erase("028_turn_force_value")
		state_loop.erase("A05_turn_block_zone")
		state_loop.erase("A05_turn_hits_left")
		state_loop.erase("A05_turn_damage_bonus")
		state_loop.erase("028_mode")
		state_loop.erase("028_hits_left")
		state_loop.erase("A05_mode")
		state_loop.erase("A05_hits_left")
	
	var col2 = _get_clean_id_from_col(player_id, 2, game_state)
	var col2_side = _get_active_side(player_id, 2, game_state)
	if col2 == "008" and col2_side == "left":
		if p_state.dice.defense.size() > 0:
			_add_die_to_zone(p_state, "attack", 5, game_state)

func on_supply_phase(_player_id: int, _draw_count: int, _game_state: Dictionary):
	pass

func on_main_phase_start(player_id: int, game_state: Dictionary):
	pass

func on_main_phase_end(player_id: int, game_state: Dictionary):
	var p_state = game_state.players[player_id]
	var col2 = _get_clean_id_from_col(player_id, 2, game_state)
	var col2_side = _get_active_side(player_id, 2, game_state)
	if col2 == "032" and col2_side == "left":
		# 032 left now resolves through MatchEngine via an explicit main-phase-end prompt.
		pass

func on_end_turn(p_id: int, game_state: Dictionary):
	var p_state = game_state.players[p_id]
	if p_state.has("fear_half_next_turn"):
		p_state.erase("fear_half_next_turn")
		
	for col in range(1, 4):
		var art_state = p_state.artifacts[col - 1]
		var c_id = _get_clean_id_from_col(p_id, col, game_state)
		if c_id == "": continue
		
		# Check for end-of-turn logic
		if col == 3:
			if c_id == "015" and _is_col3_active(p_id, game_state, "015"): # 残响
				art_state.stacks = max(int(art_state.get("stacks", 0)) - 1, 0)
			if c_id == "027" and _is_col3_active(p_id, game_state, "027"): # 寒光
				if art_state.has("stored_dice"):
					art_state.stored_dice.clear()
			if c_id == "033": # 凋零 now resolves through MatchEngine prompt.
				pass
					
	# Execute logic for Continuous skills that trigger at end turn
	_apply_continuous_end_turn(p_id, game_state)

func on_reroll_phase_end(player_id: int, game_state: Dictionary):
	var col2 = _get_clean_id_from_col(player_id, 2, game_state)
	var col2_side = _get_active_side(player_id, 2, game_state)
	if col2 != "026" or col2_side == "inactive":
		return
	# 026 is resolved by MatchEngine via an explicit reroll-end prompt.
	return

func _apply_033_end_turn(player_id: int, game_state: Dictionary):
	var p_state = game_state.players[player_id]
	var all = []
	for z in ["defense", "attack", "meditation"]:
		for d in p_state.dice[z]:
			all.append(int(d.val))
	if all.is_empty():
		return
	var freq = {}
	for v in all:
		freq[v] = int(freq.get(v, 0)) + 1
	var max_same = 0
	for v in freq.keys():
		max_same = max(max_same, int(freq[v]))
	var discard_to_same = all.size() - max_same
	var discard_to_all_diff = all.size() - min(all.size(), 6)
	if discard_to_same <= discard_to_all_diff:
		var keep_val = int(freq.keys()[0])
		var best = 0
		for v in freq.keys():
			if int(freq[v]) > best:
				best = int(freq[v])
				keep_val = int(v)
		for z in ["defense", "attack", "meditation"]:
			var i = p_state.dice[z].size() - 1
			while i >= 0:
				if int(p_state.dice[z][i].val) != keep_val:
					p_state.dice[z].remove_at(i)
				i -= 1
	else:
		var seen = {}
		for z in ["defense", "attack", "meditation"]:
			var i = p_state.dice[z].size() - 1
			while i >= 0:
				var v = int(p_state.dice[z][i].val)
				if seen.has(v):
					p_state.dice[z].remove_at(i)
				else:
					seen[v] = true
				i -= 1

func _apply_continuous_end_turn(p_id: int, game_state: Dictionary):
	pass

func on_artifact_activated(player_id: int, col_idx: int, side: String, game_state: Dictionary):
	var p_state = game_state.players[player_id]
	var cid = _get_clean_id_from_col(player_id, col_idx, game_state)
	match cid:
		"029":
			if side == "right":
				pass # 029 right is resolved by MatchEngine via explicit prompts.
		_:
			pass

func apply_charge_effect(player_id: int, game_state: Dictionary):
	return

func _queue_virtual_attacks(attacker_id: int, entries: Array, game_state: Dictionary):
	if not game_state.has("pending_attacks"):
		game_state["pending_attacks"] = []
	for e in entries:
		game_state.pending_attacks.append({
			"attacker": attacker_id,
			"damage": int(e.dmg),
			"unblockable": false,
			"die_val": int(e.dmg),
			"is_virtual": true,
		})

func execute_startup(player_id: int, card_id: String, side: String, consumed_vals: Array, game_state: Dictionary):
	pass

func _compare_fear(a: int, b: int) -> int:
	var aa = a
	var bb = b
	if aa == 1:
		aa = 7
	if bb == 1:
		bb = 7
	if aa < bb:
		return -1
	if aa > bb:
		return 1
	return 0

func compute_speed_bonus(player_id: int, game_state: Dictionary) -> int:
	var p_state = game_state.players[player_id]
	var bonus = 0
	var col1 = _get_clean_id_from_col(player_id, 1, game_state)
	var col1_side = _get_active_side(player_id, 1, game_state)
	if col1 == "016" and col1_side == "left":
		bonus += 2
	if col1 == "A08":
		bonus += 2
	var col2 = _get_clean_id_from_col(player_id, 2, game_state)
	var col2_side = _get_active_side(player_id, 2, game_state)
	if col2 == "002" and col2_side == "left":
		bonus += 1
	if col2 == "029" and col2_side == "left":
		bonus += 1
	if col2 == "020" and col2_side == "right":
		bonus += int(p_state.artifacts[1].get("stacks", 0))
	if col2 == "A04" and col2_side == "right":
		bonus += int(p_state.artifacts[1].get("stacks", 0))
	if col2 == "035" and col2_side == "left":
		bonus += 3
	var col3 = _get_clean_id_from_col(player_id, 3, game_state)
	if col3 == "021" and _is_col3_active(player_id, game_state, "021"):
		var c = int(p_state.artifacts[2].get("stacks", 0))
		if c >= 3:
			bonus += 1
	if col3 == "012" and _is_col3_active(player_id, game_state, "012"):
		var med = p_state.dice.meditation.size()
		bonus += min(med, 3)
	return bonus

func compute_will_bonus(player_id: int, game_state: Dictionary) -> int:
	var p_state = game_state.players[player_id]
	var bonus = 0
	var col2 = _get_clean_id_from_col(player_id, 2, game_state)
	var col2_side = _get_active_side(player_id, 2, game_state)
	if col2 == "008" and col2_side == "left":
		bonus += 1
	var col3 = _get_clean_id_from_col(player_id, 3, game_state)
	if col3 == "012" and _is_col3_active(player_id, game_state, "012"):
		bonus += 1
	if col3 == "015" and _is_col3_active(player_id, game_state, "015"):
		bonus += 1
	if col2 == "035" and col2_side == "left":
		bonus += 2
	return bonus

func compute_attack_damage_bonus(player_id: int, game_state: Dictionary) -> int:
	var p_state = game_state.players[player_id]
	var bonus = 0
	bonus += int(p_state.get("002_dmg_buff", 0))
	bonus += int(p_state.get("008_dmg_buff", 0))
	bonus += int(p_state.get("016_dmg_buff", 0))
	bonus += int(p_state.get("023_dmg_buff", 0))
	var col1 = _get_clean_id_from_col(player_id, 1, game_state)
	var col1_side = _get_active_side(player_id, 1, game_state)
	if col1 == "004" and col1_side == "right":
		bonus += int(p_state.artifacts[0].get("stacks", 0))
	var col2 = _get_clean_id_from_col(player_id, 2, game_state)
	var col2_side = _get_active_side(player_id, 2, game_state)
	if col2 == "020" and col2_side == "left":
		bonus += int(p_state.artifacts[1].get("stacks", 0))
	if col2 == "A04" and col2_side == "left":
		bonus += int(p_state.artifacts[1].get("stacks", 0))
	var col3 = _get_clean_id_from_col(player_id, 3, game_state)
	if col3 == "015" and _is_col3_active(player_id, game_state, "015"):
		bonus += int(p_state.artifacts[2].get("stacks", 0))
	if col3 == "021" and _is_col3_active(player_id, game_state, "021"):
		var c = int(p_state.artifacts[2].get("stacks", 0))
		if c >= 1:
			bonus += 1
	if col2 == "032" and col2_side == "right":
		bonus += int(floor(float(p_state.dice.meditation.size()) / 2.0))
	if col3 == "030" and _is_col3_active(player_id, game_state, "030") and not bool(p_state.get("030_continuous_disabled", false)):
		if int(p_state.get("attacks_this_turn", 0)) == 0:
			bonus += 3
	var opp_id = _other_player_id(player_id, game_state)
	var opp_state = game_state.players[opp_id]
	var opp_col3 = _get_clean_id_from_col(opp_id, 3, game_state)
	if opp_col3 == "030" and _is_col3_active(opp_id, game_state, "030") and not bool(opp_state.get("030_continuous_disabled", false)):
		if int(p_state.get("attacks_this_turn", 0)) == 0:
			bonus += 3
	var col1b = _get_clean_id_from_col(player_id, 1, game_state)
	if col1b == "025":
		if int(p_state.get("attacks_this_turn", 0)) == 1:
			bonus += 2
	bonus += int(p_state.get("A05_turn_damage_bonus", 0))
	return bonus

func allow_defense_zone_for_attack(attacker_id: int, game_state: Dictionary) -> String:
	var p_state = game_state.players[attacker_id]
	var block_zone_028 := str(p_state.get("028_turn_block_zone", ""))
	if block_zone_028 != "":
		return block_zone_028
	var block_zone_A05 := str(p_state.get("A05_turn_block_zone", ""))
	if block_zone_A05 != "":
		return block_zone_A05
	return "defense"

func modify_attack_value(attacker_id: int, base_val: int, game_state: Dictionary) -> int:
	var p_state = game_state.players[attacker_id]
	if int(p_state.get("028_turn_force_value", 0)) > 0:
		return int(p_state.get("028_turn_force_value", 0))
	return base_val

func on_attack_created(attacker_id: int, damage: int, die_val: int, game_state: Dictionary) -> Dictionary:
	var p_state = game_state.players[attacker_id]
	var entry = {"damage": damage, "unblockable": bool(p_state.get("001_unblockable", false)), "die_val": die_val, "hint": ""}
	if bool(p_state.get("fear_half_next_turn", false)):
		entry.damage = int(floor(float(int(entry.damage)) / 2.0))
	return entry

func on_zone_dice_consumed(player_id: int, zone: String, count: int, game_state: Dictionary):
	if count <= 0:
		return
	var p_state = game_state.players[player_id]
	var col1 = _get_clean_id_from_col(player_id, 1, game_state)
	var side = _get_active_side(player_id, 1, game_state)
	if col1 != "A06" or side != "right":
		return
	if zone != "defense" and zone != "meditation":
		return
	var gained = int(p_state.get("A06_gain_this_turn", 0))
	if gained >= 2:
		return
	var stored_dice: Array = p_state.artifacts[0].get("stored_dice", []).duplicate(true)
	var x = stored_dice.size()
	if x <= 0:
		return
	var allow = min(count, 2 - gained)
	for i in range(allow):
		_add_die_to_zone(p_state, "attack", x, game_state)
	p_state["A06_gain_this_turn"] = gained + allow

func before_receive_attack(_attacker_id: int, _defender_id: int, dmg: int, _game_state: Dictionary) -> Dictionary:
	var out = {"damage": max(dmg, 0), "canceled": false}
	if dmg <= 0:
		return out
	return out

func on_attack_resolved(attacker_id: int, defender_id: int, final_damage: int, _blocked: bool, die_val: int, game_state: Dictionary):
	var atk = game_state.players[attacker_id]
	var def = game_state.players[defender_id]
	atk["attacks_this_turn"] = int(atk.get("attacks_this_turn", 0)) + 1
	if final_damage > 0:
		atk["damage_hits_this_turn"] = int(atk.get("damage_hits_this_turn", 0)) + 1
		var col2 = _get_clean_id_from_col(attacker_id, 2, game_state)
		var col2_side = _get_active_side(attacker_id, 2, game_state)
		if col2 == "017" and col2_side == "right":
			if die_val == 6:
				_deal_true_damage(attacker_id, 3, game_state)
			else:
				_heal(attacker_id, _ceil_div(die_val, 2), game_state)
		var def_col3 = _get_clean_id_from_col(defender_id, 3, game_state)
		if def_col3 == "018" and _is_col3_active(defender_id, game_state, "018"):
			if not bool(def.get("018_damaged_this_turn", false)):
				def["018_damaged_this_turn"] = true
				def.artifacts[2].stacks = min(int(def.artifacts[2].get("stacks", 0)) + 1, 5)
				if int(def.artifacts[2].get("stacks", 0)) >= 5 and can_ultimate(defender_id, game_state):
					def["018_force_ultimate_pending"] = true
	else:
		pass

func can_ultimate(player_id: int, game_state: Dictionary) -> bool:
	var p_state = game_state.players[player_id]
	return not bool(p_state.get("ultimate_used", false))

func execute_ultimate(player_id: int, card_id: String, consumed_vals: Array, game_state: Dictionary):
	var p_state = game_state.players[player_id]
	if not can_ultimate(player_id, game_state):
		return
	var art_state = p_state.artifacts[2]
	art_state.active = false
	art_state.charge = 0
	p_state["ultimate_used"] = true
