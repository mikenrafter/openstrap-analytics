import 'dart:isolate';
import 'dart:io';
import 'dart:convert';
import 'dart:math';
import 'package:openstrap_analytics/onehz.dart';
import 'package:test/test.dart';

Future<String> isolateIdentity(StagerTuning tuning) =>
    Isolate.run(() => tuning.identity);

CardioEpochFeatures syntheticNight(int seed) {
  final random = Random(seed);
  const n = 240;
  final hr = [
    for (var i = 0; i < n; i++)
      60.0 + random.nextDouble() * 3 + (i % 60 >= 20 && i % 60 < 28 ? 10 : 0)
  ];
  return CardioEpochFeatures(
      hr: hr,
      motion: [
        for (var i = 0; i < n; i++)
          .005 +
              random.nextDouble() * .005 +
              (i % 60 >= 20 && i % 60 < 28 ? .04 : 0)
      ],
      hrSd: [for (var i = 0; i < n; i++) 1 + random.nextDouble()],
      rmssd: List.filled(n, double.nan),
      lfhf: List.filled(n, double.nan),
      rk: List.filled(n, double.nan),
      sdnn: List.filled(n, double.nan));
}

List<Map<String, dynamic>> hmmNight(int seed) {
  final random = Random(seed);
  return [
    for (var i = 0; i < 240; i++)
      {
        'hr': 60 +
            random.nextDouble() * 4 +
            (i % 50 >= 15 && i % 50 < 25 ? 10 : 0),
        'rmssd': 35 + random.nextDouble() * 10,
        'enmo': .005 +
            random.nextDouble() * .01 +
            (i % 50 >= 15 && i % 50 < 25 ? .04 : 0),
        'ts': i * 30,
      }
  ];
}

SleepStageAnalyzer analyzer() => SleepStageAnalyzer()
  ..hrMinNight = 60
  ..rmssdMeanNight = 40
  ..enmoMedianNight = .01;

