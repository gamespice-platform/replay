extends Node

## GSKillcamBuffer and GSKillcam: the rewind picks the right frames, the kill is kept, the
## replay is slowed at the kill and bounded, a skip or a disabled killcam ends it at once.

const SECTIONS := 13
const CHECKS := 90
const STEP := 1.0 / 60.0

var _passed := 0
var _failed := 0
var _section_count := 0
var _sections_finished := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_test_buffer()
	_test_playback()
	_test_budget_and_stall()
	_test_skip_and_disabled()
	_test_icon()
	_test_host()
	_test_freed_body()
	_test_rows_fn()
	_test_pose_unchanged()
	_test_poses_fn()
	_test_draw_fn()
	await _test_repose()
	_test_cull()

	print("")
	print("%d sections, %d passed, %d failed" % [_section_count, _passed, _failed])
	if _section_count != SECTIONS or _sections_finished != SECTIONS:
		print("ERROR: %d of %d sections ran, %d to their end." % [_section_count, SECTIONS, _sections_finished])
		get_tree().quit(1)
		return
	if _passed + _failed != CHECKS:
		print("ERROR: %d checks ran, %d expected. A section aborted part-way." % [_passed + _failed, CHECKS])
		get_tree().quit(1)
		return
	get_tree().quit(1 if _failed > 0 else 0)


## Frames at 60 Hz from [param from] to [param to] seconds; frame["x"] is its own time.
func _fill(buffer: GSKillcamBuffer, from: float, to: float) -> void:
	var t := from
	while t <= to + 0.0001:
		var _ok := buffer.push_frame(t, {"x": t})
		t += STEP


func _test_buffer() -> void:
	_section("The buffer keeps a bounded window and rewinds to the right frames")
	var b := GSKillcamBuffer.new()
	b.window_seconds = 5.0
	_fill(b, 0.0, 20.0)
	_check(b.oldest_time() <= 15.0 and b.oldest_time() > 15.0 - 2.0 * STEP,
		"only the last 5 s are held, from one frame at or before the window (%.3f)" % b.oldest_time())
	_check(b.frame_count() <= int(5.0 / STEP) + 3, "and memory is bounded by it (%d frames)" % b.frame_count())
	_check(not b.push_frame(b.newest_time(), {}), "a frame not after the last is refused")

	var picked := b.frames_between(16.5, 19.5)
	_check(not picked.is_empty() and float(picked[0]["time"]) >= 16.5 and float(picked[0]["time"]) < 16.5 + STEP,
		"a rewind to 16.5 s starts at the first frame at or after it")
	_check(float(picked[picked.size() - 1]["time"]) <= 19.5 and float(picked[picked.size() - 1]["time"]) > 19.5 - STEP,
		"and ends at the last frame at or before 19.5 s")
	_check(picked.size() == int(round(3.0 / STEP)) or picked.size() == int(round(3.0 / STEP)) + 1,
		"and holds every frame between (%d)" % picked.size())

	var s := b.sample(17.0 + STEP * 0.25)
	var a_t: float = s["a"]["x"]
	var b_t: float = s["b"]["x"]
	_check(a_t <= 17.0 + STEP * 0.25 and b_t >= 17.0 + STEP * 0.25 and b_t - a_t < STEP * 1.5,
		"a sample sits between the two frames around it")
	_check(absf(lerpf(a_t, b_t, float(s["alpha"])) - (17.0 + STEP * 0.25)) < 0.0005,
		"and its alpha puts it at the instant asked for")
	_check(b.sample(0.0)["a"] == b.frames_between(0.0, 100.0)[0]["frame"] and float(b.sample(99.0)["alpha"]) == 1.0,
		"before the first frame or after the last it clamps")

	b.note_event(18.0, &"kill", {"killer": 3, "victim": 9})
	b.note_event(18.5, &"shot", {"by": 3})
	b.note_event(19.0, &"kill", {"killer": 4, "victim": 3})
	var last := b.last_event(&"kill")
	_check(not last.is_empty() and int(last["data"]["killer"]) == 4 and float(last["time"]) == 19.0,
		"the last kill is the newest one noted")
	_check(int(b.last_event(&"kill", "killer", 3)["data"]["victim"]) == 9 and b.last_event(&"kill", "killer", 7).is_empty(),
		"a kind and a field pick the newest matching event, or none")
	_check(b.events_between(17.5, 18.7).size() == 2 and b.events_between(17.5, 20.0, &"kill").size() == 2,
		"events are found by time and by kind")
	_fill(b, 20.0 + STEP, 23.5)
	_check(b.last_event(&"kill")["data"]["killer"] == 4 and b.events_between(0.0, 100.0, &"kill").size() == 1,
		"an event falls out with the window")
	b.max_events = 2
	for i in range(5):
		b.note_event(23.5, &"shot")
	_check(b.event_count() == 2, "and the event count is capped (%d)" % b.event_count())
	b.max_frames = 10
	_fill(b, 23.5 + STEP, 24.0)
	_check(b.frame_count() == 10, "as is the frame count (%d)" % b.frame_count())
	_done()


