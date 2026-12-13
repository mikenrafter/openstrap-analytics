/// Experimental wake thresholds; neither setting is a clinical calibration.
enum WakeSensitivity { lower, standard }

/// Explicit, isolate-sendable inputs to retrospective staging.
/// Persist [identity] beside the algorithm version in every derivation key.
class StagerTuning {
  final WakeSensitivity wakeSensitivity;
  final int briefWakeBridgeMin;

  const StagerTuning.standard()
      : wakeSensitivity = WakeSensitivity.standard,
        briefWakeBridgeMin = 0;

  /// Throws [RangeError] unless the bridge is a whole number from 0 to 5.
  factory StagerTuning({
    WakeSensitivity wakeSensitivity = WakeSensitivity.standard,
    int briefWakeBridgeMin = 0,
  }) {
    if (briefWakeBridgeMin < 0 || briefWakeBridgeMin > 5) {
      throw RangeError.range(briefWakeBridgeMin, 0, 5, 'briefWakeBridgeMin');
    }
    return StagerTuning._(wakeSensitivity, briefWakeBridgeMin);
  }
  const StagerTuning._(this.wakeSensitivity, this.briefWakeBridgeMin);

  String get identity =>
      'stager-tuning-v1:${wakeSensitivity.name}:$briefWakeBridgeMin';
  String derivationIdentity(String algorithmIdentity) =>
      '$algorithmIdentity/$identity';
  Map<String, Object> toJson() => {
        'version': 1,
        'wakeSensitivity': wakeSensitivity.name,
        'briefWakeBridgeMin': briefWakeBridgeMin,
      };
  factory StagerTuning.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1 || json['briefWakeBridgeMin'] is! int) {
      throw const FormatException('Invalid stager tuning');
    }
    final sensitivity = switch (json['wakeSensitivity']) {
      'standard' => WakeSensitivity.standard,
      'lower' => WakeSensitivity.lower,
      _ => throw const FormatException('Unknown wake sensitivity'),
    };
    final bridge = json['briefWakeBridgeMin'] as int;
    if (bridge < 0 || bridge > 5) {
      throw const FormatException('Invalid brief-wake bridge');
    }
    return StagerTuning(
        wakeSensitivity: sensitivity, briefWakeBridgeMin: bridge);
  }
}

/// Relabel complete, observed wake runs bounded by observed sleep in one
/// recording segment. The preceding sleep label supplies the replacement.
/// Inputs are not mutated; missing epochs and night edges are never filled.
List<T> bridgeBriefWake<T>(
  List<T> stages, {
  required bool Function(T) isWake,
  required List<bool> observed,
  required int epochSec,
  required int maxMinutes,
  List<int> segmentStarts = const [],
}) {
  if (observed.length != stages.length ||
      epochSec <= 0 ||
      maxMinutes < 0 ||
      maxMinutes > 5) {
    throw ArgumentError('Invalid bridge grid, coverage or duration');
  }
  final out = List<T>.of(stages);
  if (maxMinutes == 0) return out;
  final boundaries = segmentStarts.toSet();
  for (var i = 0; i < stages.length; i++) {
    if (!isWake(stages[i])) continue;
    final start = i;
    while (i + 1 < stages.length && isWake(stages[i + 1])) {
      i++;
    }
    final end = i;
    if (start == 0 ||
        end + 1 == stages.length ||
        (end - start + 1) * epochSec > maxMinutes * 60 ||
        !observed[start - 1] ||
        !observed[end + 1]) continue;
    var eligible = true;
    for (var k = start; k <= end + 1; k++) {
      if (!observed[k] || boundaries.contains(k)) {
        eligible = false;
        break;
      }
    }
    if (eligible) {
      for (var k = start; k <= end; k++) {
        out[k] = stages[start - 1];
      }
    }
  }
  return out;
}
