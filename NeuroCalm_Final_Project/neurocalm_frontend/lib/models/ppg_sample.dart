class PpgSample {
  /// Raw infrared reading from the MAX30100 sensor.
  final int ir;

  /// Raw red-light reading from the MAX30100 sensor.
  final int red;

  /// Timestamp of the sample in milliseconds.
  final int timestamp;

  const PpgSample({
    required this.ir,
    required this.red,
    required this.timestamp,
  });

  /// Creates a PPG sample from a JSON object.
  factory PpgSample.fromJson(Map<String, dynamic> json) {
    return PpgSample(
      ir: (json['ir'] as num).toInt(),
      red: (json['red'] as num).toInt(),
      timestamp: (json['timestamp'] as num).toInt(),
    );
  }

  /// Converts the sample into a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'ir': ir,
      'red': red,
      'timestamp': timestamp,
    };
  }

  @override
  String toString() {
    return 'PpgSample(ir: $ir, red: $red, timestamp: $timestamp)';
  }
}
