class_name GSKillcamHost
extends Node

## The final killcam a game wraps around [GSKillcamBuffer] and [GSKillcam]: records frames and
## kills, replays the last kill at match end. Per-game differences are hooks (`state_fn`,
## `place_body_fn`, ...; see docs/killcam-host.md). Player ids are any one Variant kind.

var log_channel := "gs.killcam"

## Skip keys: the keys a player's hands are already on.
var skip_actions: PackedStringArray = ["ui_cancel"]

## Shown under the banner.
var skip_hint := "Jump to skip"

## Optional policy (`mp_killview_final`, `mp_killview_skip_grace`); null shows the final killcam always.
var rules: GSKillViewRules = null

## The id that means "nobody" (0 for int ids, &"" for names).
var no_id: Variant = 0

## Extra camera cull layers while it plays (a layer the local body sits on).
var camera_cull_extra: int = 0

## The killcam is over (or never began); the end-of-match flow goes on from here.
signal over(skipped: bool)

## Every player node to record, this frame.
var players_fn: Callable = Callable()

## Player node for a session id, or null.
var player_for_fn: Callable = Callable()

## Player node -> its id; default reads `player_id`.
var id_of_fn: Callable = func(p: Node) -> Variant: return p.get(&"player_id")

## Player node -> [feet, yaw, pitch, alive, eye height] as drawn; [] skips it. Required.
var state_fn: Callable = Callable()

## The [member state_fn] that [member rows_fn] stands in for. Set both: once a game or mod replaces [member state_fn] or
## [member id_of_fn], the rows come from those again.
var rows_for: Callable = Callable()

## (players: Array, ids: Array, shot: Dictionary) -> PackedInt32Array, optional: records many bodies in one call. It puts
## each player's id into [code]ids[/code] at his place and his row, unless empty, into [code]shot[/code] under that id, and
## returns the places it left, which [member id_of_fn] and [member state_fn] record.
var rows_fn: Callable = Callable()

## (player, feet, yaw, shown, pitch, speed, touched): poses one body. Fill `touched[player]` with what [member restore_body_fn] needs, once, before changing it.
var place_body_fn: Callable = Callable()

## Player node -> its body's pose as drawn (an opaque PackedFloat32Array, e.g. [code]GSHumanoidFigure.pose_record[/code]);
## empty keeps none. Without it a replayed body shows whatever its clip last left.
var pose_fn: Callable = Callable()

## (player) -> bool, optional: true keeps the pose [member pose_fn] last read for this body instead of reading the
## skeleton again, for a body that has changed no bone since (or too little to show: a far or unseen figure whose
## animation LOD skips frames). Without it every body is read at every pose. Presentation only: it changes what a replay draws.
var pose_unchanged_fn: Callable = Callable()

## (player, pose a, pose b, alpha): draws a recorded pose on a body [member place_body_fn] showed.
var apply_pose_fn: Callable = Callable()

## (player, row a, row b, alpha, is_victim): called for every body each replayed frame after it is placed, with the
## recorded rows either side of the moment, so a game can play what the rows say happened (a shot, a death).
var event_fn: Callable = Callable()

## Poses kept per second when there are no [member rules] (they say `mp_killview_pose_hz`); 0 keeps none.
var pose_hz: float = 30.0

## The [member pose_fn] and [member pose_unchanged_fn] that [member poses_fn] stands in for. Set all three: once a game or
## mod replaces either, the poses come from those again.
var poses_for: Callable = Callable()
var unchanged_for: Callable = Callable()

## (players: Array, ids: Array, last: Dictionary, held: Dictionary) -> PackedInt32Array, optional: records many bodies'
## poses in one call. It puts each player's pose, unless empty, into [code]held[/code] under his id: the one in
## [code]last[/code] while unchanged, else a read. Returns how many it kept, then the places it left, which
## [member pose_unchanged_fn] and [member pose_fn] record.
var poses_fn: Callable = Callable()

