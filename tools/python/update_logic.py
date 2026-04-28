import os

def update_tscn():
    path = "Scenes/BattleScene.tscn"
    with open(path, "r", encoding="utf-8") as f:
        content = f.read()
    
    panel_code = """
[node name="ActivationChoicePanel" type="ColorRect" parent="CanvasLayer/UI"]
visible = false
layout_mode = 1
anchors_preset = 8
anchor_left = 0.5
anchor_top = 0.5
anchor_right = 0.5
anchor_bottom = 0.5
offset_left = -150.0
offset_top = -100.0
offset_right = 150.0
offset_bottom = 100.0
grow_horizontal = 2
grow_vertical = 2
color = Color(0.1, 0.1, 0.1, 0.95)

[node name="Label" type="Label" parent="CanvasLayer/UI/ActivationChoicePanel"]
layout_mode = 1
anchors_preset = 10
anchor_right = 1.0
offset_top = 20.0
offset_bottom = 50.0
text = "选择要激活的能力"
horizontal_alignment = 1

[node name="BtnLeft" type="Button" parent="CanvasLayer/UI/ActivationChoicePanel"]
layout_mode = 0
offset_left = 20.0
offset_top = 70.0
offset_right = 130.0
offset_bottom = 120.0
text = "左侧能力"

[node name="BtnRight" type="Button" parent="CanvasLayer/UI/ActivationChoicePanel"]
layout_mode = 0
offset_left = 170.0
offset_top = 70.0
offset_right = 280.0
offset_bottom = 120.0
text = "右侧能力"

[node name="BtnCancel" type="Button" parent="CanvasLayer/UI/ActivationChoicePanel"]
layout_mode = 1
anchors_preset = 12
anchor_top = 1.0
anchor_right = 1.0
anchor_bottom = 1.0
offset_left = 20.0
offset_top = -60.0
offset_right = -20.0
offset_bottom = -20.0
text = "取消"
"""
    if "ActivationChoicePanel" not in content:
        content = content.replace('[node name="PlayerArea"', panel_code.strip() + '\n\n[node name="PlayerArea"')
        with open(path, "w", encoding="utf-8") as f:
            f.write(content)

def update_gd():
    path = "Scripts/BattleScene.gd"
    with open(path, "r", encoding="utf-8") as f:
        content = f.read()
    
    if "activation_panel" not in content:
        onready_vars = """@onready var activation_panel = $CanvasLayer/UI/ActivationChoicePanel
@onready var btn_act_left = $CanvasLayer/UI/ActivationChoicePanel/BtnLeft
@onready var btn_act_right = $CanvasLayer/UI/ActivationChoicePanel/BtnRight
@onready var btn_act_cancel = $CanvasLayer/UI/ActivationChoicePanel/BtnCancel

var pending_activation_col = -1"""
        content = content.replace("@onready var attack_btn = $CanvasLayer/UI/AttackButton", "@onready var attack_btn = $CanvasLayer/UI/AttackButton\n" + onready_vars)
    
    if "btn_act_left.pressed.connect" not in content:
        ready_conn = """	btn_act_left.pressed.connect(_on_act_left)
	btn_act_right.pressed.connect(_on_act_right)
	btn_act_cancel.pressed.connect(_on_act_cancel)"""
        content = content.replace("attack_btn.pressed.connect(_on_attack_pressed)", "attack_btn.pressed.connect(_on_attack_pressed)\n" + ready_conn)

    old_func = """func _on_my_artifact_clicked(card_node, col_idx):
	if GameManager.current_phase == GameManager.GamePhase.DUST_RISE and GameManager.active_player_id == multiplayer.get_unique_id():
		print("Requesting dust rise on col ", col_idx)
		GameManager.request_dust_rise_action.rpc_id(1, col_idx)
		return"""
    new_func = """func _on_my_artifact_clicked(card_node, col_idx):
	if GameManager.current_phase == GameManager.GamePhase.DUST_RISE and GameManager.active_player_id == multiplayer.get_unique_id():
		var p_state = GameManager.game_state.players[multiplayer.get_unique_id()]
		var art_state = p_state.artifacts[col_idx - 1]
		if (col_idx == 1 or col_idx == 2) and art_state.state == "inactive":
			pending_activation_col = col_idx
			activation_panel.visible = true
		else:
			GameManager.request_dust_rise_action.rpc_id(1, col_idx, "toggle")
		return"""
    content = content.replace(old_func, new_func)
    
    if "_on_act_left" not in content:
        handlers = """
func _on_act_left():
	activation_panel.visible = false
	GameManager.request_dust_rise_action.rpc_id(1, pending_activation_col, "left")

func _on_act_right():
	activation_panel.visible = false
	GameManager.request_dust_rise_action.rpc_id(1, pending_activation_col, "right")

func _on_act_cancel():
	activation_panel.visible = false
"""
        content += handlers
        
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)

