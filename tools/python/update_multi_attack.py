import sys

# 1. Update GameManager.gd
with open("Scripts/Autoloads/GameManager.gd", "r", encoding="utf-8") as f:
    content = f.read()

start_idx = content.find('@rpc("any_peer", "call_local", "reliable")\nfunc request_attack')
end_idx = content.find('@rpc("authority", "call_local", "reliable")\nfunc sync_game_over')

if start_idx != -1 and end_idx != -1:
    new_funcs = """@rpc("any_peer", "call_local", "reliable")
func request_attack(attack_dice_ids: Array):
	var sender_id = multiplayer.get_remote_sender_id()
	if sender_id != active_player_id or current_phase != GamePhase.MAIN: return
	
	var p_state = game_state.players[sender_id]
	var attacks_to_add = []
	var to_remove = []
	
	for did in attack_dice_ids:
		for i in range(p_state.dice.attack.size()):
			if p_state.dice.attack[i].id == did:
				attacks_to_add.append(p_state.dice.attack[i].val)
				to_remove.append(i)
				break
				
	if attacks_to_add.is_empty(): return
	
	to_remove.sort_custom(func(a, b): return a > b)
	for idx in to_remove:
		p_state.dice.attack.remove_at(idx)
		
	if not game_state.has("pending_attacks"):
		game_state["pending_attacks"] = []
		
	for val in attacks_to_add:
		game_state.pending_attacks.append({
			"attacker": sender_id,
			"damage": val
		})
		
	rpc("sync_game_state", game_state)

@rpc("any_peer", "call_local", "reliable")
func respond_to_attack(defend_dice_id: int):
	var sender_id = multiplayer.get_remote_sender_id()
	if not game_state.has("pending_attacks") or game_state.pending_attacks.is_empty(): return
	
	var current_attack = game_state.pending_attacks[0]
	if sender_id == current_attack.attacker: return
	
	var p_state = game_state.players[sender_id]
	var dmg = current_attack.damage
	
	if defend_dice_id != -1:
		var dice_idx = -1
		for i in range(p_state.dice.defense.size()):
			if p_state.dice.defense[i].id == defend_dice_id:
				dice_idx = i
				break
		if dice_idx != -1:
			p_state.dice.defense.remove_at(dice_idx)
			dmg = 0 # Blocked!
			
	if dmg > 0:
		p_state.life -= dmg
		if p_state.life <= 0:
			rpc("sync_game_over", current_attack.attacker)
			game_state.erase("pending_attacks")
			rpc("sync_game_state", game_state)
			return
			
	game_state.pending_attacks.pop_front()
	if game_state.pending_attacks.is_empty():
		game_state.erase("pending_attacks")
		
	rpc("sync_game_state", game_state)

"""
    content = content[:start_idx] + new_funcs + content[end_idx:]
    with open("Scripts/Autoloads/GameManager.gd", "w", encoding="utf-8") as f:
        f.write(content)

# 2. Update BattleScene.gd
with open("Scripts/BattleScene.gd", "r", encoding="utf-8") as f:
    content = f.read()

start_idx = content.find("func _update_attack_button():")
end_idx = content.find("func _on_attack_pressed():")

new_btn = """func _update_attack_button():
	attack_btn.visible = false
	var p_id = multiplayer.get_unique_id()
	
	if GameManager.game_state.has("pending_attacks") and GameManager.game_state.pending_attacks.size() > 0:
		if GameManager.game_state.pending_attacks[0].attacker != p_id:
			attack_btn.visible = true
			if selected_dice_ids.size() == 1:
				attack_btn.text = "抵挡攻击"
			else:
				attack_btn.text = "承受伤害"
		return

	if GameManager.current_phase == GameManager.GamePhase.MAIN and GameManager.active_player_id == p_id:
		if selected_dice_ids.size() > 0:
			attack_btn.visible = true
			attack_btn.text = "发起攻击 (%d连击)" % selected_dice_ids.size()

"""
content = content[:start_idx] + new_btn + content[end_idx:]

start_idx = content.find("func _on_attack_pressed():")
end_idx = content.find("func _update_ui():")

new_press = """func _on_attack_pressed():
	var p_id = multiplayer.get_unique_id()
	if GameManager.game_state.has("pending_attacks") and GameManager.game_state.pending_attacks.size() > 0:
		if GameManager.game_state.pending_attacks[0].attacker != p_id:
			var def_id = -1
			if selected_dice_ids.size() == 1:
				def_id = selected_dice_ids[0]
			GameManager.respond_to_attack.rpc_id(1, def_id)
			selected_dice_ids.clear()
		return
		
	if GameManager.current_phase == GameManager.GamePhase.MAIN and GameManager.active_player_id == p_id:
		if selected_dice_ids.size() > 0:
			GameManager.request_attack.rpc_id(1, selected_dice_ids.duplicate())
			selected_dice_ids.clear()

"""
content = content[:start_idx] + new_press + content[end_idx:]

old_ui = """	if GameManager.game_state.has("pending_attack"):
		if GameManager.game_state.pending_attack.attacker == p_id:
			phase_label.text = "等待对手响应攻击..."
			next_phase_btn.disabled = true
		else:
			phase_label.text = "对手发起了攻击 (伤害: %d)\\n请选择防御骰抵挡，或直接承受" % GameManager.game_state.pending_attack.damage
			phase_label.add_theme_color_override("font_color", Color(1, 0.3, 0.3))
			next_phase_btn.disabled = true"""

new_ui = """	if GameManager.game_state.has("pending_attacks") and GameManager.game_state.pending_attacks.size() > 0:
		var current_attack = GameManager.game_state.pending_attacks[0]
		var total_attacks = GameManager.game_state.pending_attacks.size()
		if current_attack.attacker == p_id:
			phase_label.text = "等待对手响应攻击... (剩余 %d 次)" % total_attacks
			next_phase_btn.disabled = true
		else:
			phase_label.text = "对手发起了攻击 (当前伤害: %d，剩余 %d 次)\\n请选择防御骰抵挡，或直接承受" % [current_attack.damage, total_attacks]
			phase_label.add_theme_color_override("font_color", Color(1, 0.3, 0.3))
			next_phase_btn.disabled = true"""

content = content.replace(old_ui, new_ui)

with open("Scripts/BattleScene.gd", "w", encoding="utf-8") as f:
    f.write(content)

print("Multi-attack logic updated successfully.")
