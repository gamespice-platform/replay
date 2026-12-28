class_name GSKillcamFraming
extends RefCounted
## Where a killcam's camera goes, given the killer's eye: the eye itself, or behind the killer on a
## [GSCameraProbe] boom, looking down the aim and zoomed toward a distant victim so both read.

## Metres behind the killer's eye, at the base field of view.
var back: float = 2.6
## Metres to the right of it (over the shoulder away from a left-handed gun).
var side: float = 0.6
## Metres above it.
var lift: float = 0.5
## The narrowest field of view the zoom toward a far victim reaches, degrees.
var min_fov: float = 40.0
## Share of the screen's height a victim far down the aim should fill; 0 never zooms.
var victim_share: float = 0.15
## Distance looked down the aim when no victim is known, metres.
var aim_distance: float = 12.0

var probe: GSCameraProbe = null


func _init(world: World3D = null, mask: int = 1) -> void:
	probe = GSCameraProbe.new(world, mask)


## Forget the boom's eased length: the next frame is a cut.
func reset() -> void:
	probe.reset()


## {transform, fov} for [param mode] ([enum GSKillViewRules.Camera]) from the killer's [param eye]
## (-Z the aim) and [param base_fov]. [param target] is the victim's chest (Vector3) or null.
func place(mode: int, eye: Transform3D, base_fov: float, target: Variant = null, delta: float = 0.0) -> Dictionary:
	if mode != GSKillViewRules.Camera.BEHIND:
		return {"transform": eye, "fov": base_fov}
	var stage := GSKillcamHost.stage()
	if stage == null:
		return {"transform": eye, "fov": base_fov}
	return stage.call(&"behind", self, eye, base_fov, target, delta) # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a frame)