func _killcam(b: GSKillcamBuffer) -> GSKillcam:
	var k := GSKillcam.new()
	k.auto_process = false
	k.show_banner = true
	k.max_seconds = 7.0
	add_child(k)
	return k


func _test_playback() -> void:
	_section("A kill at the end of the match plays from before it, slowed at it, past it")
	var b := GSKillcamBuffer.new()
	_fill(b, 0.0, 10.0)
	b.note_event(10.0, &"kill", {"killer": 3})
	var k := _killcam(b)
	var seen: Array[float] = []
	var ended: Array = []
	k.frame_drawn.connect(func(s: Dictionary) -> void: seen.append(float(s["time"])))
	k.finished.connect(func(skipped: bool) -> void: ended.append(skipped))

	_check(k.play(b, b.last_event(&"kill"), {"killer": "Three", "weapon": "rifle"}).ok, "play is accepted")
	_check(k.state == GSKillcam.State.WAITING and seen.is_empty(),
		"and waits: the second after the kill has not been drawn yet")
	_check(k.banner != null and k.banner.visible and k.banner.killer_label.text == "Three"
		and k.banner.title_label.text == "FINAL KILLCAM" and k.banner.detail_label.text.contains("rifle"),
		"the banner is up with the title, the killer and the weapon")

	var t := 10.0
	while k.state == GSKillcam.State.WAITING and t < 13.0:
		t += STEP
		var _ok := b.push_frame(t, {"x": t})
		k.advance(STEP)
	_check(k.state == GSKillcam.State.PLAYING, "it starts once the buffer covers a second past the kill")
	_check(absf(k.window().x - 6.5) < 0.001 and absf(k.window().y - 11.0) < 0.001,
		"rewound 3.5 s before the kill, to 1 s after (%s)" % str(k.window()))
	_check(not seen.is_empty() and absf(seen[0] - 6.5) < 0.001, "the first frame drawn is the rewind's start")
	_check(k.speed_at(10.2) == k.slow_scale and k.speed_at(8.0) == 1.0, "slowed at the kill, full speed away from it")
	_check(absf(k.wall_seconds(6.5, 11.0, 10.0) - 5.5) < 0.001,
		"which makes 4.5 s of match take 5.5 s (%.2f)" % k.wall_seconds(6.5, 11.0, 10.0))

	var steps := 0
	while k.state == GSKillcam.State.PLAYING and steps < 2000:
		k.advance(STEP)
		steps += 1
	var ordered := true
	for i in range(1, seen.size()):
		ordered = ordered and seen[i] >= seen[i - 1]
	_check(ordered and absf(seen[seen.size() - 1] - 11.0) < 0.001, "frames run forward and end at 11 s")
	_check(absf(steps * STEP - 5.5) < 0.1, "in about 5.5 s of real time (%.2f)" % (steps * STEP))
	_check(ended == [false] and not k.banner.visible, "finished, not skipped, and the banner is down")
	k.free()
	_done()


func _test_budget_and_stall() -> void:
	_section("The budget shortens the rewind, never the kill; a stalled stream does not hold it")
	var b := GSKillcamBuffer.new()
	_fill(b, 0.0, 12.0)
	b.note_event(10.0, &"kill")
	var k := _killcam(b)
	k.max_seconds = 4.0
	var _r := k.play(b, b.last_event(&"kill"))
	_check(k.state == GSKillcam.State.PLAYING, "a buffer already past the kill plays at once")
	_check(k.window().x > 6.5 and k.window().x < 10.0 and absf(k.window().y - 11.0) < 0.001,
		"a 4 s budget starts later (%.2f) and still ends after the kill" % k.window().x)
	_check(k.wall_seconds(k.window().x, k.window().y, 10.0) <= 4.0, "and fits the budget")
	k.skip()

	var stalled := GSKillcamBuffer.new()
	_fill(stalled, 0.0, 10.0)
	stalled.note_event(10.0, &"kill")
	var _r2 := k.play(stalled, stalled.last_event(&"kill"))
	var waited := 0
	while k.state == GSKillcam.State.WAITING and waited < 1000:
		k.advance(STEP)
		waited += 1
	_check(k.state == GSKillcam.State.PLAYING and waited * STEP < 1.6,
		"with no frames after the kill it plays what it has after %.2f s" % (waited * STEP))
	_check(absf(k.window().y - 10.0) < 0.001, "and ends where the buffer ends")

	var ended: Array = []
	k.finished.connect(func(skipped: bool) -> void: ended.append(skipped))
	var total := waited * STEP
	while k.state != GSKillcam.State.IDLE and total < 30.0:
		k.advance(STEP)
		total += STEP
	_check(ended.size() == 1 and total <= k.max_seconds + STEP, "the whole thing stays inside max_seconds (%.2f)" % total)
	k.free()
	_done()


