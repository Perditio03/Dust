extends Node

signal data_loaded

const TimingPointRef = preload("res://Scripts/Core/TimingPoint.gd")
const CARD_DATA_PATH := "res://cards.json"

const GROUP_CARD := "C"
const GROUP_ANOTHER := "A"
const GROUP_LEGEND := "L"
const GROUP_TACTIC := "T"

const BASE_TO_ANOTHER_CARD_ID := {
	"006": "A07",
	"009": "A01",
	"010": "A02",
	"013": "A08",
	"016": "A06",
	"020": "A04",
	"028": "A05",
	"034": "A03",
}

const ANOTHER_TO_BASE_CARD_ID := {
	"A01": "009",
	"A02": "010",
	"A03": "034",
	"A04": "020",
	"A05": "028",
	"A06": "016",
	"A07": "006",
	"A08": "013",
}

const DEFAULT_DIST := {
	1: "defense",
	2: "defense",
	3: "attack",
	4: "attack",
	5: "meditation",
	6: "meditation",
}

const KEYWORD_PATTERNS := [
	"启动",
	"触发",
	"持续",
	"激活",
	"充能",
	"必杀",
	"不可抵挡",
	"真实伤害",
	"重设",
	"顺点",
	"取消",
	"计数",
]

var raw_cards: Dictionary = {}
var normalized_cards: Dictionary = {}
var timing_registry: Dictionary = {}
var column_index := {
	1: [],
	2: [],
	3: [],
}

func _ready():
	load_local_data()

func load_local_data():
	if not FileAccess.file_exists(CARD_DATA_PATH):
		push_error("CardCatalog: 缺少 %s。导出包可能未包含卡牌数据，请检查 export_presets.cfg。" % CARD_DATA_PATH)
		return
	var file := FileAccess.open(CARD_DATA_PATH, FileAccess.READ)
	if file == null:
		push_error("CardCatalog: 无法打开 %s。" % CARD_DATA_PATH)
		return
	var parsed := JSON.new()
	var text := file.get_as_text()
	var err := parsed.parse(text)
	if err != OK:
		push_error("CardCatalog: 解析 %s 失败: %s" % [CARD_DATA_PATH, parsed.get_error_message()])
		return
	raw_cards = parsed.data
	_rebuild_normalized_index()
	data_loaded.emit()

func get_card(card_id: String) -> Dictionary:
	if normalized_cards.has(card_id):
		return normalized_cards[card_id]
	if card_id.begins_with("A"):
		var raw_id := card_id.substr(1)
		if normalized_cards.has(raw_id):
			return normalized_cards[raw_id]
	else:
		var alt_id := "A" + card_id
		if normalized_cards.has(alt_id):
			return normalized_cards[alt_id]
	return {}

func get_cards_by_column(column: int) -> Array:
	if not column_index.has(column):
		return []
	return column_index[column].duplicate(true)

func get_base_card_id(card_id: String) -> String:
	var normalized_id := str(card_id)
	if normalized_id == "":
		return ""
	if normalized_id.begins_with("A"):
		return str(ANOTHER_TO_BASE_CARD_ID.get(normalized_id, normalized_id))
	if normalized_id.length() == 2:
		var variant_id := "A" + normalized_id
		if ANOTHER_TO_BASE_CARD_ID.has(variant_id):
			return str(ANOTHER_TO_BASE_CARD_ID[variant_id])
	return normalized_id

func get_another_card_id(card_id: String) -> String:
	var normalized_id := str(card_id)
	if normalized_id == "":
		return ""
	if normalized_id.begins_with("A"):
		return normalized_id if ANOTHER_TO_BASE_CARD_ID.has(normalized_id) else ""
	if normalized_id.length() == 2:
		var raw_variant_id := "A" + normalized_id
		return raw_variant_id if ANOTHER_TO_BASE_CARD_ID.has(raw_variant_id) else ""
	return str(BASE_TO_ANOTHER_CARD_ID.get(normalized_id, ""))

func has_another_variant(card_id: String) -> bool:
	return get_another_card_id(card_id) != ""

