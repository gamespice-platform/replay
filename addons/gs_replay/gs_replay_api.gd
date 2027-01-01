extends RefCounted

## GameSpice Replay's API level. The rule for bumping it is on [GSAddonApi].

# 1: before this file (absent reads as 1). 2: killcam (GSKillcamBuffer, GSKillcam, GSKillcamBanner). 3: kill view (GSKillViewRules, Ring, Clip, Player).
# 4: GSKillcamFraming, mp_killview_camera. 5: GSKillViewServer/Client, Clip.pack/unpack. 6: GSKillcamHost.
# 7: Host pose_fn/apply_pose_fn/poses, mp_killview_pose_hz, clip v3 (AUX 12). 8: GSKillcamHost.event_fn. 9: GSKillcam.wait_for_frames (a kill view clip starts at once). 10: Host.pose_unchanged_fn.
# 11: Host.repose() (skipped while a replay posing after it will draw over it), Host.cull_unseen. 12: Host.always_posed.
# 13: GSKillViewRing.is_due / cache_newest, GSKillViewServer.eye_due (an eyes_fn builds only the eyes the ring keeps).
# 14: GSKillcamHost.winner (the final killcam is the winner's kill), GSKillcamBuffer.last_event(kind, field, value).
# 15: GSKillcamHost.rows_fn / rows_for (many bodies' rows in one call).
# 16: GSKillcamHost.poses_fn / poses_for / unchanged_for (many bodies' poses in one call).
# 17: GSKillcamHost.draw_fn / place_for / apply_for / event_for (many bodies drawn in one call).
# 18: the kill view and killcam run in gs-sim (GSSimKillViewEyes, GSSimKillcamStage); GSKillViewRing.native_track and cache_newest are gone.
# 19: the killcam's clock and the kill view's frame run in gs-sim (GSSimKillcam, GSSimKillViewSolo); GSKillViewClip.view_at is gone.
# 20: Gone with the move into GameSpice Sim (needs 1129): GSReplayChunk.prefix_bytes, frame and frame_size,
#     GSKillcamHost.place_camera.
const LEVEL := 20
const OLDEST := 20