func _test_skip_and_disabled() -> void:
	_section("A skip ends it at once; a disabled killcam never starts")
	var b := GSKillcamBuffer.new()
	_fill(b, 0.0, 12.0)
	b.note_event(10.0, &"kill")
	var k := _killcam(b)
	var ended: Array = []
	var drawn: Array = []
	k.finished.connect(func(skipped: bool) -> void: ended.append(skipped))
	k.frame_drawn.connect(func(_s: Dictionary) -> void: drawn.append(1))
	var _r := k.play(b, b.last_event(&"kill"))
	k.advance(0.5)

	var press := InputEventAction.new()
	press.action = &"ui_cancel"
	press.pressed = true
	k._unhandled_input(press)
	_check(ended.is_empty() and k.state != GSKillcam.State.IDLE, "a skip key inside the grace second is ignored")
	k.advance(0.6)
	k._unhandled_input(press)
	_check(ended == [true] and k.state == GSKillcam.State.IDLE, "the skip action ends it, skipped")
	_check(not k.banner.visible, "and takes the banner down")

	var again := k.play(b, b.last_event(&"kill"))
	k.banner.skip_pressed.emit()
	_check(again.ok and ended == [true, true], "the banner's skip button does the same")
	_check(not k.banner.skip_pressed.is_connected(k.skip), "and lets go of the button after")

	ended.clear()
	drawn.clear()
	k.max_seconds = 0.0
	var off := k.play(b, b.last_event(&"kill"))
	k.advance(1.0)
	_check(not off.ok and off.error.code == GSError.CODE_STATE and not k.enabled(), "max_seconds 0 refuses to play")
	_check(ended.is_empty() and drawn.is_empty() and k.state == GSKillcam.State.IDLE and not k.banner.visible,
		"and nothing is drawn, shown or finished")

	k.max_seconds = 7.0
	var early := GSKillcamBuffer.new()
	_fill(early, 11.0, 12.0)
	_check(not k.play(early, {"time": 10.0}).ok, "a kill from before the buffer is refused")
	_check(not k.play(b, {}).ok, "as is no kill at all")

	# A match end: the frames after the kill are not in yet, and the wait for them is as long as the grace.
	var live := GSKillcamBuffer.new()
	_fill(live, 0.0, 10.0)
	live.note_event(10.0, &"kill")
	ended.clear()
	var _waiting := k.play(live, live.last_event(&"kill"))
	var t := 10.0
	while k.state == GSKillcam.State.WAITING and t < 13.0:
		t += STEP
		var _ok := live.push_frame(t, {"x": t})
		k.advance(STEP)
	_check(k.state == GSKillcam.State.PLAYING and t - 10.0 >= k.skip_grace - STEP,
		"the wait for the picture outlasts the grace (%.2f s)" % (t - 10.0))
	k._unhandled_input(press)
	_check(ended.is_empty() and k.state == GSKillcam.State.PLAYING, "a skip key on the first frame drawn is ignored")
	k.advance(k.skip_grace)
	k._unhandled_input(press)
	_check(ended == [true], "and skips once the grace has been on screen")
	k.free()
	_done()


func _test_icon() -> void:
	_section("A weapon icon sits beside the weapon name when a provider gives one")
	var b := GSKillcamBuffer.new()
	_fill(b, 0.0, 10.0)
	b.note_event(10.0, &"kill", {"killer": 3})
	var kill := b.last_event(&"kill")
	var tex := ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGBA8))
	var asked: Array = []
	var plain := _killcam(b)
	var _p := plain.play(b, kill, {"killer": "A", "weapon": "Rifle"})
	_check(not plain.banner.icon_rect.visible and plain.banner.detail_label.text.contains("Rifle"),
		"no provider: text only, as before")
	var k := GSKillcam.new()
	k.auto_process = false
	k.icon_provider = func(id: String) -> Texture2D:
		asked.append(id)
		return tex if id == "rifle" else null
	add_child(k)
	var _r := k.play(b, kill, {"killer": "A", "weapon": "Rifle", "weapon_id": "rifle"})
	_check(k.banner.icon_rect.visible and k.banner.icon_rect.texture == tex and asked == ["rifle"],
		"the provider is asked the weapon id and its texture is shown")
	_check(k.banner.detail_label.text.contains("Rifle"), "the name stays beside it")
	k.banner.present({"killer": "A", "weapon": "Sword", "weapon_id": "sword"})
	_check(not k.banner.icon_rect.visible and k.banner.icon_rect.texture == null, "a null from the provider hides the icon")
	k.banner.present({"killer": "A", "weapon": "rifle"})
	_check(k.banner.icon_rect.visible and asked.back() == "rifle", "without weapon_id the weapon is the id")
	_done()