func get_skill_spec(card_id: String, slot: String, side: String = "") -> Dictionary:
	var card := get_card(card_id)
	if card.is_empty():
		return {}
	if slot == "ultimate":
		return card.get("skill_slots", {}).get("ultimate", {})
	if side == "":
		side = "left"
	return card.get("skill_slots", {}).get(side, {})

func get_timing_profile(card_id: String, slot: String, side: String = "") -> Dictionary:
	var resolved_slot := slot
	if resolved_slot == "" and side != "":
		resolved_slot = side
	var key := "%s|%s" % [card_id, resolved_slot]
	if timing_registry.has(key):
		return timing_registry[key].duplicate(true)
	var raw_id := str(card_id).replace("A", "")
	if str(card_id).begins_with("A"):
		key = "%s|%s" % ["A" + raw_id, resolved_slot]
		if timing_registry.has(key):
			return timing_registry[key].duplicate(true)
	else:
		key = "%s|%s" % [raw_id, resolved_slot]
		if timing_registry.has(key):
			return timing_registry[key].duplicate(true)
		key = "%s|%s" % ["A" + raw_id, resolved_slot]
		if timing_registry.has(key):
			return timing_registry[key].duplicate(true)
	return {}

func get_all_timing_profiles(groups: Array = [GROUP_CARD, GROUP_ANOTHER]) -> Array:
	var out: Array = []
	for key in timing_registry.keys():
		var entry: Dictionary = timing_registry[key]
		if groups.has(str(entry.get("group", ""))):
			out.append(entry.duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary):
		var aid := str(a.get("card_id", ""))
		var bid := str(b.get("card_id", ""))
		if aid == bid:
			return str(a.get("slot", "")) < str(b.get("slot", ""))
		return aid < bid
	)
	return out

func get_artifact(id: String) -> Dictionary:
	var card := get_card(id)
	if card.get("group", "") == GROUP_CARD:
		return card.get("raw", {}).duplicate(true)
	return {}

func get_another_artifact(id: String) -> Dictionary:
	var another_card_id := get_another_card_id(id)
	if another_card_id == "":
		return {}
	var card := get_card(another_card_id)
	if card.get("group", "") == GROUP_ANOTHER:
		return card.get("raw", {}).duplicate(true)
	return {}

func get_legend(id: String) -> Dictionary:
	var card := get_card(id)
	if card.get("group", "") == GROUP_LEGEND:
		return card.get("raw", {}).duplicate(true)
	return {}

func get_tactic(id: String) -> Dictionary:
	var card := get_card(id)
	if card.get("group", "") == GROUP_TACTIC:
		return card.get("raw", {}).duplicate(true)
	return {}

func parse_stats(stats_str: String) -> Dictionary:
	var result := {}
	var compact := stats_str.replace(" ", "")
	var rx := RegEx.new()
	rx.compile("(速度|意志|生命|充能):([0-9]+)")
	for match in rx.search_all(compact):
		var key := match.get_string(1)
		var value := int(match.get_string(2))
		match key:
			"速度":
				result["speed"] = value
			"意志":
				result["will"] = value
			"生命":
				result["life"] = value
			"充能":
				result["charge_req"] = value
	var dist := DEFAULT_DIST.duplicate(true)
	var dist_rx := RegEx.new()
	dist_rx.compile("(防御|攻击|冥想):([0-9、]+)")
	for match in dist_rx.search_all(compact):
		var zone_name := _stat_key_to_zone(match.get_string(1))
		for num in _parse_dice_dist(match.get_string(2)):
			dist[num] = zone_name
	result["dist"] = dist
	if not result.has("charge_req"):
		result["charge_req"] = 0
	return result

func _parse_dice_dist(dist_str: String) -> Array:
	var arr: Array = []
	for token in dist_str.split("、", false):
		if token.is_valid_int():
			arr.append(int(token))
	return arr

func parse_dice_dist(dist_str: String) -> Array:
	return _parse_dice_dist(dist_str)

func _rebuild_normalized_index():
	normalized_cards.clear()
	timing_registry.clear()
	column_index = {1: [], 2: [], 3: []}
	_register_group(GROUP_CARD)
	_register_group(GROUP_ANOTHER)
	_register_group(GROUP_LEGEND)
	_register_group(GROUP_TACTIC)
	for column in column_index.keys():
		column_index[column].sort_custom(func(a: Dictionary, b: Dictionary): return str(a.get("id", "")) < str(b.get("id", "")))

