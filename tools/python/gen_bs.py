import json

def update_battle_scene():
    code = """extends Node2D

@onready var phase_label = $CanvasLayer/UI/PhaseLabel
@onready var state_label = $CanvasLayer/UI/StateLabel
@onready var dust_fall_label = $CanvasLayer/UI/DustFallLabel
@onready var next_phase_btn = $CanvasLayer/UI/NextPhaseButton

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

func _ready():
	GameManager.phase_changed.connect(_on_phase_changed)
	GameManager.state_updated.connect(_on_state_updated)
	GameManager.game_over.connect(_on_game_over)
	
	next_phase_btn.pressed.connect(_on_next_phase_pressed)
	
	# Initial render
	if GameManager.game_state.players.has(multiplayer.get_unique_id()):
		_full_rebuild_board()
		_update_ui()

func _on_phase_changed(new_phase, active_player_id):
	_update_ui()
	if multiplayer.get_unique_id() == active_player_id:
		next_phase_btn.disabled = false
	else:
		next_phase_btn.disabled = true
		selected_dice_ids.clear()

func _on_state_updated(state):
	_full_rebuild_board()
	_update_ui()

func _full_rebuild_board():
	var my_id = multiplayer.get_unique_id()
	var opp_id = 0
	for pid in GameManager.game_state.players.keys():
		if pid != my_id:
			opp_id = pid
			
	if opp_id != 0:
		_build_player_area(opp_id, opponent_slots, false)
	_build_player_area(my_id, player_slots, true)

func _build_player_area(pid: int, slots: Array, is_me: bool):
	var p_state = GameManager.game_state.players[pid]
	var loadout = p_state.get("loadout", [])
	
	# Keep track of old dice nodes to avoid destroying ones that didn't change
	# Actually, for simplicity in this iteration, we clear and rebuild, 
	# but we play animations only for new dice.
	var last_new_dice = p_state.get("_last_new_dice", [])
	
	for i in range(3):
		var slot = slots[i]
		var artifact_anchor = slot.get_node("ArtifactAnchor")
		var dice_grid = slot.get_node("DiceGrid")
		
		# Build artifact if not present
		if artifact_anchor.get_child_count() == 0 and loadout.size() > i:
			var card_id = loadout[i]
			var is_another = "A" in card_id
			var clean_id = card_id.replace("A", "")
			var card_data = CardDatabase.get_artifact(clean_id)
			if card_data.is_empty(): card_data = CardDatabase.get_another_artifact(clean_id)
			
			var card = ArtifactCard.instantiate()
			artifact_anchor.add_child(card)
			card.setup(clean_id, is_another, card_data)
			
			if is_me:
				card.card_clicked.connect(_on_my_artifact_clicked.bind(i + 1))
		
		# Build dice
		for child in dice_grid.get_children():
			child.queue_free()
			
		var type_to_render = ["defense", "attack", "meditation"][i]
		var dice_arr = p_state.dice[type_to_render]
		
		for die_data in dice_arr:
			var d_node = DicePrefab.instantiate()
			dice_grid.add_child(d_node)
			var animate = die_data.id in last_new_dice
			d_node.setup(die_data.id, die_data.val, type_to_render, animate)
			if is_me:
				d_node.toggled.connect(_on_my_dice_toggled)

func _on_my_dice_toggled(dice_node, is_selected):
	if is_selected:
		if not selected_dice_ids.has(dice_node.dice_id):
			selected_dice_ids.append(dice_node.dice_id)
	else:
		selected_dice_ids.erase(dice_node.dice_id)

func _on_my_artifact_clicked(card_node, col_idx):
	if GameManager.current_phase == GameManager.GamePhase.MAIN and GameManager.active_player_id == multiplayer.get_unique_id():
		if selected_dice_ids.size() > 0:
			print("Requesting skill on col ", col_idx, " with dice ", selected_dice_ids)
			GameManager.request_use_skill.rpc_id(1, col_idx, selected_dice_ids.duplicate())
			selected_dice_ids.clear()

func _update_ui():
	var p_id = multiplayer.get_unique_id()
	var phase_str = ""
	match GameManager.current_phase:
		GameManager.GamePhase.INIT: phase_str = "初始化阶段"
		GameManager.GamePhase.SUPPLY: phase_str = "补充阶段"
		GameManager.GamePhase.REROLL: phase_str = "重掷阶段"
		GameManager.GamePhase.DUST_RISE: phase_str = "尘起阶段"
		GameManager.GamePhase.MAIN: phase_str = "主要阶段"
		GameManager.GamePhase.BATTLE: phase_str = "战斗阶段"
		GameManager.GamePhase.END: phase_str = "结束阶段"
	
	var is_my_turn = GameManager.active_player_id == p_id
	phase_label.text = "回合 " + str(GameManager.turn_count) + " - " + phase_str
	if is_my_turn:
		phase_label.text += "\\n(你的回合)"
		phase_label.add_theme_color_override("font_color", Color(1, 1, 1))
	else:
		phase_label.text += "\\n(对手回合)"
		phase_label.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	
	dust_fall_label.text = "尘落层数: " + str(GameManager.dust_fall_count) + "/10"
	
	if GameManager.game_state.players.has(p_id):
		var p_state = GameManager.game_state.players[p_id]
		state_label.text = "生命: %d | 速度: %d | 意志: %d" % [p_state.life, p_state.speed, p_state.will]

func _on_next_phase_pressed():
	if multiplayer.get_unique_id() == GameManager.active_player_id:
		if GameManager.current_phase == GameManager.GamePhase.DUST_RISE:
			GameManager.request_skip_dust_rise.rpc_id(1)
		else:
			GameManager._advance_phase()

func _on_game_over(winner_id):
	if winner_id == multiplayer.get_unique_id():
		phase_label.text = "游戏结束 - 你赢了！"
	elif winner_id == 0:
		phase_label.text = "游戏结束 - 平局！"
	else:
		phase_label.text = "游戏结束 - 你输了..."
	next_phase_btn.disabled = true
"""
    with open('Scripts/BattleScene.gd', 'w', encoding='utf-8') as f:
        f.write(code)

if __name__ == "__main__":
    update_battle_scene()