class FakeBody extends Node3D:
	var display_name := "Fake"


func _test_host() -> void:
	_section("GSKillcamHost records through the game's hooks, replays the last kill and puts the bodies back")
	var killer := FakeBody.new()
	var victim := FakeBody.new()
	add_child(killer)
	add_child(victim)
	victim.position = Vector3(5.0, 0.0, 0.0)
	var clock := [0.0]
	var by_id := {&"k": killer, &"v": victim}
	var h := GSKillcamHost.new()
	h.no_id = &""
	h.players_fn = func() -> Array: return [killer, victim]
	h.player_for_fn = func(id: StringName) -> Variant: return by_id.get(id)
	h.id_of_fn = func(p: Node) -> Variant: return &"k" if p == killer else &"v"
	h.state_fn = func(p: Node) -> Array: return [(p as Node3D).position, 0.0, 0.0, true, 1.6]
	h.place_body_fn = func(p: Node3D, feet: Vector3, _y: float, shown: bool, _pi: float, _sp: float, touched: Dictionary) -> void:
		if not touched.has(p):
			touched[p] = [p.position, p.visible]
		p.visible = shown
		p.position = feet
	h.restore_body_fn = func(p: Node3D, saved: Array) -> void:
		p.position = saved[0]
		p.visible = saved[1]
	h.now_fn = func() -> float: return clock[0]
	h.seconds_fn = func() -> float: return 7.0
	h.camera_mode_fn = func() -> int: return GSKillViewRules.Camera.EYE
	h.can_play_fn = func(d: Dictionary) -> bool: return d["killer"] != d["victim"]
	h.pose_fn = func(_p: Node) -> PackedFloat32Array: return PackedFloat32Array([clock[0]])
	var drawn := {}
	h.apply_pose_fn = func(p: Node, a: PackedFloat32Array, b: PackedFloat32Array, t: float) -> void:
		drawn[p] = lerpf(a[0], b[0], t)
	var seen := {}
	h.event_fn = func(p: Node, ra: Array, rb: Array, _t: float, is_victim: bool) -> void:
		seen[p] = [ra.size(), rb.size(), is_victim]
	add_child(h)
	h.killcam.auto_process = false
	var ended: Array = []
	h.over.connect(func(skipped: bool) -> void: ended.append(skipped))
	while clock[0] < 9.5:
		clock[0] += STEP
		killer.position = Vector3(clock[0], 0.0, 0.0)
		h.frame()
		if absf(clock[0] - 8.0) < STEP * 0.5:
			h.note_kill(&"k", &"v", "rifle")
		if absf(clock[0] - 8.5) < STEP * 0.5:
			h.note_kill(&"v", &"k", "pistol")
	_check(h.buffer.frame_count() > 400 and h.buffer.last_event(&"kill")["data"]["killer"] == &"v",
		"frames and the kills (with StringName ids) went into the buffer")
	h.winner = &"k"
	_check(h.match_ended() and h.is_playing(), "the match's end starts the replay of the winner's kill, not the last one")
	h.killcam.advance(STEP)
	_check(h.camera.current and h.camera.global_position.y > 1.0, "the host's camera takes over at the killer's eye")
	_check(not killer.visible and victim.visible, "the killer's body is hidden in the eye view, the victim's shown")
	_check(drawn.has(victim) and not drawn.has(killer), "a shown body is drawn in its recorded pose, the hidden killer's is not")
	var shown_at := [0.0]
	h.killcam.frame_drawn.connect(func(s: Dictionary) -> void: shown_at[0] = s["time"])
	var worst := 0.0
	var n := 0
	while h.is_playing() and n < 1000:
		h.killcam.advance(STEP)
		if h.is_playing():
			worst = maxf(worst, absf(float(drawn.get(victim, -1.0)) - shown_at[0]))
		n += 1
	_check(worst < 0.001, "every replayed frame's pose is the one recorded at its moment (worst %.4f s off)" % worst)
	_check(h.poses.frame_count() < h.buffer.frame_count() * 0.6 and h.poses.frame_count() > 200,
		"poses are kept at pose_hz (%d), not every frame (%d)" % [h.poses.frame_count(), h.buffer.frame_count()])
	_check(seen.get(victim, []) == [5, 5, true] and seen.get(killer, []) == [5, 5, false],
		"event_fn is called for every body with the rows either side, and says which is the victim")
	_check(ended == [false] and h.touched.is_empty(), "it ends inside the budget and clears the moved bodies")
	_check(is_equal_approx(killer.position.x, 9.5) and killer.visible, "and restore_body_fn put the killer back")
	ended.clear()
	h.note_kill(&"k", &"k", "rifle")
	_check(not h.match_ended() and ended == [false], "can_play_fn refusing (a suicide) goes straight on")
	h.queue_free()
	killer.queue_free()
	victim.queue_free()
	_done()


