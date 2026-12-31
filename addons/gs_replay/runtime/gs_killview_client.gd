class_name GSKillViewClient
extends Node

## The client half of the kill view: plays the clip the server sent on this player's death from behind
## the killer's eye (or behind them, `mp_killview_camera` 1) on its own camera, hides
## what [member hide_fn] names meanwhile, and hands the screen back when it ends or is skipped.

const CHANNEL := "replay.killview.client"

## The replay is over; [param skipped] when the victim cut it short.
signal over(skipped: bool)

## The victim skipped: ask the server to respawn.
signal respawn_requested

var kv: GSKillViewPlayer = null
var camera: Camera3D = null

## The killer's crosshair overlay, drawn only at the eye.
var crosshair: Crosshair = null

## () -> Array: the nodes to hide while a replay runs (the HUD, the view model).
var hide_fn: Callable = Callable()

## (view: Dictionary) -> void, each frame of a replay and once with {} at its end: redraws the killer's
## screen (viewmodel, HUD) from {camera, aux, fov, cursor}. Assign it to show more than the world.
var present_fn: Callable = Callable()

## Optional final-killcam recorder that poses the bodies around the kill, duck-typed: `buffer`
## ([GSKillcamBuffer] with "kill" events {killer, victim}), `pose_at(time, killer, victim) -> {target}`,
## `restore_bodies()`, `world_mask`. Null leaves the world as it is.
var stage: Object = null

var _framing: GSKillcamFraming = null
var _kill_at: float = NAN
var _killer: int = 0
var _victim: int = 0
var _posed: Dictionary = {}
var _previous_camera: Camera3D = null
var _hidden: Dictionary = {}
var _aux := PackedFloat32Array()
var _native_view := GSSimKillcam.new()


## Builds the player, camera and crosshair under this node.
func setup(rules: GSKillViewRules) -> void:
	kv = GSKillViewPlayer.new(rules)
	kv.name = "KillView"
	add_child(kv)
	kv.moment.connect(_native_view.view_moment.bind(self))
	kv.state.connect(_native_view.view_state.bind(self))
	kv.view.connect(_native_view.view_eye.bind(self))
	kv.finished.connect(_native_view.view_finished.bind(self))
	kv.respawn_requested.connect(_native_view.view_respawn.bind(self))
	camera = Camera3D.new()
	camera.name = "KillViewCamera"
	add_child(camera)
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	crosshair = Crosshair.new()
	crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crosshair.visible = false
	layer.add_child(crosshair)


func is_active() -> bool:
	return kv != null and kv.is_active()


## Starts the replay of a server clip; [param info] may carry `killer`, `weapon`, `victim_id`.
## False when it did not start (off, already running, a bad clip).
func play(clip: Dictionary, info: Dictionary) -> bool:
	return GSSimKillcam.play_view(self, clip, info)


func describe() -> Dictionary:
	return {"active": is_active(), "killer": _killer, "victim": _victim, "hidden": _hidden.size()}


func describe_lines() -> PackedStringArray:
	return PackedStringArray(["kill view: %s, killer %d, victim %d" % ["playing" if is_active() else "idle", _killer, _victim]])


## The killer's crosshair: four ticks round a gap, at the recorded point of the screen (0..1).
class Crosshair extends Control:
	var at := Vector2(0.5, 0.5):
		set(v):
			at = v
			queue_redraw()

	func _draw() -> void:
		var c := Vector2(size.x * at.x, size.y * at.y)
		var col := Color(1.0, 0.25, 0.2)
		for d: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			draw_line(c + d * 4.0, c + d * 11.0, col, 2.0)