## The [member place_body_fn], [member apply_pose_fn] and [member event_fn] that [member draw_fn] stands in for. Set all
## three: once a game or mod replaces any of them, every body is drawn by those again.
var place_for: Callable = Callable()
var apply_for: Callable = Callable()
var event_for: Callable = Callable()

## (host, drawn, cull view, left) -> int, optional: draws the sample's bodies in one call; returns how many were out of
## view, or -1 when it drew none. What it leaves goes into [code]left[/code]: id -> true for a body to place, pose and
## tell (the killer and the victim always are), false for one that only needs its event.
var draw_fn: Callable = Callable()

## (player, touched[player]): puts back what [member place_body_fn] saved.
var restore_body_fn: Callable = Callable()

## The match winner's id, set before [method match_ended]: the final killcam replays the winner's newest kill held
## in the buffer, else the newest kill of all. null or [member no_id] (the default) is the newest kill of all.
var winner: Variant = null

## (kill data) -> bool: false skips the replay (a suicide, say).
var can_play_fn: Callable = func(_data: Dictionary) -> bool: return true

## Bodies a replay moved, player -> whatever the game saved for [member restore_body_fn].
var touched: Dictionary = {}

## The killcam's length in seconds; 0 disables.
var seconds_fn: Callable = func() -> float: return 7.0

## Seconds, monotonic. Injected by a test.
var now_fn: Callable = func() -> float: return Time.get_ticks_usec() / 1000000.0

## Shown as-is in the banner: the weapon id's words.
var weapon_name_fn: Callable = func(id: String) -> String: return id.capitalize()

## Weapon id -> Texture2D or null: the picture beside the weapon's name in the banner.
var weapon_icon_fn: Callable = Callable()

## Nodes hidden while the replay runs (the HUD, the view model): anything with `visible`.
var hide_while_playing: Array = []

## Where the camera sits ([enum GSKillViewRules.Camera]): the game's `mp_killview_camera`.
var camera_mode_fn: Callable = func() -> int: return GSKillViewRules.Camera.EYE

## (view: Dictionary) -> void, each frame of the replay and once with {} at its end: redraws the killer's
## screen from {camera, aux, fov}. aux is [method state_fn]'s row from index 5, as floats.
var present_fn: Callable = Callable()

## Layers the camera boom stops against (the map's).
var world_mask: int = 1

const _STAGE := &"GSSimKillcamStage"
static var _asked: bool = false
static var _stage: RefCounted = null

var buffer := GSKillcamBuffer.new()

## Every body's [member pose_fn] at [member pose_hz], on the same clock as [member buffer].
var poses := GSKillcamBuffer.new()
var killcam: GSKillcam = null
var camera: Camera3D = null

# What [member id_of_fn] was made as: [member rows_fn] reads the id the same way.
var _id_of_default: Callable = id_of_fn
var _previous_camera: Camera3D = null
var _framing: GSKillcamFraming = null
var _base_fov: float = 75.0
var _hidden: Dictionary = {}
var _posed_at: float = -INF
# Each body's last pose read by [member pose_fn], id -> PackedFloat32Array, for [member pose_unchanged_fn].
var _last_poses: Dictionary = {}
## Poses read through [member pose_fn] and kept from the last read through [member pose_unchanged_fn].
var poses_read: int = 0
var poses_kept: int = 0
# The last [method pose] call, redrawn by [method frame] over whatever the game's presentation drew since.
## What [member draw_fn] left of the last sample.
var _left: Dictionary = {} # perf-lint: allow untyped_array ids are whatever id_of_fn answers
var _again: Array = []
# Process frame of the last [method repose], and of the last [method pose] made after it in the same frame by
# something else (a replay's own frame_drawn): one seen last frame means the redraw would be drawn over again.
var _reposed_at: int = -1
var _posed_after: int = -2
var _reposing: bool = false
# Player id -> node, kept for one replay so a pose does not call player_for_fn for every body every frame.
var _nodes: Dictionary = {}
## Bodies well outside the replay camera's view (and farther than 5 m) are placed but not
## redrawn with their recorded pose that frame; the next frame in view draws it. 0 poses every body.
var cull_unseen: bool = true
## Player ids (as keys) posed every frame even when [member cull_unseen] would leave them undrawn: a body the game
## must have in its recorded pose although the replay camera is not looking at it (a suite comparing every body's
## bones, a spectator's own view of one).
var always_posed: Dictionary = {}
## Bodies left unposed by [member cull_unseen] since the host was made.
var poses_culled: int = 0