func _test_freed_body() -> void:
	_section("GSKillcamHost drops a cached body freed since, without a script error")
	var first := FakeBody.new()
	var second := FakeBody.new()
	add_child(first)
	add_child(second)
	var by_id := {&"k": first}
	var h := GSKillcamHost.new()
	h.no_id = &""
	h.player_for_fn = func(id: StringName) -> Variant: return by_id.get(id)
	var row := {&"k": [Vector3.ZERO, 0.0, 0.0, true, 1.6]}
	var sample := {"a": row, "b": row, "alpha": 0.0}
	h.pose(sample, &"", &"")
	_check(h._nodes.get(&"k") == first, "a body is found and cached")
	# `is` before is_instance_valid on a freed body is a script error that aborts the lookup (FC headless_sim_host, #12480).
	first.free()
	by_id[&"k"] = second
	h.pose(sample, &"", &"")
	_check(h._nodes.get(&"k") == second, "a cached body freed since is looked up again")
	var gone := FakeBody.new()
	gone.free()
	by_id[&"k"] = gone
	h._nodes.clear()
	_check(h._player(&"k") == null, "a freed body handed back by player_for_fn reads as none")
	h.free()
	second.queue_free()
	_done()


func _test_rows_fn() -> void:
	_section("GSKillcamHost records through rows_fn, unless the hooks it stands in for were replaced")
	var a := FakeBody.new()
	var b := FakeBody.new()
	add_child(a)
	add_child(b)
	var clock := [0.0]
	var asked: Array = []
	var h := GSKillcamHost.new()
	h.players_fn = func() -> Array: return [a, b]
	h.state_fn = func(p: Node) -> Array:
		asked.append(p)
		return ["script"]
	h.now_fn = func() -> float: return clock[0]
	h.rows_for = h.state_fn
	h.rows_fn = func(_players: Array, ids: Array, shot: Dictionary) -> PackedInt32Array:
		ids[0] = 71
		shot[71] = ["native"]
		return PackedInt32Array([1])
	add_child(h)
	h.killcam.auto_process = false
	var record := func() -> Dictionary:
		asked.clear()
		clock[0] += STEP
		h.frame()
		return h.buffer.sample(clock[0])["b"]
	var got: Dictionary = record.call()
	_check(got.get(71) == ["native"] and got.size() == 2, "a row rows_fn wrote is recorded (%s)" % got)
	_check(asked == [b], "and only the place it returned is asked of state_fn")
	h.id_of_fn = func(p: Node) -> Variant: return 1 if p == a else 2
	got = record.call()
	_check(got == {1: ["script"], 2: ["script"]}, "a game's own id_of_fn is asked for every body (%s)" % got)
	h.id_of_fn = h._id_of_default
	h.state_fn = func(p: Node) -> Array: return ["mod"] if p == a else []
	got = record.call()
	_check(got.values() == [["mod"]], "and so is a state_fn set later (%s)" % got)
	h.queue_free()
	a.queue_free()
	b.queue_free()
	_done()


