import 'massage_model.dart';

class MassageSession {
  final String id;
  final DateTime time;
  final Intensity intensity;
  final MassagePattern pattern;
  final MotorZone zone;
  final int minutes;
  final int? avgHr;
  final int? peakHr;
  const MassageSession({
    required this.id,
    required this.time,
    required this.intensity,
    required this.pattern,
    required this.zone,
    required this.minutes,
    this.avgHr,
    this.peakHr,
  });
}

/// One batch of physiological data.
/// isLive means the data was processed by the backend.
/// Simulated readings are separately identified by the dashboard.
class SensorSnapshot {
  final List<double> ppg;
  final List<double> bvp;
  final int? heartRate;
  final String quality;
  final DateTime time;
  final bool isLive;

  final bool? heartRateEstimated;
  final bool motorInterferenceSuspected;
  final String? motorInterferenceNote;
  final List<String> motorStates;
  final String? dataNote;
  final String? recommendationStatus;
  final String? recommendationMessage;
  final String? recommendedIntensity;
  final String? recommendationReason;

  const SensorSnapshot({
    required this.ppg,
    required this.bvp,
    required this.heartRate,
    required this.quality,
    required this.time,
    required this.isLive,
    this.heartRateEstimated,
    this.motorInterferenceSuspected = false,
    this.motorInterferenceNote,
    this.motorStates = const [],
    this.dataNote,
    this.recommendationStatus,
    this.recommendationMessage,
    this.recommendedIntensity,
    this.recommendationReason,
  });
}