func _register_group(group: String):
	if not raw_cards.has(group):
		return
	for raw_id in raw_cards[group].keys():
		var raw_entry: Dictionary = raw_cards[group][raw_id]
		var normalized := _normalize_entry(group, raw_id, raw_entry)
		normalized_cards[normalized["id"]] = normalized
		if int(normalized.get("column", 0)) in column_index:
			column_index[int(normalized["column"])].append(normalized)

func _normalize_entry(group: String, raw_id: String, raw_entry: Dictionary) -> Dictionary:
	var normalized_id := raw_id
	if group == GROUP_ANOTHER:
		normalized_id = "A" + raw_id
	var data_key := _group_prefix(group) + "Data"
	var name_key := _group_prefix(group) + "name"
	var tag_key := _group_prefix(group) + "tag"
	if group == GROUP_LEGEND:
		name_key = "Lname"
		tag_key = "Ltag"
	elif group == GROUP_TACTIC:
		name_key = "Tname"
		tag_key = "Ttag"
	var data_text := str(raw_entry.get(data_key, ""))
	var skills := _extract_skill_slots(group, normalized_id, raw_entry)
	var rules_text := data_text + "\n" + JSON.stringify(skills)
	return {
		"id": normalized_id,
		"raw_id": raw_id,
		"group": group,
		"is_another": group == GROUP_ANOTHER,
		"column": int(raw_entry.get("column", 0)),
		"name": str(raw_entry.get(name_key, raw_entry.get("name", normalized_id))),
		"tag": str(raw_entry.get(tag_key, "")),
		"stats": parse_stats(data_text),
		"skill_slots": skills,
		"keywords": _extract_keywords(rules_text),
		"choice_points": _extract_choice_points(rules_text),
		"limits": _extract_limits(rules_text),
		"display_text": {
			"name": str(raw_entry.get(name_key, raw_entry.get("name", normalized_id))),
			"tag": str(raw_entry.get(tag_key, "")),
			"stats": data_text,
			"skills": skills,
		},
		"max_stacks": _extract_max_stacks(rules_text),
		"raw": raw_entry.duplicate(true),
	}

func _extract_skill_slots(group: String, normalized_id: String, raw_entry: Dictionary) -> Dictionary:
	var slots := {}
	match group:
		GROUP_CARD, GROUP_ANOTHER:
			var prefix := _group_prefix(group)
			var left_key := prefix + "abi1"
			var right_key := prefix + "abi2"
			slots["left"] = _build_skill_spec(normalized_id, "left", str(raw_entry.get(left_key, "")))
			slots["right"] = _build_skill_spec(normalized_id, "right", str(raw_entry.get(right_key, "")))
			if int(raw_entry.get("column", 0)) == 3:
				slots["ultimate"] = _build_skill_spec(normalized_id, "ultimate", str(raw_entry.get(left_key, "")))
		GROUP_LEGEND:
			slots["left"] = _build_skill_spec(normalized_id, "left", str(raw_entry.get("Labi1", "")))
			slots["right"] = _build_skill_spec(normalized_id, "right", str(raw_entry.get("Labi2", "")))
			slots["ultimate"] = _build_skill_spec(normalized_id, "ultimate", str(raw_entry.get("Labi3", "")))
		GROUP_TACTIC:
			slots["passive"] = _build_skill_spec(normalized_id, "passive", str(raw_entry.get("Tabi", "")))
	return slots

func _build_skill_spec(card_id: String, slot: String, text: String) -> Dictionary:
	var timing_profile := _infer_timing_profile(card_id, slot, text)
	timing_registry["%s|%s" % [card_id, slot]] = timing_profile.duplicate(true)
	return {
		"card_id": card_id,
		"slot": slot,
		"text": text,
		"keywords": _extract_keywords(text),
		"choice_points": _extract_choice_points(text),
		"limits": _extract_limits(text),
		"timing_profile": timing_profile,
	}

func _extract_keywords(text: String) -> Array:
	var found: Array = []
	for kw in KEYWORD_PATTERNS:
		if text.find(kw) != -1:
			found.append(kw)
	return found