## gs-sim's GSSimKillcamStage, which records and poses the bodies; null (told once) without the native library.
static func stage() -> RefCounted:
	if not _asked:
		_asked = true
		if ClassDB.class_exists(_STAGE):
			_stage = ClassDB.instantiate(_STAGE)
		else:
			push_error("gs-replay: the killcam needs the gs-sim native library; nothing is replayed")
	return _stage


func _ready() -> void:
	killcam = GSKillcam.new()
	killcam.name = "Killcam"
	killcam.skip_actions = skip_actions
	killcam.icon_provider = func(id: String) -> Texture2D:
		return weapon_icon_fn.call(id) if weapon_icon_fn.is_valid() else null
	add_child(killcam)
	killcam.started.connect(_on_started)
	killcam.frame_drawn.connect(_apply)
	killcam.finished.connect(_on_finished)
	camera = Camera3D.new()
	camera.name = "KillcamCamera"
	add_child(camera)


func is_playing() -> bool:
	return killcam != null and killcam.is_active()


## Records this frame. Called once a frame after every body is presented; while a replay runs
## it re-applies the replayed frame over what presentation just drew. The record is taken first,
## of the live bodies: taken after, it would store the replayed positions as the present, and the
## next replay (a second death inside the buffer's window) would pose bodies where they stood in
## the first one.
func frame() -> void:
	if not is_playing() or killcam.state == GSKillcam.State.WAITING:
		_record()
	repose()


## Redraws the last [method pose] over what presentation drew this frame. Skipped while the replay posing the
## bodies (this host's killcam, a kill view's [member GSKillViewClient.stage]) did so after it last frame: it
## runs later this frame too and draws over the redraw, which at 32 bodies is the whole cost of a pose.
func repose() -> void:
	var at := Engine.get_process_frames()
	var drawn_later := _posed_after == at - 1
	_reposed_at = at
	if _again.is_empty() or drawn_later:
		return
	_reposing = true
	var _posed := pose(_again[0], _again[1], _again[2])
	_reposing = false


## A kill this client was told about.
func note_kill(killer_id: Variant, victim_id: Variant, weapon: String, headshot: bool = false) -> void:
	buffer.note_event(now_fn.call(), &"kill", {
		"killer": killer_id, "victim": victim_id, "weapon": weapon, "headshot": headshot,
	})


## The match ended: replay its last kill if there is one to show. False means [signal over] has
## already been emitted and nothing will play.
func match_ended() -> bool:
	if killcam == null or is_playing():
		return is_playing()
	killcam.max_seconds = maxf(float(seconds_fn.call()), 0.0)
	if rules != null:
		killcam.skip_grace = rules.skip_grace
		if not rules.final_killcam:
			over.emit(false)
			return false
	var by_winner: bool = winner != null and winner != no_id
	var kill := buffer.last_event(&"kill", "killer" if by_winner else "", winner)
	if kill.is_empty():
		kill = buffer.last_event(&"kill")
	var killer_id: Variant = kill["data"].get("killer", no_id) if not kill.is_empty() else no_id
	var killer: Node = _player(killer_id)
	if not killcam.enabled() or killer == null or not bool(can_play_fn.call(kill["data"])):
		over.emit(false)
		return false
	var victim: Node = _player(kill["data"].get("victim", no_id))
	var played := killcam.play(buffer, kill, {
		"killer": String(killer.get(&"display_name")),
		"victim": String(victim.get(&"display_name")) if victim != null else "",
		"weapon": weapon_name_fn.call(String(kill["data"].get("weapon", ""))),
		"weapon_id": String(kill["data"].get("weapon", "")),
		"hint": skip_hint,
	})
	if not played.ok:
		GSLog.debug(log_channel, "no final killcam", {"why": played.error.message})
		over.emit(false)
		return false
	return true