def update_gamemanager():
    path = "Scripts/Autoloads/GameManager.gd"
    with open(path, "r", encoding="utf-8") as f:
        content = f.read()
    
    old_rpc = """@rpc("any_peer", "call_local", "reliable")
func request_dust_rise_action(col_idx: int):
	var sender_id = multiplayer.get_remote_sender_id()
	if sender_id != active_player_id or current_phase != GamePhase.DUST_RISE: return
	
	var p_state = game_state.players[sender_id]
	
	if p_state.has_dust_mark:
		p_state.has_dust_mark = false
	else:
		if p_state.dice.meditation.size() == 0: return
		p_state.dice.meditation.pop_front()
		
	var art_state = p_state.artifacts[col_idx - 1]
	if col_idx == 1 or col_idx == 2:
		if art_state.state == "inactive" or art_state.state == "right":
			art_state.state = "left"
		else:
			art_state.state = "right"
	elif col_idx == 3:
		if not art_state.active:
			art_state.charge += 1
			if art_state.charge >= art_state.req:
				art_state.active = true
				
	rpc("sync_game_state", game_state)
	_advance_phase()"""
    
    new_rpc = """@rpc("any_peer", "call_local", "reliable")
func request_dust_rise_action(col_idx: int, choice: String):
	var sender_id = multiplayer.get_remote_sender_id()
	if sender_id != active_player_id or current_phase != GamePhase.DUST_RISE: return
	
	var p_state = game_state.players[sender_id]
	
	if p_state.has_dust_mark:
		p_state.has_dust_mark = false
	else:
		if p_state.dice.meditation.size() == 0: return
		p_state.dice.meditation.pop_front()
		
	var art_state = p_state.artifacts[col_idx - 1]
	if col_idx == 1 or col_idx == 2:
		if art_state.state == "inactive":
			art_state.state = choice
		else:
			art_state.state = "right" if art_state.state == "left" else "left"
	elif col_idx == 3:
		if not art_state.active:
			art_state.charge += 1
			if art_state.charge >= art_state.req:
				art_state.active = true
				
	rpc("sync_game_state", game_state)
	_advance_phase()"""
    content = content.replace(old_rpc, new_rpc)
    
    old_use_skill = """	for type in ["defense", "attack", "meditation"]:
		to_remove[type].sort_custom(func(a, b): return a > b)
		for idx in to_remove[type]:
			p_state.dice[type].remove_at(idx)
			
	print("Player " + str(sender_id) + " used skill on col " + str(artifact_col))
	rpc("sync_game_state", game_state)"""
    
    new_use_skill = """	var consumed_vals = []
	for type in ["defense", "attack", "meditation"]:
		to_remove[type].sort_custom(func(a, b): return a > b)
		for idx in to_remove[type]:
			consumed_vals.append(p_state.dice[type][idx].val)
			p_state.dice[type].remove_at(idx)
			
	print("Player " + str(sender_id) + " used skill on col " + str(artifact_col))
	
	var clean_id = p_state.loadout[artifact_col - 1].replace("A", "")
	var active_side = p_state.artifacts[artifact_col - 1].get("state", "active")
	SkillLogic.execute_skill(sender_id, clean_id, active_side, consumed_vals, game_state)
	
	rpc("sync_game_state", game_state)"""
    
    content = content.replace(old_use_skill, new_use_skill)
    
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)

def write_skill_logic():
    code = """extends Node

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
				# [中央突破] 消耗最多3个冥想骰。弃置对方同等数量的防御骰。
				var count = consumed_dice_vals.size()
				for i in range(min(count, opp_state.dice.defense.size())):
					opp_state.dice.defense.pop_front()
				if count == 3:
					p_state["001_unblockable"] = true
		"002": # 游龙
			if side == "right":
				# [龙腾万丈] 消耗3个冥想骰。获得4个能力骰(最大最小到攻击，另外2个到防御)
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
		"003": # 明镜
			pass
		"004": # 不详
			if side == "left":
				var charge = p_state.artifacts[0].get("counter", 0)
				p_state.artifacts[0]["counter"] = min(charge + 1, 3)
		_:
			print("Generic skill execution finished.")
"""
    with open("Scripts/Autoloads/SkillLogic.gd", "w", encoding="utf-8") as f:
        f.write(code)

def update_project_godot():
    with open("project.godot", "r", encoding="utf-8") as f:
        content = f.read()
    if "SkillLogic" not in content:
        content = content.replace('[autoload]\n\n', '[autoload]\n\nSkillLogic="*res://Scripts/Autoloads/SkillLogic.gd"\n')
        with open("project.godot", "w", encoding="utf-8") as f:
            f.write(content)

update_tscn()
update_gd()
update_gamemanager()
write_skill_logic()
update_project_godot()
print("All logic updated!")