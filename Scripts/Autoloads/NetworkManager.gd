extends Node

signal connection_established
signal connection_failed
signal player_connected(id)
signal player_disconnected(id)
signal game_started

const DEFAULT_PORT = 10246
const MAX_PLAYERS = 2

var peer = ENetMultiplayerPeer.new()
var is_host = false
var players = {} # Store player info: id -> data

func _ready():
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

func host_game(port: int = DEFAULT_PORT):
	var error = peer.create_server(port, MAX_PLAYERS)
	if error != OK:
		printerr("Cannot host: " + str(error))
		return false
	multiplayer.multiplayer_peer = peer
	is_host = true
	players[multiplayer.get_unique_id()] = {"name": "Host", "ready": true}
	print("Hosting on port " + str(port))
	return true

func join_game(ip: String, port: int = DEFAULT_PORT):
	var error = peer.create_client(ip, port)
	if error != OK:
		printerr("Cannot join: " + str(error))
		return false
	multiplayer.multiplayer_peer = peer
	is_host = false
	print("Joining " + ip + ":" + str(port))
	return true

func _on_peer_connected(id):
	print("Player connected: " + str(id))
	players[id] = {"name": "Client", "ready": true}
	player_connected.emit(id)
	
	if is_host and players.size() == MAX_PLAYERS:
		print("Game ready to start!")
		# Sync initial game state
		start_game()

func _on_peer_disconnected(id):
	print("Player disconnected: " + str(id))
	players.erase(id)
	player_disconnected.emit(id)

func _on_connected_to_server():
	print("Connected to server successfully!")
	connection_established.emit()

func _on_connection_failed():
	print("Connection failed!")
	connection_failed.emit()

func leave_game():
	if peer:
		peer.close()
	is_host = false
	players.clear()
	print("Left game and disconnected.")

func _on_server_disconnected():
	print("Server disconnected!")
	leave_game()
	
func start_game():
	if not is_host: return
	
	# Determine first player randomly
	var p_ids = players.keys()
	randomize()
	var first_player_idx = randi() % 2
	var first_player = p_ids[first_player_idx]
	var second_player = p_ids[1 - first_player_idx]
	
	# Notify clients to start game
	rpc("client_start_game", first_player, second_player)
	GameManager.initialize_game(first_player, second_player)

@rpc("authority", "call_local", "reliable")
func client_start_game(first_player_id: int, second_player_id: int):
	print("Starting game... First player is " + str(first_player_id))
	game_started.emit()
	if not is_host:
		GameManager.initialize_game(first_player_id, second_player_id)