func _extract_choice_points(text: String) -> Array:
	var points: Array = []
	if text.find("选择") != -1:
		points.append("select")
	if text.find("可以") != -1:
		points.append("optional")
	if text.find("任意玩家") != -1:
		points.append("target_player")
	if text.find("任意区域") != -1 or text.find("另一个区域") != -1:
		points.append("target_zone")
	if text.find("任意能力骰") != -1 or text.find("能力骰") != -1:
		points.append("target_die")
	return points

func _extract_limits(text: String) -> Dictionary:
	var limits := {}
	var stack_rx := RegEx.new()
	stack_rx.compile("最高叠加至([0-9]+)层")
	var stack_match := stack_rx.search(text)
	if stack_match != null:
		limits["max_stacks"] = int(stack_match.get_string(1))
	var per_turn_rx := RegEx.new()
	per_turn_rx.compile("每回合最多(?:触发|启动)?([0-9]+)次")
	var per_turn_match := per_turn_rx.search(text)
	if per_turn_match != null:
		limits["per_turn"] = int(per_turn_match.get_string(1))
	return limits

func _extract_max_stacks(text: String) -> int:
	var limits := _extract_limits(text)
	return int(limits.get("max_stacks", -1))

func _infer_timing_profile(card_id: String, slot: String, text: String) -> Dictionary:
	var clean_text := text.replace("\n", " ").replace("<br>", " ")
	var timing_points: Array = []
	var prompt_kind := ""
	var choice_points := _extract_choice_points(clean_text)
	var notes: Array = []
	var effect_kind := "passive"
	if slot == "ultimate" or clean_text.find("必杀") != -1:
		effect_kind = "ultimate"
	elif clean_text.find("充能:") != -1:
		effect_kind = "charge"
	elif clean_text.find("激活:") != -1:
		effect_kind = "activation"
	elif clean_text.find("触发:") != -1:
		effect_kind = "trigger"
	elif clean_text.find("启动:") != -1:
		effect_kind = "startup"
	elif clean_text.find("持续:") != -1:
		effect_kind = "continuous"
	if clean_text.find("持续:") != -1:
		_push_unique(timing_points, TimingPointRef.CONTINUOUS)
	if clean_text.find("启动:") != -1:
		_push_unique(timing_points, TimingPointRef.SKILL_DECLARE)
		_push_unique(timing_points, TimingPointRef.SKILL_COST_PAID)
	if clean_text.find("激活:") != -1:
		_push_unique(timing_points, TimingPointRef.DUST_RISE_ACTIVATE)
	if clean_text.find("充能:") != -1:
		_push_unique(timing_points, TimingPointRef.DUST_RISE_CHARGE)
	if slot == "ultimate" or clean_text.find("必杀") != -1:
		_push_unique(timing_points, TimingPointRef.ULTIMATE_DECLARE)
	if clean_text.find("回合开始时") != -1:
		_push_unique(timing_points, TimingPointRef.TURN_START)
	if clean_text.find("补充阶段") != -1 or clean_text.find("补充能力骰阶段") != -1:
		_push_unique(timing_points, TimingPointRef.SUPPLY_AFTER)
	if clean_text.find("重掷能力骰阶段结束时") != -1 or clean_text.find("重掷阶段结束时") != -1:
		_push_unique(timing_points, TimingPointRef.REROLL_END)
	if clean_text.find("重掷能力骰后") != -1:
		_push_unique(timing_points, TimingPointRef.REROLL_AFTER)
	if clean_text.find("主要阶段开始") != -1:
		_push_unique(timing_points, TimingPointRef.MAIN_PHASE_START)
	if clean_text.find("主要阶段结束") != -1:
		_push_unique(timing_points, TimingPointRef.MAIN_PHASE_END)
	if clean_text.find("回合结束") != -1 or clean_text.find("回合结束时") != -1:
		_push_unique(timing_points, TimingPointRef.TURN_END)
	if clean_text.find("直到本回合结束前") != -1:
		_push_unique(timing_points, TimingPointRef.TURN_END)
	if clean_text.find("当你使用1个攻击骰前") != -1:
		_push_unique(timing_points, TimingPointRef.ATTACK_DECLARE)
	if clean_text.find("当你使用1个攻击骰后") != -1 or clean_text.find("当对方使用1个攻击骰后") != -1:
		_push_unique(timing_points, TimingPointRef.ATTACK_CREATED)
	if clean_text.find("造成伤害后") != -1 or clean_text.find("受到伤害后") != -1:
		_push_unique(timing_points, TimingPointRef.DAMAGE_AFTER)
	if clean_text.find("被抵挡后") != -1 or clean_text.find("被防御骰抵挡后") != -1:
		_push_unique(timing_points, TimingPointRef.ATTACK_BLOCKED)
	if clean_text.find("真实伤害时") != -1 or clean_text.find("真实伤害前") != -1:
		_push_unique(timing_points, TimingPointRef.TRUE_DAMAGE_BEFORE)
	if clean_text.find("回复") != -1:
		_push_unique(timing_points, TimingPointRef.HEAL_AFTER)
	if clean_text.find("通过技能消耗能力骰后") != -1:
		_push_unique(timing_points, TimingPointRef.SKILL_COST_PAID)
	if clean_text.find("选择任意玩家的1个能力骰") != -1 or clean_text.find("选择任意玩家的1个能力骰") != -1:
		prompt_kind = "select_die_then_zone"
	elif clean_text.find("防御骰区或冥想骰区") != -1:
		prompt_kind = "raincut_move"
	elif clean_text.find("取消该防御骰的效果") != -1:
		prompt_kind = "004_block_cancel_choice"
	elif clean_text.find("选择") != -1 and clean_text.find("能力骰") != -1:
		prompt_kind = "select_die"
	elif clean_text.find("从以下两项中选择") != -1:
		prompt_kind = "choice"
	if clean_text.find("任意玩家") != -1:
		notes.append("target:any_player")
	if clean_text.find("任意区域") != -1 or clean_text.find("另一个区域") != -1:
		notes.append("target:zone")
	if clean_text.find("能力骰") != -1:
		notes.append("target:die")
	if clean_text.find("取消") != -1:
		notes.append("interaction:cancel")
	if clean_text.find("真实伤害") != -1:
		notes.append("damage:true")
	match "%s|%s" % [card_id, slot]:
		"009|ultimate":
			_push_unique(timing_points, TimingPointRef.TRUE_DAMAGE_BEFORE)
		"013|left", "A08|left":
			_push_unique(timing_points, TimingPointRef.DAMAGE_AFTER)
		"028|left", "028|right", "A05|left", "A05|right":
			_push_unique(timing_points, TimingPointRef.DAMAGE_AFTER)
			_push_unique(timing_points, TimingPointRef.TURN_END)
		"013|right", "A08|right":
			_push_unique(timing_points, TimingPointRef.ATTACK_BLOCKED)
		"034|right", "A03|right":
			_push_unique(timing_points, TimingPointRef.ATTACK_CREATED)
			_push_unique(timing_points, TimingPointRef.DEFENSE_CHECK)
		"022|right":
			timing_points.erase(TimingPointRef.ATTACK_DECLARE)
			_push_unique(timing_points, TimingPointRef.ATTACK_CREATED)
	if timing_points.is_empty():
		_push_unique(timing_points, TimingPointRef.CONTINUOUS)
	return {
		"card_id": card_id,
		"slot": slot,
		"group": "A" if card_id.begins_with("A") else "C",
		"effect_kind": effect_kind,
		"timing_points": timing_points.duplicate(),
		"needs_prompt": prompt_kind != "" or not choice_points.is_empty(),
		"prompt_kind": prompt_kind,
		"is_continuous": clean_text.find("持续:") != -1,
		"notes": notes.duplicate(),
	}

func _push_unique(arr: Array, value):
	if not arr.has(value):
		arr.append(value)

func _group_prefix(group: String) -> String:
	match group:
		GROUP_CARD:
			return "C"
		GROUP_ANOTHER:
			return "A"
		GROUP_LEGEND:
			return "L"
		GROUP_TACTIC:
			return "T"
	return ""

func _stat_key_to_zone(stat_name: String) -> String:
	match stat_name:
		"防御":
			return "defense"
		"攻击":
			return "attack"
		"冥想":
			return "meditation"
	return "defense"
