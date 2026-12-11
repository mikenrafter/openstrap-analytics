import 'package:openstrap_analytics/onehz.dart';
import 'package:test/test.dart';

import 'support/hmm_nights.dart';
import 'support/hmm_replay.dart';

Map<String, dynamic> observation(double hr, double rmssd, {double enmo = -1}) =>
    {'hr': hr, 'rmssd': rmssd, 'enmo': enmo};

SleepStageAnalyzer calibrated() =>
    SleepStageAnalyzer()..computeBaseline([observation(55, 45, enmo: 0.01)]);

void main() {
  // why: the onset-only p10 calls hours of late deep from an HR step-down.
  // catches: retain onset-only calibration at the public decoding entry point.
  test('uniform still physiology does not become hours of late deep', () {
    final n = synth('step down', hiBpm: 74, hiHours: 3, loBpm: 58);
    final shipped = segmentSleep(n.accel, n.hr,
        rrMs: n.rr,
        rrTsMs: n.rrTs,
        forcedWindow: (onsetSec: t0, offsetSec: t0 + n.span)).stages4;
    final stages = restage(n, shipped, wholeNight: false, wakeRule: true);
    expect(stages.sublist(4 * 3600).where((s) => s == 'deep').length,
        lessThan(2 * 3600),
        reason: 'engineering regression bound, not PSG truth');
    expect(stages.where((s) => s == 'unobserved'), isEmpty);
  });

  // why: fallback must not hide a decoder that still uses opening-only HR.
  // catches: use opening-window HR or RMSSD despite receiving the full session.
  test('decoding is independent of the opening cardiac calibration', () {
    final night = [
      ...List.generate(20, (_) => observation(55, 45, enmo: 0.01)),
      ...List.generate(20, (_) => observation(70, 30, enmo: 0.4)),
      ...List.generate(20, (_) => observation(55, 45, enmo: 0.01)),
    ];
    final onset = calibrated();
    final differentOnset = SleepStageAnalyzer()
      ..computeBaseline([observation(110, 90, enmo: 0.01)]);
    final expected = onset.viterbiDecode(night);
    expect(expected, hasLength(60));
    expect(expected, contains(SleepState.wake));
    expect(differentOnset.viterbiDecode(night), expected);
  });

  // why: whole-session p10 alone regressed fixture sleep by over 200 minutes.
  // catches: lower the baseline without suppressing still-wrist wake emissions.
  test('fixture total sleep does not fall below the shipped HMM', () {
    final n = fixture('.');
    final shipped = segmentSleep(n.accel, n.hr,
        rrMs: n.rr,
        rrTsMs: n.rrTs,
        forcedWindow: (onsetSec: t0, offsetSec: t0 + n.span)).stages4;
    final stages = restage(n, shipped, wholeNight: false, wakeRule: false);
    // Upstream 19128fa replay labels all 32,041 fixture seconds asleep.
    expect(stages.where((s) => s != 'wake' && s != 'unobserved').length,
        greaterThanOrEqualTo(32041));
    expect(stages.where((s) => s == 'unobserved'), isEmpty);
  });

  // why: an all-light night carries no stage information, so retain cardio.
  // catches: return a degenerate Viterbi path instead of abstaining.
  test('a single stage across at least an hour abstains for caller fallback',
      () {
    final night = List.generate(120, (_) => observation(55, 45, enmo: 0));
    expect(calibrated().viterbiDecode(night), isEmpty);
    expect(calibrated().viterbiDecode(night.sublist(0, 119)), hasLength(119));
  });

  // why: an autonomic change on a measured still wrist must not add wake.
  // catches: remove the movement gate; positive control still detects movement.
  test('wake needs measured movement when motion is available', () {
    List<Map<String, dynamic>> night(double enmo) => [
          ...List.generate(20, (_) => observation(55, 45, enmo: 0.01)),
          ...List.generate(20, (_) => observation(90, 15, enmo: enmo)),
          ...List.generate(20, (_) => observation(55, 45, enmo: 0.01)),
        ];
    expect(calibrated().viterbiDecode(night(0.01)),
        isNot(contains(SleepState.wake)));
    expect(calibrated().viterbiDecode(night(0.4)), contains(SleepState.wake));
    expect(calibrated().viterbiDecode(night(-1)), contains(SleepState.wake));
  });

  // why: paired high HR/RMSSD artifacts must not contaminate either baseline.
  // catches: include suspect paired readings or contact-loss rows in calibration.
  test('decoder ignores suspect readings and contact loss in its baseline', () {
    final clean = [
      ...List.generate(20, (_) => observation(55, 45, enmo: 0.01)),
      ...List.generate(20, (_) => observation(70, 30, enmo: 0.4)),
      ...List.generate(20, (_) => observation(55, 45, enmo: 0.01)),
    ];
    final contaminated = [
      ...clean,
      ...List.generate(60, (_) => observation(140, 300, enmo: 0.01)),
    ];
    final a = calibrated();
    final expected = a.viterbiDecode(clean);
    expect(expected, contains(SleepState.wake));
    final dirty = SleepStageAnalyzer()..computeBaseline(contaminated);
    expect(dirty.hrMinNight, 55);
    expect(dirty.rmssdMeanNight, 40);
    expect(dirty.viterbiDecode(contaminated).take(60), expected);
    final lost = [
      ...clean,
      ...List.generate(
          60, (_) => {...observation(35, 450), 'isContactLost': true}),
    ];
    expect(calibrated().viterbiDecode(lost).take(60), expected);
  });

  // why: missing input and sparse observations cannot acquire labels from history.
  // catches: allow a calibration cache or transition priors to label a thin night.
  test('absent and thin nights abstain even with earlier calibration', () {
    final a = calibrated()
      ..computeMultiNightBaselines(rhrHistory: [55], rmssdHistory: [45]);
    expect(a.viterbiDecode(List.generate(120, (_) => <String, dynamic>{})),
        isEmpty);
    expect(
        a.viterbiDecode([
          observation(55, 45),
          ...List.generate(119, (_) => <String, dynamic>{}),
        ]),
        isEmpty);
    expect(a.viterbiDecode(List.generate(60, (_) => observation(55, 45))),
        hasLength(60));
  });
}