func _test_pose_unchanged() -> void:
	_section("GSKillcamHost keeps an unchanged body's last pose without reading it again")
	var near := FakeBody.new()
	var far := FakeBody.new()
	add_child(near)
	add_child(far)
	var clock := [0.0]
	var frame := [0]
	var reads := {near: 0, far: 0}
	var h := GSKillcamHost.new()
	h.no_id = &""
	h.players_fn = func() -> Array: return [near, far]
	h.id_of_fn = func(p: Node) -> Variant: return &"n" if p == near else &"f"
	h.state_fn = func(p: Node) -> Array: return [(p as Node3D).position, 0.0, 0.0, true, 1.6]
	h.now_fn = func() -> float: return clock[0]
	# The far body's figure moves its bones on every fourth frame only, like an animation LOD step of 4.
	h.pose_fn = func(p: Node) -> PackedFloat32Array:
		reads[p] += 1
		return PackedFloat32Array([float(frame[0] - (frame[0] % 4 if p == far else 0))])
	h.pose_unchanged_fn = func(p: Node) -> bool: return p == far and frame[0] % 4 != 0
	add_child(h)
	h.killcam.auto_process = false
	h.pose_hz = 60.0
	for i in 40:
		frame[0] = i
		clock[0] += STEP
		h.frame()
	var wrong := 0
	for f in h.poses.frames_between(0.0, 10.0):
		var at := int(round(float(f["time"]) / STEP)) - 1
		var held: Dictionary = f["frame"]
		if float((held[&"n"] as PackedFloat32Array)[0]) != float(at) or float((held[&"f"] as PackedFloat32Array)[0]) != float(at - at % 4):
			wrong += 1
	_check(h.poses.frame_count() == 40 and wrong == 0, "every kept pose is the one the body showed then (%d of %d wrong)" % [wrong, h.poses.frame_count()])
	_check(reads[near] == 40, "a body that changes is read at every pose (%d)" % reads[near])
	_check(reads[far] == 10 and h.poses_read == 50 and h.poses_kept == 30,
		"an unchanged one only when it moved (%d reads, %d kept)" % [reads[far], h.poses_kept])
	var far_frames := h.poses.frame_count()
	h.pose_fn = func(p: Node) -> PackedFloat32Array:
		return PackedFloat32Array() if p == far else PackedFloat32Array([0.0])
	# Hidden on frame 41 (nothing read), then said unchanged: there is no last read to keep.
	h.pose_unchanged_fn = func(p: Node) -> bool: return p != far or frame[0] != 41
	for i in [41, 42]:
		frame[0] = i
		clock[0] += STEP
		h.frame()
	var last: Dictionary = h.poses.sample(clock[0])["b"]
	_check(h.poses.frame_count() == far_frames + 2 and last.has(&"n") and not last.has(&"f"),
		"a body with no pose to read keeps none, so nothing stale is carried for it")
	_check(Array(h.describe_lines()).any(func(l: String) -> bool: return l.contains("kept from the last read")),
		"describe_lines reports reads and kept poses")
	h.queue_free()
	near.queue_free()
	far.queue_free()
	_done()


func _test_poses_fn() -> void:
	_section("GSKillcamHost records poses through poses_fn, unless the hooks it stands in for were replaced")
	var a := FakeBody.new()
	var b := FakeBody.new()
	add_child(a)
	add_child(b)
	var clock := [0.0]
	var asked: Array = []
	var h := GSKillcamHost.new()
	h.players_fn = func() -> Array: return [a, b]
	h.id_of_fn = func(p: Node) -> Variant: return 1 if p == a else 2
	h.state_fn = func(_p: Node) -> Array: return [Vector3.ZERO, 0.0, 0.0, true, 1.6]
	h.now_fn = func() -> float: return clock[0]
	h.pose_fn = func(p: Node) -> PackedFloat32Array:
		asked.append(p)
		return PackedFloat32Array([1.0])
	h.pose_unchanged_fn = func(_p: Node) -> bool: return false
	h.poses_for = h.pose_fn
	h.unchanged_for = h.pose_unchanged_fn
	h.poses_fn = func(_players: Array, ids: Array, last: Dictionary, held: Dictionary) -> PackedInt32Array:
		held[ids[0]] = last.get(ids[0], PackedFloat32Array([7.0]))
		return PackedInt32Array([1 if last.has(ids[0]) else 0, 1])
	add_child(h)
	h.killcam.auto_process = false
	h.pose_hz = 60.0
	var record := func() -> Dictionary:
		asked.clear()
		clock[0] += STEP
		h.frame()
		return h.poses.sample(clock[0])["b"]
	var got: Dictionary = record.call()
	_check(got == {1: PackedFloat32Array([7.0]), 2: PackedFloat32Array([1.0])} and asked == [b],
		"a pose poses_fn held is recorded, and only the place it left is asked of pose_fn (%s)" % got)
	got = record.call()
	_check(got.size() == 2 and h.poses_read == 3 and h.poses_kept == 1, "its reads and kept poses are counted (%d, %d)" % [h.poses_read, h.poses_kept])
	h.pose_unchanged_fn = func(p: Node) -> bool: return p == b
	got = record.call()
	_check(asked == [a] and got.size() == 2, "a pose_unchanged_fn set later is asked for every body")
	h.pose_unchanged_fn = h.unchanged_for
	h.pose_fn = func(_p: Node) -> PackedFloat32Array: return PackedFloat32Array([3.0])
	got = record.call()
	_check(got == {1: PackedFloat32Array([3.0]), 2: PackedFloat32Array([3.0])}, "and so is a pose_fn (%s)" % got)
	h.queue_free()
	a.queue_free()
	b.queue_free()
	_done()


