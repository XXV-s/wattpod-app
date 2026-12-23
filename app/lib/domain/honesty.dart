import 'models.dart';

/// Below this score a class is not trusted enough to be named (report section 3.7.4).
const f1Target = 0.85;

class Slice {
  const Slice(this.label, this.kwh, {this.isResidual = false, this.index = 0});
  final String label;
  final double kwh;
  final bool isResidual;

  /// Keeps each appliance or circuit on the same colour everywhere.
  final int index;
}

/// What the app may claim about a period. Weak classes are added to the
/// residual, never guessed, and the residual is always the last entry.
List<Slice> honestSlices(Usage u, ModelStatus m, List<String> branches) {
  if (m.mode != OperatingMode.steadyState) {
    // The model is not in charge yet, so show what the branch meters measured.
    return [
      for (final (i, kwh) in u.byBranch.indexed) Slice(branches[i], kwh, index: i),
      Slice(residualLabel, u.branchResidual, isResidual: true),
    ];
  }
  var residual = u.residual;
  final slices = <Slice>[];
  for (final a in Appliance.values) {
    final kwh = u.byAppliance[a] ?? 0;
    if ((m.f1[a] ?? 0) >= f1Target) {
      slices.add(Slice(a.label, kwh, index: a.index));
    } else {
      residual += kwh;
    }
  }
  return [...slices, Slice(residualLabel, residual, isResidual: true)];
}

const residualLabel = 'Unattributed residual';
