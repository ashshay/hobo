/// Zero-dependency deterministic property-based testing harness with shrinking.
///
/// Every property runs with a fixed seed by default so CI failures are 100%
/// reproducible and print the exact seed, trial index, and minimal shrunk
/// counterexample.
library;

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

/// Deterministic PRNG with domain-specific generators for Hobo data types.
class PbtRng {
  PbtRng(this.seed) : _rng = math.Random(seed);

  final int seed;
  final math.Random _rng;

  bool nextBool() => _rng.nextBool();
  double nextDouble() => _rng.nextDouble();
  int nextInt(int max) => _rng.nextInt(max);

  int intInRange(int min, int max) {
    assert(min <= max);
    if (min == max) return min;
    return min + _rng.nextInt(max - min + 1);
  }

  double doubleInRange(double min, double max) =>
      min + _rng.nextDouble() * (max - min);

  T pick<T>(List<T> items) => items[_rng.nextInt(items.length)];

  /// Generates edge-case doubles including finite bounds, NaN, and ±Infinity.
  double edgyDouble({bool allowNonFinite = true}) {
    if (allowNonFinite) {
      final roll = _rng.nextInt(20);
      if (roll == 0) return double.nan;
      if (roll == 1) return double.infinity;
      if (roll == 2) return double.negativeInfinity;
      if (roll == 3) return -0.0;
      if (roll == 4) return 0.0;
    }
    return doubleInRange(-1000.0, 1000.0);
  }

  static const _asciiChars =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./:@#?=&%+ ';
  static const _unicodeSamples = <String>[
    '微博',
    '超话',
    '测试',
    'İ', // U+0130: Turkish dotted I whose toLowerCase() expands length in UTF-16
    'ı',
    'ß',
    'é',
    'e\u0301',
    '😀',
    '👨‍👩‍👧‍👦',
    '&amp;',
    '&#38;lt;',
    '&lt;script&gt;',
    '<br/>',
    '//@用户A: ',
    '#话题#',
    'http://t.cn/A6test/@user',
    '\r\n',
    '\u0000',
    ' ',
  ];

  String asciiString({int minLen = 0, int maxLen = 24}) {
    final len = intInRange(minLen, maxLen);
    final buf = StringBuffer();
    for (var i = 0; i < len; i++) {
      buf.write(_asciiChars[_rng.nextInt(_asciiChars.length)]);
    }
    return buf.toString();
  }

  String tokenString({int minLen = 1, int maxLen = 12}) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789_';
    final len = intInRange(minLen, maxLen);
    final buf = StringBuffer();
    for (var i = 0; i < len; i++) {
      buf.write(chars[_rng.nextInt(chars.length)]);
    }
    return buf.toString();
  }

  /// Generates arbitrary Unicode strings mixing ASCII, CJK, emoji, combining
  /// marks, Turkish `İ`, HTML snippets, and control characters.
  String unicodeString({int minParts = 0, int maxParts = 10}) {
    final parts = intInRange(minParts, maxParts);
    final buf = StringBuffer();
    for (var i = 0; i < parts; i++) {
      if (_rng.nextBool()) {
        buf.write(pick(_unicodeSamples));
      } else {
        buf.write(asciiString(minLen: 1, maxLen: 6));
      }
    }
    return buf.toString();
  }

  /// Generates a small list of items from [gen].
  List<T> listOf<T>(
    T Function(PbtRng) gen, {
    int minLen = 0,
    int maxLen = 12,
  }) {
    final len = intInRange(minLen, maxLen);
    return List<T>.generate(len, (_) => gen(this));
  }
}

/// Standard shrinkers to report minimal counterexamples on failure.
Iterable<int> shrinkInt(int value) sync* {
  if (value == 0) return;
  yield 0;
  if (value < 0) yield -value;
  var half = value ~/ 2;
  while (half != 0 && half != value) {
    yield half;
    half ~/= 2;
  }
  yield value > 0 ? value - 1 : value + 1;
}

Iterable<String> shrinkString(String value) sync* {
  if (value.isEmpty) return;
  yield '';
  if (value.length > 1) {
    final mid = value.length ~/ 2;
    yield value.substring(0, mid);
    yield value.substring(mid);
    yield value.substring(0, value.length - 1);
    yield value.substring(1);
  }
}

Iterable<List<T>> shrinkList<T>(List<T> value) sync* {
  if (value.isEmpty) return;
  yield const [];
  if (value.length > 1) {
    final mid = value.length ~/ 2;
    yield value.sublist(0, mid);
    yield value.sublist(mid);
    yield value.sublist(0, value.length - 1);
  }
}

/// Runs [property] for [trials] generated inputs with deterministic [seed].
/// On failure, greedily shrinks the failing input using [shrink] (if provided)
/// and fails the test with full diagnostic info.
void forAll<T>(
  T Function(PbtRng rng) gen,
  void Function(T value) property, {
  int trials = 120,
  int seed = 0x5EED2026,
  Iterable<T> Function(T value)? shrink,
  String? label,
}) {
  final rng = PbtRng(seed);
  for (var i = 0; i < trials; i++) {
    final input = gen(rng);
    try {
      property(input);
    } on Object catch (err, st) {
      var minimal = input;
      Object minErr = err;
      if (shrink != null) {
        var improved = true;
        var steps = 0;
        while (improved && steps < 64) {
          improved = false;
          for (final candidate in shrink(minimal)) {
            steps++;
            try {
              property(candidate);
            } on Object catch (candErr) {
              minimal = candidate;
              minErr = candErr;
              improved = true;
              break;
            }
            if (steps >= 64) break;
          }
        }
      }
      fail(
        'Property ${label ?? ''} failed on trial $i/$trials (seed=$seed)\n'
        'Counterexample: $minimal\n'
        'Error: $minErr\n$st',
      );
    }
  }
}

/// Async variant of [forAll] for properties touching disk/async state machines.
Future<void> forAllAsync<T>(
  T Function(PbtRng rng) gen,
  Future<void> Function(T value) property, {
  int trials = 40,
  int seed = 0x5EED2026,
  String? label,
}) async {
  final rng = PbtRng(seed);
  for (var i = 0; i < trials; i++) {
    final input = gen(rng);
    try {
      await property(input);
    } on Object catch (err, st) {
      fail(
        'Async property ${label ?? ''} failed on trial $i/$trials (seed=$seed)\n'
        'Counterexample: $input\n'
        'Error: $err\n$st',
      );
    }
  }
}
