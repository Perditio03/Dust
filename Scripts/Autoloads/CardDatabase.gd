extends Node

var cards_data: Dictionary = {}

signal data_loaded

func _ready():
	if CardCatalog.data_loaded.is_connected(_on_card_catalog_loaded) == false:
		CardCatalog.data_loaded.connect(_on_card_catalog_loaded)
	load_local_data()

func load_local_data():
	cards_data = {}
	data_loaded.emit()

func _on_card_catalog_loaded():
	cards_data = {}
	data_loaded.emit()

func get_artifact(id: String) -> Dictionary:
	return CardCatalog.get_artifact(id)

func get_legend(id: String) -> Dictionary:
	return CardCatalog.get_legend(id)

func get_tactic(id: String) -> Dictionary:
	return CardCatalog.get_tactic(id)

func get_another_artifact(id: String) -> Dictionary:
	return CardCatalog.get_another_artifact(id)

func get_all_column_1_artifacts() -> Array:
	return get_cards_by_column(1)

func get_all_column_2_artifacts() -> Array:
	return get_cards_by_column(2)

func get_all_column_3_artifacts() -> Array:
	return get_cards_by_column(3)

func get_cards_by_column(column_index: int) -> Array:
	var result: Array = []
	for card in CardCatalog.get_cards_by_column(column_index):
		var entry: Dictionary = card.get("raw", {}).duplicate(true)
		entry["id"] = card["raw_id"]
		entry["is_another"] = bool(card.get("is_another", false))
		entry["parsed_stats"] = card.get("stats", {}).duplicate(true)
		entry["max_stacks"] = int(card.get("max_stacks", -1))
		result.append(entry)
	return result

func parse_stats(stats_str: String) -> Dictionary:
	return CardCatalog.parse_stats(stats_str)

func _parse_dice_dist(dist_str: String) -> Array:
	return CardCatalog.parse_dice_dist(dist_str)
