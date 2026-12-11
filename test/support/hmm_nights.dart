// Shared night builders for the sleep-staging audit. Aggregates only.
import 'dart:io';
import 'dart:math' as math;
import 'package:openstrap_analytics/onehz.dart';

const t0 = 0;

class Night {
  final String name;
  final List<AccelSample> accel;
  final List<double> hr;
  final List<double> rr;
  final List<double> rrTs;
  final int span;
  Night(this.name, this.accel, this.hr, this.rr, this.rrTs, this.span);
}

Night fixture(String root) {
  final hr = <double>[];
  final accel = <AccelSample>[];
  final on = File('$root/test/onehz/fixtures/real_night_2026_07_onehz.csv')
      .readAsLinesSync();
  var last = 0;
  for (var i = 1; i < on.length; i++) {
    if (on[i].trim().isEmpty) continue;
    final p = on[i].split(',');
    final rel = int.parse(p[0]);
    last = rel;
    hr.add(double.parse(p[1]));
    accel.add(AccelSample((t0 + rel) * 1000.0, double.parse(p[2]),
        double.parse(p[3]), double.parse(p[4])));
  }
  final rr = <double>[], rrTs = <double>[];
  final rl = File('$root/test/onehz/fixtures/real_night_2026_07_rr.csv')
      .readAsLinesSync();
  for (var i = 1; i < rl.length; i++) {
    if (rl[i].trim().isEmpty) continue;
    final p = rl[i].split(',');
    rrTs.add(t0 * 1000.0 + double.parse(p[0]));
    rr.add(double.parse(p[1]));
  }
  return Night(
      'fixture 2026-07 (real, anonymised)', accel, hr, rr, rrTs, last + 1);
}

/// Still wrist all night; HR [hiBpm] for the first [hiHours], then [loBpm].
Night synth(String name,
    {required double hiBpm,
    required double hiHours,
    required double loBpm,
    int hours = 8,
    int seed = 11,
    double rrJit = 30}) {
  final r = math.Random(seed);
  final span = hours * 3600;
  final accel = <AccelSample>[],
      hr = <double>[],
      rr = <double>[],
      rrTs = <double>[];
  for (var k = 0; k < span; k++) {
    final base = k < hiHours * 3600 ? hiBpm : loBpm;
    final bpm = base + 3 * (r.nextDouble() - 0.5);
    accel.add(AccelSample((t0 + k) * 1000.0, 0.003 * (r.nextDouble() - 0.5),
        0.2 + 0.003 * (r.nextDouble() - 0.5), 0.97));
    hr.add(bpm);
    rr.add(60000 / bpm + rrJit * (r.nextDouble() - 0.5));
    rrTs.add((t0 + k) * 1000.0);
  }
  return Night(name, accel, hr, rr, rrTs, span);
}

List<Night> allNights(String root) => [
      fixture(root),
      synth('S1 still, HR 74 for 3 h then 58 (upstream test night)',
          hiBpm: 74, hiHours: 3, loBpm: 58),
      synth('S2 still, HR 68 all night', hiBpm: 68, hiHours: 8, loBpm: 68),
      synth('S3 still, HR 72 for 6 h then 60',
          hiBpm: 72, hiHours: 6, loBpm: 60),
    ];

// Scripted early deep bouts, later REM, and a moving wake; not PSG truth.
List<Map<String, dynamic>> normalEpochs() => List.generate(960, (i) {
      final minute = i / 2;
      final deep = (minute >= 25 && minute < 65) ||
          (minute >= 110 && minute < 150) ||
          (minute >= 195 && minute < 225);
      final rem = (minute >= 80 && minute < 100) ||
          (minute >= 165 && minute < 185) ||
          (minute >= 270 && minute < 300) ||
          (minute >= 390 && minute < 435);
      final wake = minute >= 320 && minute < 325;
      final drift = 10 * i / 960;
      return {
        'hr': (wake
                ? 95.0
                : deep
                    ? 57.0
                    : rem
                        ? 75.0
                        : 68.0) -
            drift,
        'rmssd': (wake
                ? 15.0
                : deep
                    ? 85.0
                    : rem
                        ? 65.0
                        : 40.0) +
            5 * i / 960,
        'enmo': wake ? 0.4 : 0.01,
      };
    });