func _test_draw_fn() -> void:
	_section("GSKillcamHost draws bodies through draw_fn, unless a hook it stands in for was replaced")
	var bodies: Array = []
	for i in 4:
		bodies.append(FakeBody.new())
		add_child(bodies[i])
	var placed: Array = []
	var told: Array = []
	var h := GSKillcamHost.new()
	h.no_id = -1
	h.players_fn = func() -> Array: return bodies
	h.id_of_fn = func(p: Node) -> Variant: return bodies.find(p)
	h.player_for_fn = func(id: int) -> Variant: return bodies[id]
	h.place_body_fn = func(p: Node3D, _f: Vector3, _y: float, _shown: bool, _pi: float, _sp: float, _touched: Dictionary) -> void:
		placed.append(bodies.find(p))
	h.apply_pose_fn = func(_p: Node, _a: PackedFloat32Array, _b: PackedFloat32Array, _alpha: float) -> void: pass
	h.event_fn = func(p: Node, _ra: Array, _rb: Array, _alpha: float, _is_victim: bool) -> void: told.append(bodies.find(p))
	h.place_for = h.place_body_fn
	h.apply_for = h.apply_pose_fn
	h.event_for = h.event_fn
	var answer := [2]
	h.draw_fn = func(_h: Object, _drawn: Dictionary, _cull: Array, left: Dictionary) -> int:
		if answer[0] >= 0:
			left.merge({0: true, 1: true, 2: false})
		return answer[0]
	add_child(h)
	h.killcam.auto_process = false
	var row := [Vector3.ZERO, 0.0, 0.0, true, 1.6]
	var rows := {0: row, 1: row, 2: row, 3: row}
	var pose := func() -> void:
		placed.clear()
		told.clear()
		h.pose({"a": rows, "b": rows, "alpha": 0.5}, 0, 1)
	pose.call()
	_check(placed == [0, 1] and told == [0, 1, 2], "only the bodies it left are placed, and the ones left an event told (%s, %s)" % [placed, told])
	_check(h.poses_culled == 2, "the bodies it found out of view are counted (%d)" % h.poses_culled)
	answer[0] = -1
	pose.call()
	_check(placed == [0, 1, 2, 3] and told == placed, "a draw_fn that drew none leaves every body")
	answer[0] = 2
	h.event_fn = func(p: Node, _ra: Array, _rb: Array, _alpha: float, _is_victim: bool) -> void: told.append(bodies.find(p))
	pose.call()
	_check(placed == [0, 1, 2, 3] and told == placed, "and so does an event_fn set later")
	h.queue_free()
	for b: Node in bodies:
		b.queue_free()
	_done()


func _test_repose() -> void:
	_section("GSKillcamHost redraws the last pose over presentation, unless the replay draws after it")
	var killer := FakeBody.new()
	var victim := FakeBody.new()
	add_child(killer)
	add_child(victim)
	var clock := [0.0]
	var placed := [0]
	var by_id := {&"k": killer, &"v": victim}
	var h := GSKillcamHost.new()
	h.no_id = &""
	h.players_fn = func() -> Array: return [killer, victim]
	h.player_for_fn = func(id: StringName) -> Variant: return by_id.get(id)
	h.id_of_fn = func(p: Node) -> Variant: return &"k" if p == killer else &"v"
	h.state_fn = func(p: Node) -> Array: return [(p as Node3D).position, 0.0, 0.0, true, 1.6]
	h.place_body_fn = func(p: Node3D, feet: Vector3, _y: float, _shown: bool, _pi: float, _sp: float, touched: Dictionary) -> void:
		placed[0] += 1
		if not touched.has(p):
			touched[p] = [p.position, p.visible]
		p.position = feet
	h.restore_body_fn = func(p: Node3D, saved: Array) -> void: p.position = saved[0]
	h.now_fn = func() -> float: return clock[0]
	h.seconds_fn = func() -> float: return 7.0
	add_child(h)
	h.killcam.auto_process = false
	while clock[0] < 5.0:
		clock[0] += STEP
		victim.position = Vector3(clock[0], 0.0, 0.0)
		h.frame()
		if absf(clock[0] - 4.0) < STEP * 0.5:
			h.note_kill(&"k", &"v", "rifle")
	var live := victim.position
	var _played := h.match_ended()
	h.killcam.advance(STEP)
	# Two frames on, the replay's last draw is not the previous frame's: the next frame() redraws.
	await get_tree().process_frame
	await get_tree().process_frame
	# A frame: the game's frame() (presentation already drawn), then the replay's own frame_drawn after it.
	var per_frame: Array[int] = []
	for i in 3:
		await get_tree().process_frame
		placed[0] = 0
		h.frame()
		per_frame.append(placed[0])
		h.killcam.advance(STEP)
	_check(per_frame == [2, 0, 0], "frame() redraws until it sees the replay draw after it, then leaves it to the replay (%s)" % [per_frame])
	await get_tree().process_frame
	placed[0] = 0
	h.frame()
	_check(placed[0] == 0, "the frame after one the replay drew, it still expects it")
	await get_tree().process_frame
	victim.position = Vector3(99.0, 0.0, 0.0)
	placed[0] = 0
	h.repose()
	_check(placed[0] == 2 and victim.position.x < 6.0, "a frame after one with no replay draw is redrawn over what presentation drew")
	h.skip()
	placed[0] = 0
	h.repose()
	_check(placed[0] == 0 and not h.is_playing() and victim.position == live,
		"and nothing is redrawn once the replay is over (%d placed, playing %s, %s)" % [placed[0], h.is_playing(), victim.position])
	h.queue_free()
	killer.queue_free()
	victim.queue_free()
	_done()


