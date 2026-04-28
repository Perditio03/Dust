extends Control

var col_idx: int = -1
var is_me: bool = false

signal dropped(col_idx, is_me, data)

func _can_drop_data(at_position, data):
	if typeof(data) == TYPE_DICTIONARY and data.has("type") and data["type"] == "dice":
		return true
	return false

func _drop_data(at_position, data):
	dropped.emit(col_idx, is_me, data)
