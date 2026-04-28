extends Control

@onready var host_btn = $VBoxContainer/HostButton
@onready var join_btn = $VBoxContainer/JoinButton
@onready var leave_btn = $VBoxContainer/LeaveButton
@onready var ip_input = $VBoxContainer/IPInput
@onready var port_input = $VBoxContainer/PortInput
@onready var status_label = $StatusLabel

var hotseat_btn: Button

func _ready():
	NetworkManager.connection_established.connect(_on_connected)
	NetworkManager.connection_failed.connect(_on_connection_failed)
	NetworkManager.game_started.connect(_on_game_started)
	NetworkManager.player_disconnected.connect(_on_player_disconnected)
	
	hotseat_btn = Button.new()
	hotseat_btn.custom_minimum_size = Vector2(0, 40)
	hotseat_btn.add_theme_font_size_override("font_size", 24)
	hotseat_btn.text = "本地热座"
	$VBoxContainer.add_child(hotseat_btn)
	$VBoxContainer.move_child(hotseat_btn, 2)
	hotseat_btn.pressed.connect(_on_hotseat_pressed)
	
	host_btn.pressed.connect(_on_host_pressed)
	join_btn.pressed.connect(_on_join_pressed)
	leave_btn.pressed.connect(_on_leave_pressed)
	ip_input.text_submitted.connect(func(_text): _on_join_pressed())
	port_input.text_submitted.connect(func(_text): _on_join_pressed())

func _parse_join_port() -> int:
	var raw_text: String = port_input.text.strip_edges()
	if raw_text == "":
		return int(NetworkManager.DEFAULT_PORT)
	if not raw_text.is_valid_int():
		return -1
	var parsed: int = int(raw_text)
	if parsed < 1 or parsed > 65535:
		return -1
	return parsed

func _on_host_pressed():
	GameManager.disable_local_hotseat()
	if NetworkManager.host_game():
		GameManager.reset_match_bootstrap()
		status_label.text = "已在端口 %s 创建房间，等待对手加入。" % str(NetworkManager.DEFAULT_PORT)
		_set_in_room(true)

func _on_join_pressed():
	GameManager.disable_local_hotseat()
	var ip: String = ip_input.text.strip_edges()
	if ip == "":
		ip = "127.0.0.1"
	var port: int = _parse_join_port()
	if port == -1:
		status_label.text = "端口无效，请输入 1 到 65535 之间的数字。"
		return
	if NetworkManager.join_game(ip, port):
		GameManager.reset_match_bootstrap()
		status_label.text = "正在连接到 %s:%d..." % [ip, port]
		_set_in_room(true)

func _on_leave_pressed():
	NetworkManager.leave_game()
	GameManager.disable_local_hotseat()
	status_label.text = "已退出房间。"
	_set_in_room(false)

func _on_hotseat_pressed():
	NetworkManager.leave_game()
	GameManager.prepare_local_hotseat()
	status_label.text = "本地热座：玩家 1 选择神器组合"
	get_tree().change_scene_to_file("res://Scenes/DeckBuilder.tscn")

func _set_in_room(in_room: bool):
	host_btn.visible = not in_room
	join_btn.visible = not in_room
	ip_input.visible = not in_room
	port_input.visible = not in_room
	leave_btn.visible = in_room

func _on_player_disconnected(id):
	status_label.text = "对手已断开连接。"
	_set_in_room(false)

func _on_connected():
	status_label.text = "连接成功，等待房主开始对局。"

func _on_connection_failed():
	status_label.text = "连接失败。"
	_set_in_room(false)
	host_btn.disabled = false
	join_btn.disabled = false

func _on_game_started():
	status_label.text = "对局已开始，正在进入组卡界面。"
	# Switch to deck builder scene
	get_tree().change_scene_to_file("res://Scenes/DeckBuilder.tscn")
