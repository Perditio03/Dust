import re
import json

def generate_gamemanager():
    code = """extends Node

enum GamePhase {
	INIT,
	SUPPLY,
	REROLL,
	DUST_RISE,
	MAIN,
	BATTLE,
	END
}

var current_phase = GamePhase.INIT
var first_player_id = 0
var second_player_id = 0
var active_player_id = 0

var turn_count = 1
var dust_fall_count = 0

var player_loadouts = {}
var game_state = {
	"players": {}
}

signal deck_building_complete
signal phase_changed(new_phase, active_player)
signal state_updated(state_diff)
signal game_over(winner_id)

@rpc("any_peer", "call_local", "reliable")
func submit_loadout(col1: String, col2: String, col3: String):
	var sender_id = multiplayer.get_remote_sender_id()
	player_loadouts[sender_id] = [col1, col2, col3]
	print("Player " + str(sender_id) + " submitted loadout.")
	
	if player_loadouts.size() == NetworkManager.players.size():
		deck_building_complete.emit()
		if multiplayer.is_server():
			get_tree().create_timer(0.5).timeout.connect(func():
				initialize_game(player_loadouts.keys()[0], player_loadouts.keys()[1])
			)

func initialize_game(first_id: int, second_id: int):
	first_player_id = first_id
	second_player_id = second_id
	active_player_id = first_player_id
	turn_count = 1
	dust_fall_count = 0
	
	game_state.players[first_id] = _create_initial_player_state(first_id)
	game_state.players[second_id] = _create_initial_player_state(second_id)
	
	game_state.players[second_id]["has_dust_mark"] = true
	
	_change_phase(GamePhase.INIT)

func _create_initial_player_state(pid: int) -> Dictionary:
	var loadout = player_loadouts.get(pid, ["001", "002", "003"])
	
	var c1_data = _get_card_data(loadout[0])
	var c2_data = _get_card_data(loadout[1])
	var c3_data = _get_card_data(loadout[2])
	
	var c1_stats = _parse_artifact_stats(c1_data.get("CData", c1_data.get("AData", "")))
	var c2_stats = _parse_artifact_stats(c2_data.get("CData", c2_data.get("AData", "")))
	var c3_stats = _parse_artifact_stats(c3_data.get("CData", c3_data.get("AData", "")))
	
	return {
		"loadout": loadout,
		"life": c3_stats.get("life", 20),
		"speed": c1_stats.get("speed", 3),
		"will": c1_stats.get("will", 5),
		"dice_distribution": c2_stats.get("dist", {1:"defense", 2:"defense", 3:"attack", 4:"attack", 5:"meditation", 6:"meditation"}),
		"dice": {
			"defense": [],
			"attack": [],
			"meditation": []
		},
		"dice_id_counter": 0,
		"has_dust_mark": false
	}

func _get_card_data(cid: String) -> Dictionary:
	var clean_id = cid.replace("A", "")
	var dict = CardDatabase.get_artifact(clean_id)
	if dict.is_empty():
		dict = CardDatabase.get_another_artifact(clean_id)
	return dict

func _parse_artifact_stats(cdata: String) -> Dictionary:
	var stats = {}
	var s = cdata.replace(" ", "").replace("、", ",")
	
	var speed_idx = s.find("速度:")
	if speed_idx != -1: stats["speed"] = s.substr(speed_idx+3, 1).to_int()
		
	var will_idx = s.find("意志:")
	if will_idx != -1: stats["will"] = s.substr(will_idx+3, 1).to_int()
		
	var life_idx = s.find("生命:")
	if life_idx != -1: stats["life"] = s.substr(life_idx+3, 2).to_int()
	
	stats["dist"] = {1:"defense", 2:"defense", 3:"attack", 4:"attack", 5:"meditation", 6:"meditation"}
	if "防御:" in s:
		var dist_map = {}
		_extract_dice_dist(s, "防御:", "defense", dist_map)
		_extract_dice_dist(s, "攻击:", "attack", dist_map)
		_extract_dice_dist(s, "冥想:", "meditation", dist_map)
		if dist_map.size() > 0: stats["dist"] = dist_map
			
	return stats

func _extract_dice_dist(s: String, key: String, type: String, out_map: Dictionary):
	var start = s.find(key)
	if start != -1:
		var end = s.find(":", start + key.length())
		if end == -1: end = s.length()
		else: end -= 2
		var vals = s.substr(start + key.length(), end - (start + key.length())).split(",")
		for v in vals:
			if v.is_valid_int():
				out_map[v.to_int()] = type

func _change_phase(new_phase: GamePhase):
	current_phase = new_phase
	phase_changed.emit(current_phase, active_player_id)
	
	match current_phase:
		GamePhase.INIT:
			if multiplayer.is_server(): _handle_init_phase()
		GamePhase.SUPPLY:
			if turn_count <= 2: _advance_phase()
			else: _handle_supply_phase()
		GamePhase.REROLL:
			if turn_count <= 2: _advance_phase()
		GamePhase.END:
			_handle_end_phase()

func _advance_phase():
	if not multiplayer.is_server(): return
	var next_phase = current_phase + 1
	if next_phase > GamePhase.END:
		next_phase = GamePhase.SUPPLY
		_switch_turns()
	rpc("sync_phase", next_phase, active_player_id)
	_change_phase(next_phase)

func _switch_turns():
	if active_player_id == first_player_id:
		active_player_id = second_player_id
	else:
		active_player_id = first_player_id
	turn_count += 1

@rpc("authority", "call_local", "reliable")
func sync_phase(new_phase: int, p_active_player_id: int):
	active_player_id = p_active_player_id
	_change_phase(new_phase)

func _handle_init_phase():
	for pid in game_state.players.keys():
		var p_state = game_state.players[pid]
		var will = p_state.will
		var initial_dice = []
		for i in range(will):
			initial_dice.append(randi() % 6 + 1)
		_assign_dice_to_zones(pid, initial_dice)
	rpc("sync_game_state", game_state)
	_advance_phase()

func _handle_supply_phase():
	var p_state = game_state.players[active_player_id]
	var speed = p_state.speed
	var will = p_state.will
	var current_dice_count = p_state.dice.defense.size() + p_state.dice.attack.size() + p_state.dice.meditation.size()
	var draw_count = min(speed, will - current_dice_count)
	
	if draw_count > 0:
		var drawn_dice = []
		for i in range(draw_count):
			drawn_dice.append(randi() % 6 + 1)
		_assign_dice_to_zones(active_player_id, drawn_dice)
		
	rpc("sync_game_state", game_state)
	_advance_phase()

func _handle_end_phase():
	_advance_phase()

func _assign_dice_to_zones(pid: int, dice_rolls: Array):
	var p_state = game_state.players[pid]
	var dist = p_state.dice_distribution
	
	# Create a temporary array of new dice so clients know which ones to animate
	var new_dice_list = []
	
	for roll in dice_rolls:
		var type = "defense"
		if dist.has(roll): type = dist[roll]
		elif dist.has(str(roll)): type = dist[str(roll)]
		
		p_state.dice_id_counter += 1
		var die_obj = {"id": p_state.dice_id_counter, "val": roll}
		p_state.dice[type].append(die_obj)
		new_dice_list.append(die_obj.id)
		
	# We could store new_dice_list in game_state temporarily if we want to sync animations
	p_state["_last_new_dice"] = new_dice_list

@rpc("authority", "call_local", "reliable")
func sync_game_state(new_state: Dictionary):
	game_state = new_state
	state_updated.emit(game_state)

@rpc("any_peer", "call_local", "reliable")
func request_dust_rise_action(action_type: String, target_artifact_id: String, use_dust_mark: bool = false):
	var sender_id = multiplayer.get_remote_sender_id()
	if sender_id != active_player_id or current_phase != GamePhase.DUST_RISE: return
	_advance_phase()

@rpc("any_peer", "call_local", "reliable")
func request_skip_dust_rise():
	var sender_id = multiplayer.get_remote_sender_id()
	if sender_id != active_player_id or current_phase != GamePhase.DUST_RISE: return
	dust_fall_count += 1
	if dust_fall_count >= 10:
		rpc("sync_game_over", first_player_id if game_state.players[first_player_id].life > game_state.players[second_player_id].life else second_player_id)
		return
	rpc("sync_game_state", game_state)
	_advance_phase()

@rpc("any_peer", "call_local", "reliable")
func request_use_skill(artifact_col: int, consumed_dice_ids: Array):
	var sender_id = multiplayer.get_remote_sender_id()
	if sender_id != active_player_id or current_phase != GamePhase.MAIN: return
	
	var p_state = game_state.players[sender_id]
	var to_remove = {"defense": [], "attack": [], "meditation": []}
	
	for did in consumed_dice_ids:
		var found = false
		for type in ["defense", "attack", "meditation"]:
			for i in range(p_state.dice[type].size()):
				if p_state.dice[type][i].id == did:
					to_remove[type].append(i)
					found = true
					break
			if found: break
			
	for type in ["defense", "attack", "meditation"]:
		to_remove[type].sort_custom(func(a, b): return a > b)
		for idx in to_remove[type]:
			p_state.dice[type].remove_at(idx)
			
	print("Player " + str(sender_id) + " used skill on col " + str(artifact_col))
	rpc("sync_game_state", game_state)

@rpc("authority", "call_local", "reliable")
func sync_game_over(winner_id: int):
	game_over.emit(winner_id)
"""
    with open('Scripts/Autoloads/GameManager.gd', 'w', encoding='utf-8') as f:
        f.write(code)

if __name__ == "__main__":
    generate_gamemanager()