func skip() -> void:
	if killcam != null:
		killcam.skip()


func _player(id: Variant) -> Node:
	if id == no_id or not player_for_fn.is_valid():
		return null
	var p: Variant = player_for_fn.call(id)
	# Validity first: `is` on a freed body is a script error, not false.
	return p as Node if is_instance_valid(p) and p is Node else null


func _count_poses(done: Vector2i) -> void:
	poses_kept += done.x
	poses_read += done.y


func _record() -> void:
	var native := stage()
	if native == null or not players_fn.is_valid():
		return
	var now: float = now_fn.call()
	var shot := {}
	var players: Array = players_fn.call()
	var ids: Array = []
	ids.resize(players.size())
	if rows_fn.is_valid() and state_fn == rows_for and id_of_fn == _id_of_default:
		var left: PackedInt32Array = rows_fn.call(players, ids, shot)
		if not left.is_empty():
			native.call(&"record", players, [id_of_fn, state_fn], ids, shot, true, left) # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a frame)
	else:
		native.call(&"record", players, [id_of_fn, state_fn], ids, shot, false, PackedInt32Array()) # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a frame)
	var _kept := buffer.push_frame(now, shot)
	var hz := rules.pose_hz if rules != null else pose_hz
	if not _again.is_empty() or not pose_fn.is_valid() or hz <= 0.0 or now - _posed_at < 1.0 / hz - 0.001:
		return
	var held := {}
	var same := pose_unchanged_fn.is_valid()
	var hooks := [pose_fn, pose_unchanged_fn] # perf-lint: allow untyped_array two hooks for one call
	if poses_fn.is_valid() and pose_fn == poses_for and pose_unchanged_fn == unchanged_for:
		var left: PackedInt32Array = poses_fn.call(players, ids, _last_poses, held)
		poses_kept += left[0]
		poses_read += players.size() - left[0] - (left.size() - 1)
		if left.size() > 1:
			_count_poses(native.call(&"record_poses", players, ids, hooks, [_last_poses, held], true, left.slice(1))) # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a frame)
	else:
		_count_poses(native.call(&"record_poses", players, ids, hooks, [_last_poses, held], false, PackedInt32Array())) # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a frame)
	if same:
		_last_poses = held
	poses.window_seconds = buffer.window_seconds
	if poses.push_frame(now, held):
		_posed_at = now


func _on_started(_kill: Dictionary) -> void:
	_previous_camera = get_viewport().get_camera_3d() if is_inside_tree() else null
	if _previous_camera != null and _previous_camera != camera:
		camera.fov = _previous_camera.fov
		camera.cull_mask = _previous_camera.cull_mask | camera_cull_extra
	_base_fov = camera.fov
	if _framing != null:
		_framing.reset()
	camera.make_current()
	for n: Variant in hide_while_playing:
		if is_instance_valid(n) and (n as Object).get(&"visible") != null:
			_hidden[n] = bool((n as Object).get(&"visible"))
			(n as Object).set(&"visible", false)
	GSLog.info(log_channel, "final killcam", killcam.describe())


func _apply(s: Dictionary) -> void:
	var data: Dictionary = killcam.kill()["data"]
	var posed := pose(s, data.get("killer", no_id), data.get("victim", no_id))
	if not camera.current:
		camera.make_current()
	if posed.has("eye"):
		var v := place_camera(posed, _base_fov, get_process_delta_time())
		camera.global_transform = v["transform"]
		camera.fov = v["fov"]
		if present_fn.is_valid():
			present_fn.call({"camera": camera, "aux": posed.get("aux", PackedFloat32Array()), "fov": camera.fov, "behind": int(camera_mode_fn.call()) == GSKillViewRules.Camera.BEHIND})


