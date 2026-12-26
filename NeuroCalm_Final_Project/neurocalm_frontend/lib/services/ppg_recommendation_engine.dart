import 'dart:math';

import '../models/massage_model.dart';
import '../models/ppg_sample.dart';

/// Experimental rule-based recommendations based on observed MAX30100
/// readings. These thresholds are not clinically validated stress thresholds.
class PpgRecommendation {
  final double averageIr;
  final double averageRed;
  final double combinedAverage;
  final Intensity intensity;
  final MassagePattern pattern;
  final int durationMinutes;

  const PpgRecommendation({
    required this.averageIr,
    required this.averageRed,
    required this.combinedAverage,
    required this.intensity,
    required this.pattern,
    required this.durationMinutes,
  });
}

class PpgRecommendationEngine {
  static const int minimumSamples = 20;
  static const double minimumValidFraction = 0.8;

  static const List<MassagePattern> _patterns = MassagePattern.values;
  static final Random _random = Random();

  /// Generates a recommendation from valid PPG samples.
  static PpgRecommendation? generate(List<PpgSample> samples) {
    if (!_hasEnoughValidSamples(samples)) return null;

    final validSamples = _getValidSamples(samples);

    final averageIr = _calculateAverage(
      validSamples.map((sample) => sample.ir),
    );

    final averageRed = _calculateAverage(
      validSamples.map((sample) => sample.red),
    );

    final combinedAverage = (averageIr + averageRed) / 2;

    late final Intensity intensity;
    late final int durationMinutes;

    if (combinedAverage <= 2100) {
      intensity = Intensity.light;
      durationMinutes = 5;
    } else if (combinedAverage <= 2300) {
      intensity = Intensity.medium;
      durationMinutes = _random.nextBool() ? 5 : 2;
    } else {
      intensity = _random.nextBool() ? Intensity.medium : Intensity.heavy;
      durationMinutes = _random.nextBool() ? 2 : 1;
    }

    final pattern = _patterns[_random.nextInt(_patterns.length)];

    return PpgRecommendation(
      averageIr: averageIr,
      averageRed: averageRed,
      combinedAverage: combinedAverage,
      intensity: intensity,
      pattern: pattern,
      durationMinutes: durationMinutes,
    );
  }

  /// Checks whether the capture contains enough valid samples.
  static bool _hasEnoughValidSamples(List<PpgSample> samples) {
    if (samples.length < minimumSamples) return false;

    final validCount =
        samples.where((sample) => sample.ir > 0 && sample.red > 0).length;

    return validCount >= samples.length * minimumValidFraction;
  }

  /// Returns samples with valid IR and RED readings.
  static List<PpgSample> _getValidSamples(List<PpgSample> samples) {
    return samples
        .where((sample) => sample.ir > 0 && sample.red > 0)
        .toList(growable: false);
  }

  /// Calculates the average of the supplied readings.
  static double _calculateAverage(Iterable<num> readings) {
    final values = readings.toList(growable: false);

    if (values.isEmpty) return 0;

    final total = values.fold<double>(
      0,
      (sum, value) => sum + value.toDouble(),
    );

    return total / values.length;
  }

  /// Explains why a recommendation could not be generated.
  static String unavailableReason(List<PpgSample> samples) {
    if (samples.length < minimumSamples) {
      return 'Not enough PPG samples were received. Keep the sensor still and capture again.';
    }

    final validSamples = _getValidSamples(samples);

    if (validSamples.length < samples.length * minimumValidFraction) {
      return 'The PPG capture contains too many invalid IR/RED samples. Adjust sensor contact and capture again.';
    }

    return 'Unable to generate a recommendation from this capture. Please capture again.';
  }
}
