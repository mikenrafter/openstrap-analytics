// Replay adapter for edge HMM epoch aggregation and wake preservation.
import 'dart:math' as math;
import 'package:openstrap_analytics/onehz.dart';
import 'hmm_nights.dart';

List<double> rmssdPerSecond(
    List<double> nn, List<double> nnT, List<int> ts, int windowSec) {
  final out = List<double>.filled(ts.length, 0.0);
  var lo = 0, hi = 0;
  for (var i = 0; i < ts.length; i++) {
    final ms = ts[i] * 1000.0;
    while (lo < nn.length && nnT[lo] < ms - windowSec * 1000) lo++;
    while (hi < nn.length && nnT[hi] <= ms) hi++;
    if (hi - lo < 2) continue;
    var s = 0.0, d = 0;
    for (var k = lo + 1; k < hi; k++) {
      if (nnT[k] - nnT[k - 1] > 3000) continue;
      final x = nn[k] - nn[k - 1];
      s += x * x;
      d++;
    }
    if (d > 0) out[i] = math.sqrt(s / d);
  }
  return out;
}

List<String?>? classify(List<Map<String, dynamic>> data,
    {required bool wholeNight, List<double> rhrHistory = const []}) {
  final a = SleepStageAnalyzer();
  final t0 = (data.first['ts'] as num).toDouble();
  a.computeBaseline(wholeNight
      ? data
      : data.where((e) => (e['ts'] as num).toDouble() - t0 <= 7200).toList());
  a.computeMotionBaseline(data);
  a.computeMultiNightBaselines(rhrHistory: rhrHistory);
  if (a.hrMinNight == null || a.rmssdMeanNight == null) return null;
  final epochOf = [
    for (final e in data) (((e['ts'] as num).toDouble() - t0) ~/ 30).toInt()
  ];
  final eps = <Map<String, dynamic>>[];
  final idx = <int, int>{};
  for (var i = 0; i < data.length; i++) {
    final k = idx.putIfAbsent(epochOf[i], () {
      eps.add({
        'hr': 0.0,
        'rmssd': 0.0,
        'enmo': 0.0,
        'skin_temp': 0.0,
        'nh': 0,
        'nr': 0,
        'ne': 0
      });
      return eps.length - 1;
    });
    final e = eps[k];
    final hr = data[i]['hr'] as double,
        r = data[i]['rmssd'] as double,
        en = data[i]['enmo'] as double;
    if (hr > 30 && hr < 200) {
      e['hr'] += hr;
      e['nh']++;
    }
    if (r > 0 && r < 500) {
      e['rmssd'] += r;
      e['nr']++;
    }
    if (en >= 0) {
      e['enmo'] += en;
      e['ne']++;
    }
  }
  for (final e in eps) {
    e['hr'] = e['nh'] == 0 ? 0.0 : e['hr'] / e['nh'];
    e['rmssd'] = e['nr'] == 0 ? 0.0 : e['rmssd'] / e['nr'];
    e['enmo'] = e['ne'] == 0 ? -1.0 : e['enmo'] / e['ne'];
    e['skin_temp'] = 0.0;
  }
  final st = a.viterbiDecode(eps);
  if (st.length != eps.length) return null;
  String lab(SleepState s) => switch (s) {
        SleepState.wake => 'wake',
        SleepState.nremLight => 'light',
        SleepState.nremDeep => 'deep',
        SleepState.rem => 'rem',
      };
  return [
    for (var i = 0; i < data.length; i++)
      () {
        final e = eps[idx[epochOf[i]]!];
        return (e['nh'] == 0 || e['nr'] == 0)
            ? null
            : lab(st[idx[epochOf[i]]!]);
      }()
  ];
}

List<String?>? decodeNight(Night n, List<String> shipped,
    {required bool wholeNight, List<double> rhrHistory = const []}) {
  final len = shipped.length;
  final hrAt = List<double>.filled(len, 0), enAt = List<double>.filled(len, -1);
  for (var i = 0; i < n.hr.length && i < len; i++) {
    final k = (n.accel[i].tsMs / 1000).round() - t0;
    if (k < 0 || k >= len) continue;
    hrAt[k] = n.hr[i];
    final s = n.accel[i];
    enAt[k] = math.max(0.0, math.sqrt(s.x * s.x + s.y * s.y + s.z * s.z) - 1.0);
  }
  final c = correctRr(n.rr, rrTsMs: n.rrTs);
  final e0 = n.rrTs.first - n.rr.first;
  final nnT = [for (final t in c.nnTimesMs) t + e0];
  final rm =
      rmssdPerSecond(c.nn, nnT, [for (var i = 0; i < len; i++) t0 + i], 60);
  return classify([
    for (var i = 0; i < len; i++)
      {
        'ts': t0 + i,
        'hr': shipped[i] == 'unobserved' ? 0.0 : hrAt[i],
        'rmssd': shipped[i] == 'unobserved' ? 0.0 : rm[i],
        'enmo': enAt[i],
        'skin_temp': 0.0,
      }
  ], wholeNight: wholeNight, rhrHistory: rhrHistory);
}

List<String> restage(Night n, List<String> shipped,
    {required bool wholeNight,
    required bool wakeRule,
    List<double> rhrHistory = const []}) {
  final len = shipped.length;
  final labels =
      decodeNight(n, shipped, wholeNight: wholeNight, rhrHistory: rhrHistory);
  if (labels == null) return shipped;
  final m = [
    for (var i = 0; i < len; i++)
      shipped[i] == 'unobserved'
          ? 'unobserved'
          : (wakeRule && labels[i] == 'wake' && shipped[i] != 'wake'
              ? shipped[i]
              : (labels[i] ?? shipped[i]))
  ];
  var prev = '';
  for (var i = 0; i < len; i++) {
    if (m[i] == 'unobserved') continue;
    if (m[i] == 'deep' && prev == 'rem') m[i] = 'light';
    prev = m[i];
  }
  var i = 0;
  while (i < len) {
    if (m[i] != 'wake') {
      i++;
      continue;
    }
    var j = i;
    while (j < len && m[j] == 'wake') j++;
    var decoded = true;
    for (var k = i; k < j; k++) {
      if (labels[k] == null) decoded = false;
    }
    if (decoded && j - i < 15) {
      final sur = i > 0 ? m[i - 1] : 'light';
      for (var k = i; k < j; k++) m[k] = sur == 'unobserved' ? 'light' : sur;
    }
    i = j;
  }
  return m;
}
