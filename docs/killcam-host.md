<p align="right"><a href="../README.md">← Back to README</a></p>

# GSKillcamHost

The final killcam a game plays at the match's end, from what the client already drew (no new traffic). It wraps `GSKillcamBuffer` and `GSKillcam`, and was a ~250-line fork in each game; what differs between games is a hook.

## Wiring

```gdscript
var host := GSKillcamHost.new()
host.skip_actions = ["gs_fps_jump", "ui_cancel"]
host.skip_hint = "Jump to skip"
host.players_fn = func() -> Array: return game.players()
host.player_for_fn = func(id: Variant) -> Variant: return game.player_for(id)
host.state_fn = _state_of          # player -> [feet, yaw, pitch, alive, eye height] as drawn
host.place_body_fn = _place_body   # (player, feet, yaw, shown, pitch, speed, touched)
host.restore_body_fn = _restore    # (player, touched[player])
host.seconds_fn = func() -> float: return game.rule("killcam")
host.over.connect(_go_to_scoreboard)
add_child(host)
```

Call `host.frame()` once a frame after the bodies are presented, `host.note_kill(killer, victim, weapon)` for every kill, `host.match_ended()` at the end (false means `over` has already fired).

While a replay runs, `frame()` (or `repose()` on a frame that does not record) redraws the last pose over what presentation drew. When the replay's own `frame_drawn` posed the bodies after that call on the previous frame (the host's killcam, or a kill view whose `stage` is this host, processing after the caller), the redraw is skipped: it would be drawn over again in the same frame.

With `cull_unseen` (on by default) a body farther than 5 m and outside the replay camera's view (plus 25 degrees) is placed but not posed that frame; `poses_culled` counts them. Ids in `always_posed` (keys of a Dictionary) are posed every frame anyway: a suite that compares every body's bones with the recording sets the bodies it compares there instead of turning culling off.

## Hooks

| Hook | Default | For |
| --- | --- | --- |
| `players_fn`, `player_for_fn` | none | the players to record, a player for an id |
| `id_of_fn` | `p.player_id` | the id a row is stored under (int or StringName; set `no_id` to `&""` for names) |
| `state_fn` | none | the drawn state of a body |
| `rows_fn`, `rows_for` | unset | `(players, ids, shot) -> PackedInt32Array`: records many bodies in one call (a native kernel) and returns the places it left to `id_of_fn` and `state_fn`. Used only while `state_fn` is the callable in `rows_for` and `id_of_fn` is the default, so replacing either is never ignored (level 15) |
| `place_body_fn`, `restore_body_fn` | none | pose a body, put it back; `touched` is the dictionary to save into, once, before the first change |
| `pose_fn`, `apply_pose_fn` | unset | record each body's skeleton pose (`GSHumanoidFigure.pose_record`) and draw it back (`pose_apply(a, b, alpha)`) on every shown body; see below |
| `pose_unchanged_fn` | unset | `(player) -> bool`: true when the body has changed no bone since `pose_fn` last read it, so that pose is kept again without a read; see below |
| `poses_fn`, `poses_for`, `unchanged_for` | unset | `(players, ids, last, held) -> PackedInt32Array`: records many bodies' poses in one call (a native kernel); returns how many it kept from `last`, then the places it left to `pose_unchanged_fn` and `pose_fn`. Used only while those two are the callables in `unchanged_for` and `poses_for`, so replacing either is never ignored (level 16) |
| `draw_fn`, `place_for`, `apply_for`, `event_for` | unset | `(host, drawn, cull, left) -> int`: draws the bodies of the sample being posed in one call (a native kernel); returns how many were out of view (-1: it drew none) and fills `left` with id -> true for a body to place, pose and tell, false for one that only needs `event_fn`. Used only while `place_body_fn`, `apply_pose_fn` and `event_fn` are the callables in the other three, so replacing any is never ignored (level 17) |
| `event_fn` | unset | `(player, row a, row b, alpha, is_victim)` for every body each replayed frame after it is placed: the recorded rows either side of the moment (state_fn's `[feet, yaw, pitch, alive, eye height] + aux`), so a game can play what they say happened, a shot by the aux's fire counter or a death by `alive` turning false (API level 8) |
| `can_play_fn` | always | refuse a replay (a suicide) |
| `winner` | null, the newest kill | the match winner's id, set before `match_ended()`: the final killcam is the winner's newest held kill, else the newest kill (level 14) |
| `camera_mode_fn`, `world_mask` | the killer's eye, layer 1 | `GSKillViewRules.Camera` and the boom's mask |
| `present_fn` | unset | `(view: Dictionary)` each frame with `{camera, aux, fov, behind}` and `{}` at the end: draw the killer's viewmodel and HUD |
| `camera_cull_extra` | 0 | layers the camera also draws (a local body's layer) |
| `weapon_name_fn`, `weapon_icon_fn`, `hide_while_playing`, `seconds_fn`, `now_fn` | see the script | banner, HUD hiding, length, a test clock |
| `rules` | null | a `GSKillViewRules`: `mp_killview_final` 0 skips the final killcam, `mp_killview_skip_grace` ignores skip keys until the replay has been on screen that long |

## Bodies in their recorded pose

`place_body_fn` alone gets a position, a yaw, a pitch and a speed, and a figure animated from those inside a replay frame plays a clip that has had no time to blend in: the rest pose (a T-pose). With `pose_fn` set the host keeps every body's pose in `poses`, a second buffer on the same clock, at `mp_killview_pose_hz` (`rules.pose_hz`, or `pose_hz` without rules; default 30, 0 keeps none), and calls `apply_pose_fn` after `place_body_fn` for each shown body with the two poses around the replayed moment. A GameSpice Player Char person is 812 bytes a pose: 24 KB a second per body at 30 Hz, 8 s of 16 players about 3 MB, held on the client only and never sent.

Reading a pose is one engine call per bone (Godot has no bulk getter), about 43 a person, and that is most of what recording costs. A figure under an animation LOD step (gs-player-char's `anim_step`: 2, 4 or 8 for a far, offscreen or unseen body) changes no bone on the frames it skips, so a game can set `pose_unchanged_fn` to say so and the host keeps the pose it read last (a PackedFloat32Array is shared, not copied). The host never decides this itself: without the hook every body is read at every pose. `poses_read` and `poses_kept` count both, and `describe_lines` reports them while the hook is set.

`pose_at`, `restore_bodies`, `world_mask` and `buffer` are also what `GSKillViewClient.stage` expects, so the host is the kill view's stage as it stands.
