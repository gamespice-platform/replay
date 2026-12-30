class_name GSKillcam
extends Node

## A killcam: replays a [GSKillcamBuffer] around one kill, slowed at the moment, skippable.
## Draws nothing: each frame emits [signal frame_drawn] with the buffer's sample. The clock is GameSpice Sim's
## ([code]GSSimKillcam[/code]), on a node of its own under this one; without the library no killcam plays.
## [method play] may precede the post-kill frames; it waits up to [member post_seconds] plus a margin.

const CHANNEL := "replay"

enum State { IDLE, WAITING, PLAYING }

## Playback began; [param kill] is the buffer's event {time, kind, data}.
signal started(kill: Dictionary)

## One replayed instant: {time, a, b, alpha} from [method GSKillcamBuffer.sample], plus
## "kill_time" and "progress" (0 to 1).
signal frame_drawn(sample: Dictionary)

## Over, by its end, a skip, or a buffer that never covered the kill.
signal finished(skipped: bool)

## Seconds replayed before the kill.
@export_range(0.0, 10.0, 0.1) var pre_seconds: float = 3.5

## Seconds replayed after the kill.
@export_range(0.0, 5.0, 0.1) var post_seconds: float = 1.0

## Seconds each side of the kill played at [member slow_scale].
@export_range(0.0, 3.0, 0.05) var slow_seconds: float = 0.5

## Playback speed around the kill.
@export_range(0.05, 1.0, 0.05) var slow_scale: float = 0.5

## The whole killcam, waiting included, never runs longer than this; 0 disables it.
@export_range(0.0, 30.0, 0.5) var max_seconds: float = 7.0

## Input actions that skip it; any one pressed skips.
@export var skip_actions: PackedStringArray = PackedStringArray(["ui_cancel", "ui_accept"])

## Seconds from the first frame drawn that skip keys are ignored, and the whole wait before it (the banner's button
## still works). Counted from the picture, not [method play]: the wait for the frames after the kill is as long.
@export_range(0.0, 5.0, 0.1) var skip_grace: float = 1.0

## Whether the player may skip (input or the banner's button); off hides the button.
@export var skip_allowed: bool = true

## Advance on every drawn frame; off for a test that calls [method advance] itself.
@export var auto_process: bool = true

## Build and show a [GSKillcamBanner] when none is assigned.
@export var show_banner: bool = true

## What is shown over the replay. Assign one of your own before [method play] to restyle it.
var banner: GSKillcamBanner = null

## Weapon id -> Texture2D or null, handed to the banner it builds; null keeps the text only.
var icon_provider: Callable = Callable()

## False when the buffer already holds the whole clip (a recorded kill view): start at once, never wait for frames
## that will not come while the banner covers the live scene.
var wait_for_frames: bool = true

var buffer: GSKillcamBuffer = null
var state: State = State.IDLE

var _kill: Dictionary = {}
var _kill_time: float = 0.0
var _from: float = 0.0
var _to: float = 0.0
var _pos: float = 0.0
var _waited: float = 0.0
var _elapsed: float = 0.0
# Seconds since the first frame was drawn; [member _elapsed] counts the wait too, for the budget.
var _shown: float = 0.0
var _clock: RefCounted = GSNativeHooks.make(&"GSSimKillcam", "no killcam plays")


func _init() -> void:
	if _clock != null:
		add_child(_clock.ticker(self), false, Node.INTERNAL_MODE_FRONT)


func _unhandled_input(event: InputEvent) -> void:
	if state == State.IDLE or event.is_echo() or _shown < skip_grace:
		return
	for action in skip_actions:
		if InputMap.has_action(action) and event.is_action_pressed(action):
			get_viewport().set_input_as_handled()
			if skip_allowed:
				GSLog.info(CHANNEL, "killcam skipped by a key", {"action": action, "shown": _shown})  # perf-lint: allow alloc once per skip
			request_skip()
			return


func enabled() -> bool:
	return max_seconds > 0.0


func is_active() -> bool:
	return state != State.IDLE


## Starts the killcam for [param kill] (an event from [param p_buffer]); [param info] goes to the
## banner (title, killer, victim, weapon, hint). Fails with CODE_STATE when disabled, already
## running, or the buffer holds nothing from before the kill.
func play(p_buffer: GSKillcamBuffer, kill: Dictionary, info: Dictionary = {}) -> GSResult:
	if not enabled() or _clock == null:
		return GSResult.fail(GSError.CODE_STATE, "The killcam is disabled (max_seconds 0, or no GameSpice Sim).")
	if state != State.IDLE:
		return GSResult.fail(GSError.CODE_STATE, "A killcam is already running.")
	if p_buffer == null or kill.is_empty() or not kill.has("time"):
		return GSResult.fail(GSError.CODE_STATE, "No kill to replay.")
	var kill_time := float(kill["time"])
	if p_buffer.frame_count() == 0 or p_buffer.oldest_time() > kill_time:
		return GSResult.fail(GSError.CODE_STATE, "The buffer holds nothing from before the kill.")

	buffer = p_buffer
	_kill = kill
	_kill_time = kill_time
	_waited = 0.0
	_elapsed = 0.0
	_shown = 0.0
	state = State.WAITING
	if show_banner:
		if banner == null:
			banner = GSKillcamBanner.new()
			banner.icon_provider = icon_provider
			add_child(banner)
		banner.skip_pressed.connect(request_skip, CONNECT_ONE_SHOT)
	if banner != null:
		banner.present(info)
		if banner.skip_button != null:
			banner.skip_button.visible = skip_allowed
	GSLog.debug(CHANNEL, "killcam waiting for the frames after the kill", {"kill_time": kill_time})
	_clock.try_start(self)
	return GSResult.success()


## Moves the replay on by [param delta] real seconds.
func advance(delta: float) -> void:
	if _clock != null:
		_clock.advance(self, delta)


## A player's skip: honoured only while [member skip_allowed].
func request_skip() -> void:
	if skip_allowed:
		skip()


func skip() -> void:
	if state != State.IDLE:
		_finish(true)


## The playback speed at replayed instant [param t].
func speed_at(t: float) -> float:
	return _clock.speed_at(self, t) if _clock != null else 1.0


## Real seconds it takes to replay from [param from] to [param to] around [param kill_time].
func wall_seconds(from: float, to: float, kill_time: float) -> float:
	return _clock.wall_seconds(self, from, to, kill_time) if _clock != null else 0.0


## The replayed span, [from, to], once playing.
func window() -> Vector2:
	return Vector2(_from, _to)


func kill_time() -> float:
	return _kill_time


func kill() -> Dictionary:
	return _kill


func progress() -> float:
	return 0.0 if _to <= _from else clampf((_pos - _from) / (_to - _from), 0.0, 1.0)


func _finish(skipped: bool) -> void:
	state = State.IDLE
	if banner != null:
		if banner.skip_pressed.is_connected(request_skip):
			banner.skip_pressed.disconnect(request_skip)
		banner.dismiss()
	GSLog.debug(CHANNEL, "killcam over", {"skipped": skipped})
	finished.emit(skipped)


func describe() -> Dictionary:
	return {
		"state": State.keys()[state], "kill_time": _kill_time, "from": _from, "to": _to,
		"at": _pos, "max_seconds": max_seconds,
	}


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"killcam: %s, kill at %.2f, window %.2f-%.2f, at %.2f, budget %.1f s" % [
			State.keys()[state], _kill_time, _from, _to, _pos, max_seconds,
		],
	])
