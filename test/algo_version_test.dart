// Counters move for direct algorithm/output changes, including rounding and
// abstention. Dependency-only changes propagate through deps.
import 'package:openstrap_analytics/onehz.dart';
import 'package:test/test.dart';

void main() {
  test('merged output revisions move their owning groups', () {
    expect(
      {
        for (final g in kAnalyticsGroupRegistry.groups)
          if (g.counter != 1) g.id: g.counter,
      },
      const {
        'found.core': 2, // Lomb–Scargle sample origin.
        'found.rr_correction': 2, // Artifact-run cap.
        'found.energy': 3, // Minute energy floor and implausible-day abstention.
        'sleep.stage': 5, // Fork staging, wake rules, HR fallback and session HRV.
        'hrv.freq': 3, // HRV aggregation and the low-HR RMSSD second look.
        'night.rhythm': 2, // Circadian and gap-aware irregular screening.
        'readiness.stress_illness': 2, // Anomaly gap carry and cycle cap.
        'activity.load': 3, // Load aggregation and guarded per-minute strain.
      },
    );
  });
}
