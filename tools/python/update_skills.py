import sys

with open("Scripts/Autoloads/SkillLogic.gd", "r", encoding="utf-8") as f:
    content = f.read()

new_logic = """extends Node

func execute_skill(player_id: int, card_id: String, side: String, consumed_dice_vals: Array, game_state: Dictionary):
	var opp_id = 0
	for pid in game_state.players.keys():
		if pid != player_id: opp_id = pid
		
	var p_state = game_state.players[player_id]
	var opp_state = game_state.players[opp_id]
	
	print("Executing skill for card: ", card_id, " side: ", side, " consumed: ", consumed_dice_vals)
	
	match card_id:
		"001": # 雨切
			if side == "left":
				# [中央突破] 消耗最多3个冥想骰。弃置对方同等数量的防御骰。如果你消耗了恰好3个冥想骰，直到本回合结束前，你的攻击骰不可抵挡。
				var count = min(consumed_dice_vals.size(), 3)
				for i in range(min(count, opp_state.dice.defense.size())):
					opp_state.dice.defense.pop_front()
				if count == 3:
					p_state["001_unblockable"] = true
					print("Player ", player_id, " attacks are now unblockable this turn!")
		"002": # 游龙
			if side == "right":
				# [龙腾万丈] 消耗3个冥想骰。获得4个能力骰(最大最小到攻击，另外2个到防御)
				if consumed_dice_vals.size() == 3:
					var new_dice = []
					for i in range(4): new_dice.append(randi() % 6 + 1)
					new_dice.sort()
					p_state.dice_id_counter += 1
					p_state.dice.attack.append({"id": p_state.dice_id_counter, "val": new_dice[0]})
					p_state.dice_id_counter += 1
					p_state.dice.attack.append({"id": p_state.dice_id_counter, "val": new_dice[3]})
					p_state.dice_id_counter += 1
					p_state.dice.defense.append({"id": p_state.dice_id_counter, "val": new_dice[1]})
					p_state.dice_id_counter += 1
					p_state.dice.defense.append({"id": p_state.dice_id_counter, "val": new_dice[2]})
					p_state["002_dmg_buff"] = p_state.get("002_dmg_buff", 0) + 1
					print("Player ", player_id, " gained new dice and damage buff!")
		"003": # 明镜
			if side == "active":
				# [斩神切] 必杀：弃置你的全部能力骰。弃置对方与你弃置的能力骰对应种类、对应数量的能力骰。造成X点真实伤害。
				if not p_state.get("003_ultimate_used", false):
					p_state["003_ultimate_used"] = true
					var my_atk_count = p_state.dice.attack.size()
					var my_def_count = p_state.dice.defense.size()
					var my_med_count = p_state.dice.meditation.size()
					
					p_state.dice.attack.clear()
					p_state.dice.defense.clear()
					p_state.dice.meditation.clear()
					
					var opp_atk_removed = min(my_atk_count, opp_state.dice.attack.size())
					var opp_def_removed = min(my_def_count, opp_state.dice.defense.size())
					var opp_med_removed = min(my_med_count, opp_state.dice.meditation.size())
					
					for i in range(opp_atk_removed): opp_state.dice.attack.pop_front()
					for i in range(opp_def_removed): opp_state.dice.defense.pop_front()
					for i in range(opp_med_removed): opp_state.dice.meditation.pop_front()
					
					var total_removed = my_atk_count + my_def_count + my_med_count + opp_atk_removed + opp_def_removed + opp_med_removed
					opp_state.life -= total_removed
					
					for i in range(3):
						p_state.dice_id_counter += 1
						p_state.dice.defense.append({"id": p_state.dice_id_counter, "val": randi() % 6 + 1})
						
					print("Player ", player_id, " used ultimate! Dealt ", total_removed, " true damage.")
		"004": # 不详
			if side == "left":
				if consumed_dice_vals.size() == 1:
					var charge = p_state.artifacts[0].get("counter", 0)
					p_state.artifacts[0]["counter"] = min(charge + 1, 3)
		_:
			print("Generic skill execution finished.")
"""

with open("Scripts/Autoloads/SkillLogic.gd", "w", encoding="utf-8") as f:
    f.write(new_logic)


# Update GameManager to handle damage buffs and unblockable
with open("Scripts/Autoloads/GameManager.gd", "r", encoding="utf-8") as f:
    gm_content = f.read()

old_add_attack = """	for val in attacks_to_add:
		game_state.pending_attacks.append({
			"attacker": sender_id,
			"damage": val
		})"""

new_add_attack = """	var dmg_buff = p_state.get("002_dmg_buff", 0)
	var is_unblockable = p_state.get("001_unblockable", false)
	
	for val in attacks_to_add:
		game_state.pending_attacks.append({
			"attacker": sender_id,
			"damage": val + dmg_buff,
			"unblockable": is_unblockable
		})"""

if "dmg_buff =" not in gm_content:
    gm_content = gm_content.replace(old_add_attack, new_add_attack)


old_defend = """	if defend_dice_id != -1:
		var dice_idx = -1
		for i in range(p_state.dice.defense.size()):
			if p_state.dice.defense[i].id == defend_dice_id:
				dice_idx = i
				break
		if dice_idx != -1:
			p_state.dice.defense.remove_at(dice_idx)
			dmg = 0 # Blocked!"""

new_defend = """	if defend_dice_id != -1 and not current_attack.get("unblockable", false):
		var dice_idx = -1
		for i in range(p_state.dice.defense.size()):
			if p_state.dice.defense[i].id == defend_dice_id:
				dice_idx = i
				break
		if dice_idx != -1:
			p_state.dice.defense.remove_at(dice_idx)
			dmg = 0 # Blocked!"""

if "not current_attack.get(\"unblockable\"" not in gm_content:
    gm_content = gm_content.replace(old_defend, new_defend)

# Clear buffs on phase end
old_advance = """func _advance_phase():
	if not multiplayer.is_server(): return
	var next_phase = current_phase + 1
	if next_phase > GamePhase.END:
		next_phase = GamePhase.SUPPLY
		_switch_turns()
	rpc("sync_phase", next_phase, active_player_id)
	_change_phase(next_phase)"""

new_advance = """func _advance_phase():
	if not multiplayer.is_server(): return
	var next_phase = current_phase + 1
	if next_phase > GamePhase.END:
		next_phase = GamePhase.SUPPLY
		# Clear end-of-turn buffs
		var p_state = game_state.players[active_player_id]
		p_state["001_unblockable"] = false
		p_state["002_dmg_buff"] = 0
		_switch_turns()
	rpc("sync_phase", next_phase, active_player_id)
	_change_phase(next_phase)"""

if "Clear end-of-turn buffs" not in gm_content:
    gm_content = gm_content.replace(old_advance, new_advance)

with open("Scripts/Autoloads/GameManager.gd", "w", encoding="utf-8") as f:
    f.write(gm_content)

print("Skills updated!")