class_name GSReplayChunk
extends RefCounted

## A run of records, compressed together: the unit of loss (a crash costs one chunk) and of seeking
## (a keyframe starts a chunk). Self-contained: channel names travel inside, since a streamed
## header cannot be rewritten when a new channel appears.

var seq: int = 0
var first_tick: int = 0
var last_tick: int = 0
var count: int = 0
var flags: int = 0
var compression: int = GSReplayFormat.COMPRESSION_NONE
var raw_size: int = 0
var stored: PackedByteArray = PackedByteArray()

## This chunk's link in the hash chain, once it has been framed or verified.
var chain_hash: PackedByteArray = PackedByteArray()


func starts_with_keyframe() -> bool:
	return flags & GSReplayFormat.CHUNK_KEYFRAME != 0


## Encodes and compresses [param records] (tick order, non-empty) into a chunk.
## Stored raw when compression does not shrink it (tiny random payloads can grow).
static func build(records: Array[GSReplayRecord], compression_mode: int) -> GSReplayChunk:
	return ClassDB.class_call_static(&"GSSimReplayGlue", &"fill_chunk", GSReplayChunk.new(),
		ClassDB.class_call_static(&"GSSimReplayLog", &"encode", records, compression_mode))


## The 38 bytes that precede the stored payload.
func prefix_bytes() -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_data(GSReplayFormat.ascii(GSReplayFormat.MAGIC_CHUNK))
	b.put_u32(seq)
	b.put_u64(first_tick)
	b.put_u64(last_tick)
	b.put_u32(count)
	b.put_u8(flags)
	b.put_u8(compression)
	b.put_u32(raw_size)
	b.put_u32(stored.size())
	return b.data_array


## What [member chain_hash] must be, given the link before this one.
func compute_hash(previous: PackedByteArray, key: PackedByteArray) -> PackedByteArray:
	return GSReplayFormat.digest(key, [previous, prefix_bytes(), stored])


## The whole frame as it goes into a file: prefix, payload, hash. Sets [member seq] and
## [member chain_hash], because both depend on where in which file the chunk lands — the
## same chunk saved into a clip gets a different sequence number and a different link.
func frame(p_seq: int, previous: PackedByteArray, key: PackedByteArray) -> PackedByteArray:
	seq = p_seq
	chain_hash = compute_hash(previous, key)
	var out := prefix_bytes()
	out.append_array(stored)
	out.append_array(chain_hash)
	return out


## Parses a 38-byte prefix. The stored payload and the hash are the caller's to read,
## because only the caller knows whether they are all there.
static func parse_prefix(bytes: PackedByteArray) -> GSResult:
	if bytes.size() < GSReplayFormat.CHUNK_PREFIX_SIZE:
		return GSResult.fail(GSError.CODE_PARSE, "A chunk header is shorter than 38 bytes.")
	if bytes.slice(0, 4).get_string_from_ascii() != GSReplayFormat.MAGIC_CHUNK:
		return GSResult.fail(GSError.CODE_PARSE, "Not a chunk: the magic is wrong.")
	var b := StreamPeerBuffer.new()
	b.data_array = bytes.slice(4, GSReplayFormat.CHUNK_PREFIX_SIZE)
	var c := GSReplayChunk.new()
	c.seq = b.get_u32()
	c.first_tick = b.get_u64()
	c.last_tick = b.get_u64()
	c.count = b.get_u32()
	c.flags = b.get_u8()
	c.compression = b.get_u8()
	c.raw_size = b.get_u32()
	var stored_size := b.get_u32()
	# The payload is not read here; stash its declared size in the meantime.
	c.stored.resize(0)
	return GSResult.success([c, stored_size])


## Decompresses and decodes the records. [param max_raw_bytes] bounds the allocation before
## decompressing, because the declared raw size is attacker-controlled in an unkeyed file.
# native-twin: GSSimReplayGlue.decode_chunk
func decode_records(max_raw_bytes: int) -> GSResult:
	if not ClassDB.class_exists(&"GSSimReplayGlue"):
		return GSResult.fail(GSError.CODE_STATE, "GameSpice Sim is not loaded, so a replay cannot be read.")
	return ClassDB.class_call_static(&"GSSimReplayGlue", &"decode_chunk", self, max_raw_bytes,
		GSReplayFormat.is_known_compression(compression), GSResult, GSReplayRecord,
		Vector3i(GSError.CODE_QUOTA, GSError.CODE_VERSION, GSError.CODE_PARSE))


## Bytes this chunk occupies in a file or in memory.
func frame_size() -> int:
	return GSReplayFormat.CHUNK_PREFIX_SIZE + stored.size() + GSReplayFormat.HASH_SIZE


func describe() -> Dictionary:
	return {
		"seq": seq, "ticks": [first_tick, last_tick], "records": count,
		"keyframe": starts_with_keyframe(),
		"compression": GSReplayFormat.compression_name(compression),
		"raw": raw_size, "stored": stored.size(),
	}
