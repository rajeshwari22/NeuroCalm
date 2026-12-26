import 'dart:convert';
import 'dart:io';

import '../models/massage_model.dart';
import '../models/session_model.dart';

class ApiConfig {
  static const String baseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://10.0.2.2:8080',
);

  static const register = '/api/auth/register';
  static const login = '/api/auth/login';
  static const profile = '/api/users';

  static const liveData = '/api/telemetry';
  static const history = '/api/history';
  static const sessions = '/api/sessions';
}

class BackendService {
  BackendService._();

  static final instance = BackendService._();

  final List<MassageSession> localSessions = [];

  /// Common authenticated JSON request.
  Future<Map<String, dynamic>> _request({
    required String method,
    required String path,
    required String token,
    Map<String, dynamic>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);

    try {
      final uri = Uri.parse('${ApiConfig.baseUrl}$path');

      final HttpClientRequest request;

      switch (method) {
        case 'POST':
          request = await client.postUrl(uri);
          break;
        case 'GET':
          request = await client.getUrl(uri);
          break;
        default:
          throw ArgumentError('Unsupported HTTP method: $method');
      }

      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $token',
      );
      request.headers.contentType = ContentType.json;

      if (body != null) {
        request.write(jsonEncode(body));
      }

      final response = await request.close().timeout(
            const Duration(seconds: 15),
          );

      final responseText = await response.transform(utf8.decoder).join();

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Request failed (${response.statusCode}). '
          '${responseText.isNotEmpty ? responseText : ''}',
        );
      }

      if (responseText.isEmpty) return {};

      final decoded = jsonDecode(responseText);

      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid server response.');
      }

      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  /// Creates a new authenticated massage session.
  Future<int> startSession({
    required String token,
    required Intensity intensity,
    required String rhythm,
    required String zone,
  }) async {
    final result = await _request(
      method: 'POST',
      path: '${ApiConfig.sessions}/start',
      token: token,
      body: {
        'intensity': intensity.name.toUpperCase(),
        'rhythm': rhythm,
        'zone': zone,
      },
    );

    final id = result['id'];

    if (id is num) return id.toInt();

    if (id is String) {
      return int.parse(id);
    }

    throw const FormatException(
      'The backend did not return a valid session ID.',
    );
  }

  /// Submits one authenticated PPG and motor-state batch.
  Future<SensorSnapshot> submitTelemetry({
    required String token,
    required int sessionId,
    required List<Map<String, dynamic>> ppg,
    required List<Map<String, dynamic>> motors,
  }) async {
    final result = await _request(
      method: 'POST',
      path: ApiConfig.liveData,
      token: token,
      body: {
        'sessionId': sessionId,
        'ppg': ppg,
        'motors': motors,
        'heartRate': null,
      },
    );

    List<double> convertList(dynamic value) {
      if (value is! List) return [];

      return value.whereType<num>().map((item) => item.toDouble()).toList();
    }

    final timestamp = DateTime.tryParse(
      result['timestamp']?.toString() ?? '',
    );

    final motorList =
        result['motors'] is List ? (result['motors'] as List) : const [];

    return SensorSnapshot(
      ppg: convertList(result['ppg']),
      bvp: convertList(result['bvp']),
      heartRate: (result['heartRate'] as num?)?.toInt(),
      quality: result['quality']?.toString().toLowerCase() ?? 'unknown',
      time: timestamp?.toLocal() ?? DateTime.now(),
      isLive: true,
      heartRateEstimated: result['heartRateEstimated'] as bool?,
      motorInterferenceSuspected: result['motorInterferenceSuspected'] == true,
      motorInterferenceNote: result['motorInterferenceNote']?.toString(),
      motorStates: motorList.map((motor) {
        if (motor is! Map) return 'Unknown';

        final zone = motor['zone']?.toString() ?? 'Unknown';
        final active = motor['active'] == true;

        return '$zone: ${active ? 'ON' : 'OFF'}';
      }).toList(),
      dataNote: result['dataNote']?.toString(),
      recommendationStatus: result['recommendationStatus']?.toString(),
      recommendationMessage: result['recommendationMessage']?.toString(),
      recommendedIntensity: result['recommendedIntensity']?.toString(),
      recommendationReason: result['recommendationReason']?.toString(),
    );
  }

  /// Ends a session and saves its actual active duration.
  Future<void> endSession({
    required String token,
    required int sessionId,
    required int durationSeconds,
    String? note,
  }) async {
    await _request(
      method: 'POST',
      path: '${ApiConfig.sessions}/$sessionId/end',
      token: token,
      body: {
        'durationSeconds': durationSeconds,
        if (note != null) 'note': note,
      },
    );
  }

  /// Fetches completed sessions belonging to the authenticated user.
  Future<List<MassageSession>> fetchHistory({
    required String token,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);

    try {
      final request = await client.getUrl(
        Uri.parse('${ApiConfig.baseUrl}${ApiConfig.history}'),
      );

      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $token',
      );

      final response = await request.close().timeout(
            const Duration(seconds: 15),
          );

      final responseText = await response.transform(utf8.decoder).join();

      if (response.statusCode != 200) {
        throw HttpException(
          'History request failed (${response.statusCode}).',
        );
      }

      final decoded = jsonDecode(responseText);

      if (decoded is! List) {
        throw const FormatException('Invalid history response.');
      }

      return decoded
          .whereType<Map<String, dynamic>>()
          .where((item) => item['status'] == 'COMPLETED')
          .map((item) {
        final intensityText =
            item['intensity']?.toString().toLowerCase() ?? 'medium';

        final intensity = Intensity.values.firstWhere(
          (value) => value.name.toLowerCase() == intensityText,
          orElse: () => Intensity.medium,
        );

        final rhythmText = item['rhythm']?.toString() ?? '';

        final pattern = MassagePattern.values.firstWhere(
          (value) =>
              value.name.toLowerCase() == rhythmText.toLowerCase() ||
              value.label.toLowerCase() == rhythmText.toLowerCase(),
          orElse: () => MassagePattern.sequentialWave,
        );

        final zoneText = item['zone']?.toString().toLowerCase() ?? 'both';

        final zone = MotorZone.values.firstWhere(
          (value) => value.name.toLowerCase() == zoneText,
          orElse: () => MotorZone.both,
        );

        final durationSeconds = (item['durationSeconds'] as num?)?.toInt() ?? 0;

        final summary = item['summary'] as Map<String, dynamic>?;

        return MassageSession(
          id: item['id']?.toString() ?? '',
          time: DateTime.parse(
            item['startTime'].toString(),
          ).toLocal(),
          intensity: intensity,
          pattern: pattern,
          zone: zone,
          minutes: (durationSeconds / 60).round(),
          avgHr: (summary?['averageHeartRate'] as num?)?.round(),
          peakHr: (summary?['peakHeartRate'] as num?)?.toInt(),
        );
      }).toList();
    } finally {
      client.close(force: true);
    }
  }

  /// Fetches authenticated user profile.
  Future<Map<String, String>> fetchProfile({
    required int userId,
    required String token,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);

    try {
      final request = await client.getUrl(
        Uri.parse('${ApiConfig.baseUrl}${ApiConfig.profile}/$userId'),
      );

      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $token',
      );

      final response = await request.close().timeout(
            const Duration(seconds: 15),
          );

      final responseText = await response.transform(utf8.decoder).join();

      if (response.statusCode != 200) {
        throw HttpException(
          'Profile request failed (${response.statusCode}).',
        );
      }

      final data = jsonDecode(responseText) as Map<String, dynamic>;

      return {
        'User ID': data['id']?.toString() ?? '',
        'Name': data['name']?.toString() ?? '',
        'Email': data['email']?.toString() ?? '',
        'Created At': data['createdAt']?.toString() ?? 'Unavailable',
      };
    } finally {
      client.close(force: true);
    }
  }
}