func _test_cull() -> void:
	_section("GSKillcamHost leaves a body outside the replay camera's view undrawn, and looks its bodies up once")
	var killer := FakeBody.new()
	var behind := FakeBody.new()
	var ahead := FakeBody.new()
	var close := FakeBody.new()
	var bodies: Array[FakeBody] = [killer, behind, ahead, close]
	for b in bodies:
		add_child(b)
	# The killer looks down -Z from the origin.
	behind.position = Vector3(0.0, 0.0, 30.0)
	ahead.position = Vector3(0.0, 0.0, -30.0)
	close.position = Vector3(0.0, 0.0, 3.0)
	var clock := [0.0]
	var lookups := [0]
	var ids := {killer: &"k", behind: &"b", ahead: &"a", close: &"c"}
	var by_id := {&"k": killer, &"b": behind, &"a": ahead, &"c": close}
	var h := GSKillcamHost.new()
	h.no_id = &""
	h.players_fn = func() -> Array: return bodies
	h.player_for_fn = func(id: StringName) -> Variant:
		lookups[0] += 1
		return by_id.get(id)
	h.id_of_fn = func(p: Node) -> Variant: return ids[p]
	h.state_fn = func(p: Node) -> Array: return [(p as Node3D).position, 0.0, 0.0, true, 1.6]
	h.place_body_fn = func(p: Node3D, feet: Vector3, _y: float, shown: bool, _pi: float, _sp: float, touched: Dictionary) -> void:
		if not touched.has(p):
			touched[p] = [p.position, p.visible]
		p.visible = shown
		p.position = feet
	h.restore_body_fn = func(p: Node3D, saved: Array) -> void:
		p.position = saved[0]
		p.visible = saved[1]
	h.now_fn = func() -> float: return clock[0]
	h.seconds_fn = func() -> float: return 7.0
	h.pose_fn = func(_p: Node) -> PackedFloat32Array: return PackedFloat32Array([clock[0]])
	var drawn := {}
	h.apply_pose_fn = func(p: Node, _a: PackedFloat32Array, _b: PackedFloat32Array, _t: float) -> void:
		drawn[p] = int(drawn.get(p, 0)) + 1
	add_child(h)
	h.killcam.auto_process = false
	while clock[0] < 5.0:
		clock[0] += STEP
		h.frame()
		if absf(clock[0] - 4.0) < STEP * 0.5:
			h.note_kill(&"k", &"c", "rifle")
	var _played := h.match_ended()
	_check(drawn.get(behind, 0) == 1 and drawn.get(ahead, 0) == 1,
		"the replay's first frame draws every body: the camera in use is still the game's (%d, %d)" % [drawn.get(behind, 0), drawn.get(ahead, 0)])
	for i in 20:
		h.killcam.advance(STEP)
	_check(drawn.get(behind, 0) <= 2 and h.poses_culled >= 18,
		"a far body behind the replay camera is not drawn again (%d draws, %d left undrawn)" % [drawn.get(behind, 0), h.poses_culled])
	_check(drawn.get(ahead, 0) >= 20 and drawn.get(close, 0) >= 20,
		"a body in view and a near one behind it are drawn every frame (%d, %d)" % [drawn.get(ahead, 0), drawn.get(close, 0)])
	var looked: int = lookups[0]
	for i in 10:
		h.killcam.advance(STEP)
	_check(lookups[0] == looked, "the bodies are looked up once for a replay, not every frame (%d more)" % (lookups[0] - looked))
	var before: int = drawn.get(behind, 0)
	h.always_posed = {&"b": true}
	for i in 4:
		h.killcam.advance(STEP)
	_check(int(drawn.get(behind, 0)) - before == 4, "a body in always_posed is drawn every frame although unseen (%d of 4)" % (int(drawn.get(behind, 0)) - before))
	h.always_posed = {}
	h.skip()
	h.cull_unseen = false
	drawn.clear()
	var _again_played := h.match_ended()
	for i in 4:
		h.killcam.advance(STEP)
	_check(drawn.get(behind, 0) >= 3, "with cull_unseen off every body is drawn (%d)" % drawn.get(behind, 0))
	h.queue_free()
	for b in bodies:
		b.queue_free()
	_done()


func _section(title: String) -> void:
	_section_count += 1
	print("")
	print("-- %s" % title)


func _done() -> void:
	_sections_finished += 1


func _check(condition: bool, what: String) -> void:
	if condition:
		_passed += 1
		print("   ok   %s" % what)
	else:
		_failed += 1
		print("  FAIL  %s" % what)
