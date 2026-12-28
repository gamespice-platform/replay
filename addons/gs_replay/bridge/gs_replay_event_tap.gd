class_name GSReplayEventTap
extends RefCounted

## Records every game event a bus fires, with its data and whether a hook cancelled it.
## Duck-typed on an [code]event_fired(event)[/code] signal so GameSpice Server is not required.
## Cancelled events are kept by default (what somebody tried matters for moderation); sessions in data become their [code]describe()[/code].

const CHANNEL := "replay"

var recorder: GSReplayRecorder = null

## [code]func() -> int[/code]: the server's current tick. Required — a bus knows nothing
## about ticks.
var tick_fn: Callable = Callable()

## The replay channel events are recorded on.
var channel: StringName = &"events"

## Only these event names. Empty records every event.
var names: PackedStringArray = PackedStringArray()

var include_cancelled: bool = true

## Hears the bus and records (gs-sim's [code]GSSimReplayEventTap[/code]).
var _native: RefCounted = GSNativeHooks.make(&"GSSimReplayEventTap", "game events are not recorded to a replay")
var _bus: Object = null
var _recorded: int = 0
var _failed: int = 0


func attach(bus: Object) -> GSResult:
	if bus == null or not bus.has_signal("event_fired"):
		return GSResult.fail(GSError.CODE_INVALID, "That has no event_fired signal to record.")
	if not tick_fn.is_valid():
		return GSResult.fail(GSError.CODE_INVALID, "An event tap needs tick_fn: the bus does not know the tick.")
	if _native == null:
		return GSResult.fail(GSError.CODE_STATE, "An event tap needs GameSpice Sim's native library.")
	detach()
	_bus = bus
	_native.call(&"serve", self)
	bus.connect("event_fired", Callable(_native, &"event"))
	return GSResult.success(self)


func detach() -> void:
	if _bus != null and is_instance_valid(_bus):
		var heard := Callable(_native, &"event")
		if _bus.is_connected("event_fired", heard):
			_bus.disconnect("event_fired", heard)
	_bus = null


## Asked by the native half when the recorder turned an event down.
func _refused(event_name: String, result: GSResult) -> void:
	_failed += 1
	GSLog.debug(CHANNEL, "event not recorded", {"event": event_name, "why": str(result.error)})


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"replay event tap: %s, %d recorded, %d refused, on '%s'%s" % [
			"attached" if _bus != null else "detached", _recorded, _failed, channel,
			"" if names.is_empty() else " (%s)" % ", ".join(names),
		],
	])
