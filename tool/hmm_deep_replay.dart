// Aggregate-only regression replay; the wearable reference is not PSG validation.
import 'dart:convert';
import 'dart:io';
import 'package:openstrap_analytics/onehz.dart';
import '../test/support/hmm_nights.dart';
import '../test/support/hmm_replay.dart';

void main(List<String> args) {
  final defaults = <String, dynamic>{};
  for (final n in allNights('.')) {
    final result = segmentSleep(n.accel, n.hr,
        rrMs: n.rr,
        rrTsMs: n.rrTs,
        forcedWindow: (onsetSec: t0, offsetSec: t0 + n.span));
    final shipped = result.stages4;
    defaults[n.name] = result.toJson();
    for (final history in [const <double>[], List<double>.filled(22, 54)]) {
      final staged = restage(n, shipped,
          wholeNight: false, wakeRule: true, rhrHistory: history);
      print(jsonEncode({
        'night': n.name,
        'history': history.length,
        'fallback':
            decodeNight(n, shipped, wholeNight: false, rhrHistory: history) ==
                null,
        'seconds': {
          for (final label in ['wake', 'light', 'deep', 'rem', 'unobserved'])
            label: staged.where((s) => s == label).length
        },
        'lateDeepSeconds':
            staged.skip(staged.length ~/ 2).where((s) => s == 'deep').length
      }));
    }
  }
  if (args.isNotEmpty) File(args.first).writeAsStringSync(jsonEncode(defaults));
}
