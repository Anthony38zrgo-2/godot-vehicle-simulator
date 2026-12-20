extends RefCounted
## Read-only geometric risk. Never controls the physics schedule.
const UNKNOWN := -1
const HIGH := 3
const HEADER := 44
var _keys := PackedInt64Array()
var _data := PackedByteArray()

func load_stage(stage: int, folder := "res://data/contact_maps") -> bool:
	_keys.clear()
	_data.clear()
	if stage < 1 or stage > 4:
		return false
	var path := folder.path_join("cdi_stage%d.bin" % stage)
	if not FileAccess.file_exists(path):
		return false
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < HEADER or bytes.slice(0, 4).get_string_from_ascii() != "CCM1":
		return false
	var count := bytes.decode_u32(8)
	if bytes.decode_u32(4) != stage or count == 0 or bytes.size() != HEADER + count * 8:
		return false
	var data := bytes.slice(HEADER)
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(data)
	if hash.finish() != bytes.slice(12, HEADER):
		return false
	var keys := PackedInt64Array()
	keys.resize(count)
	for i in count:
		keys[i] = data.decode_u32(i * 8)
		if data[i * 8 + 4] > HIGH or (i > 0 and keys[i] <= keys[i - 1]):
			return false
	_keys = keys
	_data = data
	return true

func _offset(x: int, z: int) -> int:
	if x < -32768 or x > 32767 or z < -32768 or z > 32767:
		return UNKNOWN
	var key := ((x + 32768) << 16) | (z + 32768)
	var i := _keys.bsearch(key)
	return i * 8 if i < _keys.size() and _keys[i] == key else UNKNOWN

func sample(xz: Vector2) -> Dictionary:
	var offset := _offset(floori(xz.x), floori(xz.y))
	if offset == UNKNOWN:
		return {"risk": HIGH, "known": false}
	return {"risk": _data[offset + 4], "known": true, "plane_span_mm": _data[offset + 5] * 0.1,
		"normal_span_deg": _data[offset + 6] * 0.1, "flags": _data[offset + 7]}

## Conservative rectangular envelope of a wheel moving from start to finish.
## Padding includes projected radius, width and any steering uncertainty.
func corridor_risk(start: Vector2, finish: Vector2, padding_m: float) -> int:
	if not start.is_finite() or not finish.is_finite() or not is_finite(padding_m) or padding_m < 0:
		return HIGH
	var lo := (start.min(finish) - Vector2.ONE * padding_m).floor()
	var hi := (start.max(finish) + Vector2.ONE * padding_m).floor()
	if hi.x - lo.x > 32 or hi.y - lo.y > 32:
		return HIGH
	var risk := 0
	for x in range(int(lo.x), int(hi.x) + 1):
		for z in range(int(lo.y), int(hi.y) + 1):
			var offset := _offset(x, z)
			if offset == UNKNOWN:
				return HIGH
			risk = maxi(risk, _data[offset + 4])
	return risk