## Poses every recorded body at [param time] on this client's own clock; see [method pose].
func pose_at(time: float, killer_id: Variant, victim_id: Variant) -> Dictionary:
	var s := buffer.sample(time)
	return {} if s.is_empty() else pose(s, killer_id, victim_id)


## Poses every body in sample [param s]; the killer's is drawn only when the camera is behind it.
## Returns {eye: the killer's eye Transform3D, target: the victim's chest} for what was recorded.
func pose(s: Dictionary, killer_id: Variant, victim_id: Variant) -> Dictionary:
	var a: Dictionary = s["a"]
	var b: Dictionary = s["b"]
	var alpha: float = s["alpha"]
	var behind := int(camera_mode_fn.call()) == GSKillViewRules.Camera.BEHIND
	var drawn := poses.sample(float(s["time"])) if apply_pose_fn.is_valid() and s.has("time") else {}
	# Empty until the replay's first pose: that frame's current camera is still the game's, not the replay's.
	var first := _again.is_empty()
	if _again.size() != 3:
		_again.resize(3)
	_again[0] = s
	_again[1] = killer_id
	_again[2] = victim_id
	if not _reposing and _reposed_at == Engine.get_process_frames():
		_posed_after = _reposed_at
	var out := {}
	var cull := _cull_view() if cull_unseen and not first and not drawn.is_empty() and not (drawn["a"] as Dictionary).is_empty() else []
	var all := _draw_in_one(drawn, cull)
	var native := stage()
	if native == null:
		return out
	return native.call(&"pose", self, s, drawn, cull, [killer_id, victim_id, behind, _left, not all]) # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a frame)


## Runs [member draw_fn] while the callables it stands in for are the ones set. True when every body is still to draw;
## false when only those in [member _left] are.
func _draw_in_one(drawn: Dictionary, cull: Array) -> bool: # perf-lint: allow untyped_array the view pose() already made
	if not draw_fn.is_valid() or place_body_fn != place_for or apply_pose_fn != apply_for or event_fn != event_for:
		return true
	_left.clear()
	var culled := int(draw_fn.call(self, drawn, cull, _left)) # perf-lint: allow dynamic_call one hook a frame, not one a body
	poses_culled += maxi(culled, 0)
	return culled < 0


## [origin, forward, cos of the half-angle a body must be inside] of the camera last frame drew, or [] when none is
## known.
func _cull_view() -> Array:
	var native := stage()
	return native.call(&"view", self) if native != null else [] # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a frame)


## The camera for a [method pose] result: the killer's eye, or behind the killer looking at the victim.
func place_camera(posed: Dictionary, base_fov: float, delta: float) -> Dictionary:
	if _framing == null:
		_framing = GSKillcamFraming.new(camera.get_world_3d() if is_inside_tree() else null, world_mask)
	_framing.probe.collision_mask = world_mask
	return _framing.place(int(camera_mode_fn.call()), posed["eye"], base_fov, posed.get("target"), delta)


## Puts back every body a replay moved.
func restore_bodies() -> void:
	_again.clear()
	_nodes.clear()
	for p: Variant in touched:
		if is_instance_valid(p) and restore_body_fn.is_valid():
			restore_body_fn.call(p, touched[p])
	touched.clear()


func _on_finished(skipped: bool) -> void:
	if present_fn.is_valid():
		present_fn.call({})
	restore_bodies()
	for n: Variant in _hidden:
		if is_instance_valid(n):
			(n as Object).set(&"visible", _hidden[n])
	_hidden.clear()
	if _previous_camera != null and is_instance_valid(_previous_camera):
		_previous_camera.make_current()
	_previous_camera = null
	over.emit(skipped)


func describe_lines() -> PackedStringArray:
	var out := buffer.describe_lines()
	if pose_unchanged_fn.is_valid():
		out.append("killcam poses: %d read, %d kept from the last read (body unchanged)" % [poses_read, poses_kept])
	if poses_culled > 0:
		out.append("killcam poses: %d left undrawn (body outside the replay camera's view)" % poses_culled)
	if killcam != null:
		out.append_array(killcam.describe_lines())
	return out
