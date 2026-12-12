class_name Ambience
extends AudioStreamPlayer
## Procedural wind bed (brown noise) + grass rustle (high-passed noise), driven by gust strength.

@export var target: Node3D

const MIX_RATE := 22050.0

var _pb: AudioStreamGeneratorPlayback
var _rng := RandomNumberGenerator.new()
var _brown := [0.0, 0.0]
var _lp := [0.0, 0.0]
var _gust_target := 0.0
var _gust := 0.0

## x = wind gain, y = rustle gain.
static func levels_for_gust(g: float) -> Vector2:
	return Vector2(0.25 + 0.35 * g, 0.05 + 0.4 * g * g)

func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = 0.15
	stream = gen
	volume_db = -6.0
	play()
	_pb = get_stream_playback()

func _process(_delta: float) -> void:
	if target:
		_gust_target = WorldMath.wind_gust(Vector2(target.global_position.x, target.global_position.z), LiminalScene.wind_time())
	_fill()

func _fill() -> void:
	var frames := _pb.get_frames_available()
	for i in frames:
		_gust = lerpf(_gust, _gust_target, 0.0002)
		var lv := levels_for_gust(_gust)
		var out := Vector2.ZERO
		for ch in 2:
			var white := _rng.randf() * 2.0 - 1.0
			_brown[ch] = (_brown[ch] + 0.02 * white) / 1.02
			_lp[ch] += 0.3 * (white - _lp[ch])
			var s: float = _brown[ch] * 3.5 * lv.x + (white - _lp[ch]) * lv.y * 0.5
			out[ch] = clampf(s, -1.0, 1.0)
		_pb.push_frame(out)
