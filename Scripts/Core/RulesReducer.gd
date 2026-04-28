extends RefCounted

const VOLATILE_KEYS := {
	"ts": true,
}

static func make_event(event_type: String, payload: Dictionary = {}) -> Dictionary:
	return {
		"type": event_type,
		"payload": payload.duplicate(true),
	}

static func build_prompt(
	prompt_id: String,
	player_id: int,
	kind: String,
	source_card: String,
	options: Array,
	min_select: int = 0,
	max_select: int = 1,
	can_skip: bool = true,
	context: Dictionary = {}
) -> Dictionary:
	return {
		"id": prompt_id,
		"player_id": player_id,
		"kind": kind,
		"source_card": source_card,
		"options": options.duplicate(true),
		"min_select": min_select,
		"max_select": max_select,
		"can_skip": can_skip,
		"context": context.duplicate(true),
	}

static func sync_meta(state: Dictionary, phase: int, turn: int, dust_fall: int, seed: int, active_player_id: int, first_player_id: int, second_player_id: int):
	state["phase"] = phase
	state["turn"] = turn
	state["dust_fall"] = dust_fall
	state["rng_seed"] = seed
	state["active_player_id"] = active_player_id
	state["first_player_id"] = first_player_id
	state["second_player_id"] = second_player_id
	if not state.has("pending_attacks"):
		state["pending_attacks"] = []
	if not state.has("pending_effects"):
		state["pending_effects"] = []
	if not state.has("prompts"):
		state["prompts"] = []
	if not state.has("history"):
		state["history"] = []

static func snapshot_hash(snapshot: Dictionary) -> String:
	return JSON.stringify(_canonicalize(snapshot)).md5_text()

static func _canonicalize(value):
	var value_type := typeof(value)
	if value_type == TYPE_DICTIONARY:
		var keys: Array = value.keys()
		keys.sort_custom(func(a, b): return str(a) < str(b))
		var normalized := {}
		for key in keys:
			if VOLATILE_KEYS.has(str(key)):
				continue
			normalized[key] = _canonicalize(value[key])
		return normalized
	if value_type == TYPE_ARRAY:
		var normalized_array: Array = []
		for item in value:
			normalized_array.append(_canonicalize(item))
		return normalized_array
	return value
