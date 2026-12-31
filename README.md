[![Replay - GameSpice addon](https://raw.githubusercontent.com/gamespice-platform/replay/main/docs/banner.png)](https://moddingcommunity.com/a/71-gs-replay)

Records what a dedicated server decided during a match (snapshots, events, chat, commands) so the match can be played back later: to watch it, to review it, or as evidence when somebody is reported.

Requires Godot 4.7+.

A record is a tick, a channel name and a payload: raw bytes, or any plain value such as a Dictionary, an Array, numbers, strings or vectors. The addon never looks inside a payload, so the same format works for a shooter, a racing timer or a lobby.

| Feature | How it works |
| --- | --- |
| Seeking | Every few seconds the recorder asks the game for a keyframe (a full copy of its state). Playback jumps to any tick by starting from the nearest keyframe and playing forward. |
| Crash safe | Chunks (one second by default) are saved as soon as they are complete. A crashed server leaves a file that plays up to its last whole chunk. |
| Tamper evident | Each chunk has a hash that also covers the chunk before it, so changing, removing or reordering any part is caught. Give the recorder a key and the hashes become HMACs only the key holder can make. |
| Small files | Chunks are compressed (zstd by default). A file that reaches its size limit is finished cleanly. |
| "Save that" | The most recent play is kept in memory and any part of it can be written out as a normal replay. |

## What it looks like

![The killcam banner](https://raw.githubusercontent.com/gamespice-platform/replay/main/docs/killcam.jpg)

The killcam banner, in a demo scene with placeholder data.

## Install / Getting started

1. Get [Godot 4.7+](https://godotengine.org/download).
2. Either use [GameSpice Bootstrap](https://github.com/gamespice-platform/bootstrap), which clones every project and links the addons, or copy `addons/gs_replay/` and [GameSpice Core](https://github.com/gamespice-platform/core)'s `addons/gs_core/` into your project and enable gs-replay in *Project > Project Settings > Plugins*.

```bash
git clone https://github.com/gamespice-platform/replay
cp -r replay/addons/gs_replay your-project/addons/   # then enable the plugin (copy gs_core too)
```

GameSpice Core is the only dependency.

## What it does

| Feature | State |
| --- | --- |
| Record snapshots, events, chat and commands on a dedicated server | Works |
| Compressed chunks (zstd by default) with a size cap and crash-safe chunking | Works |
| Playback with seek, speed, pause and channel filter (`GSReplayPlayer`) | Works |
| Tamper check: a changed chunk is refused | Works |
| Kill view and killcam host | Documented in `docs/killview.md`; not covered in this README |

## Recording

```gdscript
var config := GSReplayConfig.new()
config.load_layered()                                    # lets the settings below change without a rebuild

var rec := GSReplayRecorder.new()
rec.configure(config, 64)                                # 64 ticks per second
rec.keyframe_fn = func(_tick: int) -> Variant: return game.capture_state()
var header := GSReplayHeader.make("fc", "dm_box", 64, players)
rec.start(header, "user://replays/match.dreplay")

# every server tick, before anything of that tick is recorded:
rec.advance(tick)
rec.record_value(tick, &"events", {"kill": [attacker, victim]})
rec.record(tick, &"snapshot", snapshot_bytes)

var evidence: Dictionary = rec.stop().value              # path, final hash, tick range, size
```

To save the last thirty seconds while still recording:

```gdscript
rec.save_clip("user://replays/clip.dreplay", 30.0)
```

A clip starts at the keyframe before the time you asked for, so it can be a little longer. It plays, seeks and verifies like any other replay.

## Playing back

`GSReplayPlayer` emits records and your game applies them:

```gdscript
var player := GSReplayPlayer.new()
add_child(player)
player.state_reset.connect(func(tick, state): game.restore_state(state))   # after a seek
player.record_played.connect(func(record): game.apply(record.channel, record.value()))
player.finished.connect(func(): show_end_screen())

player.open("user://replays/match.dreplay")             # refused if any chunk was changed
player.play()

# every frame:
player.poll()
```

| Call | Does |
| --- | --- |
| `set_speed(2.0)` | Playback speed. Default 1.0; any positive value (no upper or lower limit). Zero or a negative value is refused with an error and returns `false`. |
| `pause()`, `resume()` | Pause and resume. |
| `seek(tick)` | Jump to any tick. |
| `set_channels(["chat", "events"])` | Play only these channels. |
| `step_ticks(1)` | Move forward exactly one tick. |

## Connecting a server

Two small bridges record from other addons without depending on them:

- `GSReplayEventTap` records every event a server's event bus fires, including ones a hook cancelled. Use `attach(bus)` and `detach()`.
- `GSReplayNetTap` records the snapshot stream a netcode manager sends to one peer.

## Settings

`GSReplayConfig` is layered like every GameSpice config: inspector defaults, then a JSON file, then the environment, then the command line. Times are in seconds.

```bash
GS_REPLAY_COMPRESSION=deflate <your server> --replay-ring-seconds=300
```

| Setting | Default | What it does |
| --- | --- | --- |
| `directory` | `user://replays` | Where finished replays are written. |
| `chunk_seconds` | 1.0 | How much one chunk holds, and so the most a crash can lose. |
| `chunk_kib` | 256 | A chunk is closed early at this size. |
| `keyframe_seconds` | 10 | How often to ask the game for a keyframe. 0 turns it off. |
| `compression` | `zstd` | `zstd`, `deflate`, `gzip`, `fastlz` or `none`. |
| `max_file_mib` | 512 | A replay is finished cleanly at this size. 0 = unlimited. |
| `max_record_kib` | 1024 | A single record, keyframes included, larger than this is refused. |
| `ring_seconds` | 60 | How much recent play is kept in memory for clips. 0 turns it off. |
| `ring_max_mib` | 32 | Memory the clip buffer may use. |

## Testing

Import the project once, then run `examples/replay_selftest.tscn` headless with Godot.

## Used by

### Zee's Games

Zee's Games is a collection of games I made on GameSpice, for demonstration and for fun. They show what the platform can do, and they run on live servers you can join. Anybody can create games on GameSpice, and each addon is its own repository and can be used separately from the games and from the rest of GameSpice.

These nine games vendor it:

- [Fatal Contact](https://zeesgames.com/fatal-contact)
- [Airdrift](https://zeesgames.com/airdrift)
- [Buses From Hell](https://zeesgames.com/buses-from-hell)
- [Smash Copter](https://zeesgames.com/smash-copter)
- [Zombie Zone](https://zeesgames.com/zombie-zone)
- [Prop Hunt](https://zeesgames.com/prop-hunt)
- [Murder Mystery](https://zeesgames.com/murder-mystery)
- [Deathrun](https://zeesgames.com/deathrun)
- [Wipeout](https://zeesgames.com/wipeout)

The whole collection is at [zeesgames.com](https://zeesgames.com).

## Documentation

- [`docs/design.md`](docs/design.md): design.
- [`docs/killview.md`](docs/killview.md): the kill view.
- [`docs/killcam-host.md`](docs/killcam-host.md): `GSKillcamHost`.
- [`docs/history.md`](docs/history.md): What building and arming the suite found.

## Status

GameSpice is still a big work in progress and in active development. A lot of it works, but it is not ready yet.

GameSpice and the games built on it are now over 1.5 million lines of code as a whole. There is a lot to it, and that is a big part of why things take time. It is developed by one person right now, [gamemann](https://github.com/gamemann).

Expect rough edges and breaking changes. No dates are promised. Report problems on the [issue tracker](https://github.com/gamespice-platform/replay/issues).

## Licence

MIT licence, see [LICENSE](LICENSE). The only closed part of the [**GameSpice**](https://gamespice.net) platform is the web back end; you can use your own instead of GameSpice's.