void main() {
  // why: a changed setting must survive the worker boundary and change cache identity.
  test('config validates, round-trips and survives an isolate', () async {
    final identities = <String>{};
    for (final sensitivity in WakeSensitivity.values) {
      for (var minutes = 0; minutes <= 5; minutes++) {
        final tuning = StagerTuning(
            wakeSensitivity: sensitivity, briefWakeBridgeMin: minutes);
        expect(
            StagerTuning.fromJson(tuning.toJson()).identity, tuning.identity);
        identities.add(tuning.derivationIdentity('algo-1'));
      }
    }
    expect(identities, hasLength(12));
    expect(await isolateIdentity(StagerTuning(briefWakeBridgeMin: 3)),
        'stager-tuning-v1:standard:3');
    expect(() => StagerTuning(briefWakeBridgeMin: -1), throwsRangeError);
    expect(() => StagerTuning(briefWakeBridgeMin: 6), throwsRangeError);
    expect(
        () => StagerTuning.fromJson({
              'version': 1,
              'wakeSensitivity': 'higher',
              'briefWakeBridgeMin': 0
            }),
        throwsFormatException);
  });

  // why: labels must match an independent frozen upstream oracle, not just each other.
  test('synthetic frozen night matches the upstream label fixture', () {
    final j = jsonDecode(File('test/fixtures/stager_synthetic_night.json')
        .readAsStringSync()) as Map;
    final hr = (j['hr'] as List).cast<num>().map((v) => v.toDouble()).toList();
    final motion =
        (j['motion'] as List).cast<num>().map((v) => v.toDouble()).toList();
    final n = hr.length;
    final features = CardioEpochFeatures(
        hr: hr,
        motion: motion,
        hrSd: List.filled(n, 1.5),
        rmssd: List.filled(n, double.nan),
        lfhf: List.filled(n, double.nan),
        rk: List.filled(n, double.nan),
        sdnn: List.filled(n, double.nan));
    final crs = classifyCardioEpochs(features, tuning: StagerTuning());
    expect(crs.base.stages.map((s) => s.name).toList(), j['crs']);
    expect(crs.deepFlag, j['deep']);
    final data = [
      for (var i = 0; i < n; i++)
        <String, dynamic>{
          'hr': hr[i],
          'rmssd': 40.0,
          'enmo': motion[i],
          'ts': i * 30
        }
    ];
    expect(
        analyzer()
            .viterbiDecode(data, tuning: StagerTuning())
            .map((s) => s.name)
            .toList(),
        j['hmm']);
  });

  // why: tuning must never alter the upgraded default unless requested.
  test('standard plus zero preserves CRS fields and HMM labels exactly', () {
    final f = syntheticNight(91);
    final implicit = classifyCardioEpochs(f);
    final explicit = classifyCardioEpochs(f, tuning: StagerTuning());
    expect(explicit.base.stages, implicit.base.stages);
    expect(explicit.base.wakePct, implicit.base.wakePct);
    expect(explicit.base.nremPct, implicit.base.nremPct);
    expect(explicit.base.remPct, implicit.base.remPct);
    expect(explicit.deepFlag, implicit.deepFlag);
    expect(explicit.hrCovered, implicit.hrCovered);
    expect(explicit.remScores, implicit.remScores);
    expect(explicit.deepScores, implicit.deepScores);
    expect(explicit.confidence, implicit.confidence);
    final data = hmmNight(91);
    expect(analyzer().viterbiDecode(data, tuning: StagerTuning()),
        analyzer().viterbiDecode(data));
  });

  // why: continuity/Viterbi can move bout edges despite lower emission thresholds.
  test('lower and increasing bridge never introduce wake in either stager', () {
    var hmmReduced = false;
    for (var seed = 0; seed < 12; seed++) {
      final features = syntheticNight(seed);
      final data = hmmNight(seed);
      final standardCrs = classifyCardioEpochs(features).base.stages;
      final standardHmm = analyzer().viterbiDecode(data);
      for (final sensitivity in WakeSensitivity.values) {
        var priorCrs = standardCrs;
        var priorHmm = standardHmm;
        for (var minutes = 0; minutes <= 5; minutes++) {
          final tuning = StagerTuning(
              wakeSensitivity: sensitivity, briefWakeBridgeMin: minutes);
          final crs =
              classifyCardioEpochs(features, tuning: tuning).base.stages;
          final hmm = analyzer().viterbiDecode(data, tuning: tuning);
          for (var i = 0; i < crs.length; i++) {
            if (crs[i] == SleepStage.wake) expect(priorCrs[i], SleepStage.wake);
            if (hmm[i] == SleepState.wake) expect(priorHmm[i], SleepState.wake);
          }
          if (sensitivity == WakeSensitivity.lower &&
              minutes == 0 &&
              hmm.where((s) => s == SleepState.wake).length <
                  standardHmm.where((s) => s == SleepState.wake).length) {
            hmmReduced = true;
          }
          priorCrs = crs;
          priorHmm = hmm;
        }
      }
    }
    expect(hmmReduced, isTrue, reason: 'Lower must have a measured effect');
  });

  // why: bridging must not manufacture sleep over missing input or across nights.
  test('bridge respects coverage, segment boundaries, edges and exact duration',
      () {
    List<String> bridge(List<String> labels,
            {List<bool>? observed,
            List<int> starts = const [],
            int minutes = 1}) =>
        bridgeBriefWake(labels,
            isWake: (s) => s == 'wake',
            observed: observed ?? List.filled(labels.length, true),
            epochSec: 30,
            maxMinutes: minutes,
            segmentStarts: starts);
    final labels = ['deep', 'wake', 'wake', 'rem'];
    expect(bridge(labels), ['deep', 'deep', 'deep', 'rem']);
    expect(labels, ['deep', 'wake', 'wake', 'rem']);
    expect(bridge(labels, minutes: 0), labels);
    expect(bridge(labels, observed: [true, false, true, true]), labels);
    expect(bridge(labels, observed: [false, true, true, true]), labels);
    expect(bridge(labels, observed: [true, true, true, false]), labels);
    for (final boundary in [1, 2, 3]) {
      expect(bridge(labels, starts: [boundary]), labels);
    }
    expect(bridge(['wake', 'rem']), ['wake', 'rem']);
    expect(bridge(['deep', 'wake']), ['deep', 'wake']);
    expect(bridge(['deep', 'wake', 'wake', 'wake', 'rem']),
        ['deep', 'wake', 'wake', 'wake', 'rem']);
  });

  // why: adapters must pass their missing-data masks into the shared bridge.
  test('CRS and HMM leave wake untouched beside an unobserved epoch', () {
    final data = hmmNight(1);
    final native = analyzer().viterbiDecode(data);
    final allMissing = List.filled(data.length, false);
    expect(
        analyzer().viterbiDecode(data,
            tuning: StagerTuning(briefWakeBridgeMin: 5),
            observedEpochs: allMissing),
        native);
    final features = syntheticNight(1);
    expect(
        classifyCardioEpochs(features,
                tuning: StagerTuning(briefWakeBridgeMin: 5),
                observedEpochs: allMissing)
            .base
            .stages,
        classifyCardioEpochs(features).base.stages);
  });
  // why: tuning must reach forced-window staging, not just the direct classifier.
  test('forced stageWindow uses the explicitly selected CRS tuning', () {
    final f = syntheticNight(19);
    final hr = [for (var i = 0; i < f.length * 30; i++) f.hr[i ~/ 30]];
    final accel = [
      for (var i = 0; i < hr.length; i++)
        AccelSample(i * 1000.0, 0, 0, 1 + f.motion[i ~/ 30])
    ];
    for (final sensitivity in WakeSensitivity.values) {
      final tuning =
          StagerTuning(wakeSensitivity: sensitivity, briefWakeBridgeMin: 5);
      final direct = cardioStager(hr, accel, tuning: tuning);
      final session = AdvancedSleepStager.stageWindow(
          0,
          hr.length,
          [
            for (var i = 0; i < hr.length; i++)
              GravTs(i, 0, 0, 1 + f.motion[i ~/ 30])
          ],
          [for (var i = 0; i < hr.length; i++) HrTs(i, hr[i])],
          tuning: tuning);
      final wake = session.stages
          .where((s) => s.stage == 'wake')
          .fold<int>(0, (total, s) => total + s.end - s.start);
      expect(wake,
          direct.base.stages.where((s) => s == SleepStage.wake).length * 30);
    }
  });

  // why: a dropped timestamp must block a bridge even when both channel rows exist.
  test('HMM bridge detects discontinuous timestamp rows', () {
    List<Map<String, dynamic>> rows() => [
          for (var i = 0; i < 120; i++)
            {
              'ts': i * 30,
              'hr': i >= 40 && i < 44 ? 90.0 : 60.0,
              'rmssd': i >= 40 && i < 44 ? 10.0 : 40.0,
              'enmo': i >= 40 && i < 44 ? .2 : .005,
            }
        ];
    final tuning = StagerTuning(briefWakeBridgeMin: 5);
    final continuous = rows();
    expect(analyzer().viterbiDecode(continuous)[40], SleepState.wake);
    expect(analyzer().viterbiDecode(continuous, tuning: tuning)[40],
        isNot(SleepState.wake));
    final interrupted = rows();
    for (var i = 42; i < interrupted.length; i++) {
      interrupted[i]['ts'] = (interrupted[i]['ts'] as int) + 300;
    }
    expect(analyzer().viterbiDecode(interrupted, tuning: tuning)[40],
        SleepState.wake);
  });
}
