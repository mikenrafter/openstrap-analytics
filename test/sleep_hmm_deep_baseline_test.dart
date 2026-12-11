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
    expect(decodeNight(n, shipped, wholeNight: false), isNotNull);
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
      ...List.generate(20, (_) => observation(65, 70, enmo: 0.01)),
    ];
    final onset = calibrated();
    final differentOnset = SleepStageAnalyzer()
      ..computeBaseline([observation(110, 90, enmo: 0.01)]);
    final expected = onset.viterbiDecode(night);
    expect(expected, hasLength(60));
    expect(expected, contains(SleepState.wake));
    expect(differentOnset.viterbiDecode(night), expected);
  });

  // why: lowering HR calibration erased deep while fallback hid the regression.
  // catches: the old deep center, an always-empty decoder, or an ungated wake.
  test('fixture retains deep without fallback or hours of late deep', () {
    final n = fixture('.');
    final shipped = segmentSleep(n.accel, n.hr,
        rrMs: n.rr,
        rrTsMs: n.rrTs,
        forcedWindow: (onsetSec: t0, offsetSec: t0 + n.span)).stages4;
    for (final history in [<double>[], List<double>.filled(22, 54)]) {
      final decoded =
          decodeNight(n, shipped, wholeNight: false, rhrHistory: history);
      expect(decoded, isNotNull, reason: 'must exercise HMM, not fallback');
      final stages = decoded!;
      expect(stages.where((s) => s == 'deep').length,
          greaterThanOrEqualTo(5 * 60));
      expect(stages.skip(stages.length ~/ 2).where((s) => s == 'deep').length,
          lessThan(120 * 60));
      // 500 min tolerates legitimate wake; baseline-only gave ~309 min.
      expect(stages.where((s) => s != null && s != 'wake').length,
          greaterThanOrEqualTo(500 * 60));
    }
  });

  // why: restoring fixture deep must preserve early-weighted multi-cycle deep.
  // catches: zero deep or deep accumulating in the later half of a normal night.
  test('normal multi-cycle night retains early deep directly in Viterbi', () {
    final stages = calibrated().viterbiDecode(normalEpochs());
    expect(stages, hasLength(960));
    final deep = stages.where((s) => s == SleepState.nremDeep).length;
    expect(deep, greaterThanOrEqualTo(30));
    expect(stages.skip(480).where((s) => s == SleepState.nremDeep).length * 2,
        lessThan(deep));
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
    // Without motion calibration, neither emissions nor gates use motion.
    expect(SleepStageAnalyzer().viterbiDecode(night(0.01)),
        SleepStageAnalyzer().viterbiDecode(night(-1)));
  });

  // why: paired artifacts must not change real stage decisions or count as REM.
  // catches: baseline-only rejection or limiting rejection to plausible channels.
  test('paired artifacts leave clean Viterbi stages unchanged', () {
    final clean = normalEpochs().take(120).toList();
    final expected = calibrated().viterbiDecode(clean);
    expect(expected, contains(SleepState.nremDeep));
    for (final hr in [140.0, 210.0]) {
      final contaminated = [
        ...clean,
        ...List.generate(120, (_) => observation(hr, 300, enmo: 0.01)),
      ];
      final decoded = calibrated().viterbiDecode(contaminated);
      expect(decoded.take(120), expected);
      expect(decoded.skip(120), everyElement(expected.last));
    }
    final lost = [
      ...clean,
      ...List.generate(
          120, (_) => {...observation(35, 450), 'isContactLost': true}),
    ];
    expect(calibrated().viterbiDecode(lost).take(120), expected);
  });

  // why: either high cardiac channel alone can be a valid measurement.
  // catches: rejecting HR >100 OR RMSSD >100 rather than their conjunction.
  test('single-channel high readings remain eligible', () {
    for (final sample in [observation(140, 45), observation(55, 150)]) {
      expect(calibrated().viterbiDecode(List.generate(60, (_) => sample)),
          hasLength(60));
    }
  });

  // why: artifact/contact-loss rows must not inflate the 50% coverage floor.
  // catches: counting paired artifacts as measured or a strict 50% comparison.
  test('coverage boundary and unusable nights abstain', () {
    for (final count in [59, 60]) {
      final night = [
        ...List.generate(count, (_) => observation(55, 45)),
        ...List.generate(120 - count, (_) => <String, dynamic>{}),
      ];
      expect(calibrated().viterbiDecode(night),
          count == 59 ? isEmpty : hasLength(120));
    }
    for (final unusable in [
      observation(140, 150),
      {...observation(55, 45), 'isContactLost': true},
    ]) {
      expect(calibrated().viterbiDecode(List.generate(120, (_) => unusable)),
          isEmpty);
      expect(
          calibrated().viterbiDecode([
            observation(55, 45),
            observation(55, 45),
            ...List.generate(58, (_) => unusable),
            ...List.generate(60, (_) => <String, dynamic>{}),
          ]),
          isEmpty);
    }
  });

  // why: the measured-path degeneracy cutoff is inclusive at exactly 90%.
  // catches: a >90% cutoff or counting unmeasured gaps in its denominator.
  test('degeneracy boundary distinguishes 89 percent from 90 percent', () {
    // With strong motion these runs decode exactly as light and wake.
    for (final wakeCount in [22, 20]) {
      final night = [
        ...List.generate(
            200 - wakeCount, (_) => observation(55, 45, enmo: 0.01)),
        ...List.generate(wakeCount, (_) => observation(95, 15, enmo: 0.4)),
      ];
      final decoded = calibrated().viterbiDecode(night);
      expect(decoded, wakeCount == 22 ? hasLength(200) : isEmpty);
      expect(decoded.where((s) => s == SleepState.wake),
          wakeCount == 22 ? hasLength(22) : isEmpty);
    }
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
    a.computeBaseline([
      {
        ...observation(55, 45, enmo: 0.1),
        'skin_temp': 3200.0,
        'isContactLost': true,
      }
    ]);
    expect([
      a.hrMinNight,
      a.rmssdMeanNight,
      a.enmoMedianNight,
      a.skinTempMedianNight
    ], everyElement(isNull));
    a.computeBaseline([observation(55, 45, enmo: 0.1)]);
    expect(a.enmoMedianNight, isNotNull);
    a.computeBaseline([]);
    expect([
      a.hrMinNight,
      a.rmssdMeanNight,
      a.enmoMedianNight,
      a.skinTempMedianNight
    ], everyElement(isNull));
  });
}
