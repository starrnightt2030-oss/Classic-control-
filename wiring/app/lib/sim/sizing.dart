import 'dart:math' as math;

import 'model.dart';
import 'solver.dart';

/// Copper resistivity (Ω·mm²/m).
const double rhoCu = 0.0175;

/// Biggest breaker allowed on each conductor section (copper, PVC, in conduit).
final maxBreakerFor = <double, int>{1.5: 10, 2.5: 16, 4.0: 25, 6.0: 32, 10.0: 40, 16.0: 63};

/// Power factor used for a load when working out its current.
double powerFactor(Kind k) => switch (k) {
      Kind.lamp || Kind.heater || Kind.socket => 1.0,
      _ => 0.85,
    };

/// Watts a load counts for in the design of its circuit.
double designWatts(Part p) => switch (p.kind) {
      Kind.bell => 10,
      Kind.lock => 12,
      Kind.tube => (p.watts > 0 ? p.watts : 36) * 1.25, // tube + ballast losses
      _ => (p.watts > 0 ? p.watts : defaultWatts(p.kind)).toDouble(),
    };

/// The result of sizing one breaker's circuit.
class CircuitSize {
  final Part breaker;
  final List<Part> loads;
  final double watts;
  final double amps;
  final int breakerA; // recommended rating
  final double section; // recommended conductor section (mm²)
  final double dropPct; // voltage drop with the recommended section
  final double dropLimit;
  final List<int> wires; // indexes of the phase wires of this circuit
  final List<String> warnings;
  CircuitSize(this.breaker, this.loads, this.watts, this.amps, this.breakerA, this.section, this.dropPct, this.dropLimit, this.wires, this.warnings);
  bool get ok => warnings.isEmpty;
}

/// Terminals joined inside a part for the purpose of tracing a circuit (switches closed).
/// Breakers, RCDs and meters only pass from their input to their output.
List<(String, String, bool)> _links(Part p) {
  (String, String, bool) u(String a, String b) => (a, b, false);
  (String, String, bool) d(String a, String b) => (a, b, true);
  return switch (p.kind) {
    Kind.mcb => [d('in', 'out')],
    Kind.mcb2 || Kind.rcd || Kind.meter => [d('Li', 'Lo'), d('Ni', 'No')],
    Kind.sw1 || Kind.dimmer || Kind.fanreg || Kind.pb => [u('L', '1')],
    Kind.sw2 => [u('C', '1'), u('C', '2')],
    Kind.swi => [u('A1', 'B1'), u('A1', 'B2'), u('A2', 'B1')],
    Kind.swd => [u('L', '1'), u('L', '2')],
    Kind.dpsw => [u('Li', 'Lo'), u('Ni', 'No')],
    Kind.stair => [u('L', 'O'), u('L', 'S')],
    Kind.pir || Kind.photocell => [u('L', 'O')],
    Kind.ballast || Kind.starter => [u('1', '2')],
    _ => const [],
  };
}

/// Terminal of a load that counts as its feed.
bool _isFeed(Part p, String t) => switch (p.kind) {
      Kind.bell || Kind.lock => true,
      Kind.tube => true,
      Kind.driver || Kind.lamp || Kind.socket || Kind.heater || Kind.fan || Kind.exhaust => t == 'L',
      _ => false,
    };

/// Sizes the circuit behind every breaker on the board.
List<CircuitSize> sizeCircuits(Sim s) {
  // adjacency of terminals
  final adj = <String, List<String>>{};
  void edge(String a, String b, {bool directed = false}) {
    adj.putIfAbsent(a, () => []).add(b);
    if (!directed) adj.putIfAbsent(b, () => []).add(a);
  }

  for (final w in s.wires) {
    edge(w.a, w.b);
  }
  for (final p in s.parts) {
    for (final l in _links(p)) {
      edge('${p.id}.${l.$1}', '${p.id}.${l.$2}', directed: l.$3);
    }
  }
  final out = <CircuitSize>[];
  for (final b in s.parts.where((p) => breakerKinds.contains(p.kind))) {
    final start = b.kind == Kind.mcb ? '${b.id}.out' : '${b.id}.Lo';
    final seen = <String>{start};
    final q = [start];
    while (q.isNotEmpty) {
      final k = q.removeLast();
      for (final n in adj[k] ?? const <String>[]) {
        if (seen.add(n)) q.add(n);
      }
    }
    final loads = <Part>[];
    for (final p in s.parts.where((p) => loadKinds.contains(p.kind))) {
      if (p.type.terms.any((t) => seen.contains('${p.id}.${t.id}') && _isFeed(p, t.id))) loads.add(p);
    }
    var watts = 0.0, amps = 0.0;
    for (final p in loads) {
      final w = designWatts(p);
      watts += w;
      amps += w / (mains * powerFactor(p.kind));
    }
    final hasSocket = loads.any((p) => p.kind == Kind.socket);
    final lightingOnly = loads.every((p) => const {Kind.lamp, Kind.tube, Kind.driver, Kind.bell, Kind.lock}.contains(p.kind));
    var breakerA = mcbRatings.firstWhere((r) => r >= amps, orElse: () => mcbRatings.last);
    if (hasSocket) breakerA = math.max(breakerA, 16);
    if (loads.any((p) => p.kind == Kind.heater)) breakerA = math.max(breakerA, 20);
    var section = cableSections.firstWhere((c) => maxBreakerFor[c]! >= breakerA, orElse: () => cableSections.last);
    final limit = lightingOnly ? 3.0 : 5.0;
    double drop(double sec) => 2 * b.len * amps * rhoCu / sec / mains * 100;
    while (drop(section) > limit && section < cableSections.last) {
      section = cableSections[cableSections.indexOf(section) + 1];
    }
    // the phase wires of this circuit
    final wires = <int>[];
    for (var i = 0; i < s.wires.length; i++) {
      final w = s.wires[i];
      if (seen.contains(w.a) || seen.contains(w.b)) wires.add(i);
    }
    final warnings = <String>[];
    if (loads.isEmpty) warnings.add('مفيش أحمال متوصلة على القاطع ده');
    if (amps > b.rating) warnings.add('القاطع ${b.rating}A أصغر من تيار الحمل ${amps.toStringAsFixed(1)}A وهيفصل');
    if (wires.isNotEmpty) {
      final thin = wires.map((i) => s.wires[i].sec).reduce(math.min);
      final maxB = maxBreakerFor[thin] ?? 10;
      if (b.rating > maxB) warnings.add('القاطع ${b.rating}A أكبر من تحمل سلك ${_fmt(thin)} مم² (أقصى $maxB A)');
      if (thin < section) warnings.add('مقطع السلك ${_fmt(thin)} مم² أقل من المطلوب ${_fmt(section)} مم²');
    }
    out.add(CircuitSize(b, loads, watts, amps, breakerA, section, drop(section), limit, wires, warnings));
  }
  return out;
}

String _fmt(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
String fmtSec(double v) => _fmt(v);
