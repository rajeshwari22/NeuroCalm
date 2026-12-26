import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/ppg_sample.dart';
import '../models/session_model.dart';
import '../services/auth_service.dart';
import '../services/backend_service.dart';
import '../services/bluetooth_service.dart';
import '../services/massage_service.dart';
import '../utils/app_theme.dart';
import '../widgets/action_buttons.dart';
import '../widgets/bottom_sheet.dart';
import '../widgets/monitoring_graph.dart';
import '../widgets/neuro_logo.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _bt = BluetoothService.instance;
  final _massage = MassageService.instance;

  // Empty initial state: no simulated readings.
  SensorSnapshot _data = SensorSnapshot(
    ppg: const [],
    bvp: const [],
    heartRate: null,
    quality: 'unknown',
    time: DateTime.now(),
    isLive: false,
  );

  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSubscription;
  StreamSubscription<PpgSample>? _ppgSubscription;
  StreamSubscription<String>? _deviceEventSubscription;

  bool _socketConnecting = false;
  bool _ppgWindowActive = false;

  int? _monitoringSessionId;
  int _windowSampleCount = 0;

  String _monitoringStatus = 'Connect NeuroCalm-C3 to receive sensor data';

  // Samples collected during ESP32-reported PPG windows.
  final List<PpgSample> _windowSamples = [];

  static const int _maxGraphSamples = 150;
  static const int _maxWindowSamples = 2000;

  @override
  void initState() {
    super.initState();

    _bt.addListener(_onStateChanged);
    _massage.addListener(_onStateChanged);

    // Subscribe to actual PPG samples received from ESP32.
    _ppgSubscription = _bt.ppgStream.listen(
      _onPpgSample,
      onError: (error) {
        if (!mounted) return;

        setState(() {
          _monitoringStatus = 'BLE PPG stream error: $error';
        });
      },
    );

    // Subscribe to PPG capture and massage events.
    _deviceEventSubscription = _bt.deviceEventStream.listen(
      _onDeviceEvent,
      onError: (error) {
        if (!mounted) return;

        setState(() {
          _monitoringStatus = 'Device event error: $error';
        });
      },
    );

    _syncMonitoring();
  }

  // ---------------------------------------------------------------------------
  // STATE MANAGEMENT
  // ---------------------------------------------------------------------------

  void _onStateChanged() {
    _syncMonitoring();

    if (mounted) {
      setState(() {});
    }
  }

  // ---------------------------------------------------------------------------
  // REAL BLE PPG DATA
  // ---------------------------------------------------------------------------

  void _onPpgSample(PpgSample sample) {
    if (!mounted) return;

    final irValues = List<double>.from(_data.ppg);
    final redValues = List<double>.from(_data.bvp);

    // IR channel.
    irValues.add(sample.ir.toDouble());

    // RED channel.
    redValues.add(sample.red.toDouble());

    // Keep graph memory usage bounded.
    if (irValues.length > _maxGraphSamples) {
      irValues.removeRange(
        0,
        irValues.length - _maxGraphSamples,
      );
    }

    if (redValues.length > _maxGraphSamples) {
      redValues.removeRange(
        0,
        redValues.length - _maxGraphSamples,
      );
    }

    // Collect samples only during ESP32-reported PPG windows.
    if (_ppgWindowActive) {
      _windowSamples.add(sample);

      if (_windowSamples.length > _maxWindowSamples) {
        _windowSamples.removeAt(0);
      }

      _windowSampleCount = _windowSamples.length;
    }

    // ESP32 may provide uptime instead of epoch timestamp.
    final sampleTime = sample.timestamp > 1000000000000
        ? DateTime.fromMillisecondsSinceEpoch(sample.timestamp)
        : DateTime.now();

    setState(() {
      _data = SensorSnapshot(
        ppg: irValues,
        bvp: redValues,
        heartRate: _data.heartRate,
        quality: _data.quality,
        time: sampleTime,
        isLive: true,
        heartRateEstimated: _data.heartRateEstimated,
        motorInterferenceSuspected: _data.motorInterferenceSuspected,
        motorInterferenceNote: _data.motorInterferenceNote,
        motorStates: _data.motorStates,
        dataNote: _data.dataNote,
        recommendationStatus: _data.recommendationStatus,
        recommendationMessage: _data.recommendationMessage,
        recommendedIntensity: _data.recommendedIntensity,
        recommendationReason: _data.recommendationReason,
      );

      if (_ppgWindowActive) {
        _monitoringStatus =
            'PPG window active • $_windowSampleCount samples received';
      } else {
        _monitoringStatus = 'Live PPG data received from NeuroCalm-C3';
      }
    });
  }

  // ---------------------------------------------------------------------------
  // ESP32 DEVICE EVENTS
  // ---------------------------------------------------------------------------

  /// Extracts the event name even if the firmware attaches extra information.
  String _eventName(String event) {
    final normalized = event.trim();

    if (normalized.isEmpty) return '';

    return normalized.split(RegExp(r'[;:,]')).first.trim().toUpperCase();
  }

  void _onDeviceEvent(String event) {
    if (!mounted) return;

    final message = event.trim();

    if (message.isEmpty) return;

    final eventName = _eventName(message);

    switch (eventName) {
      case 'PPG_WINDOW_START':
      case 'PPG_CAPTURE_STARTED':
        setState(() {
          _ppgWindowActive = true;
          _windowSamples.clear();
          _windowSampleCount = 0;
          _monitoringStatus = 'PPG acquisition started';
        });
        break;

      case 'PPG_WINDOW_END':
      case 'PPG_CAPTURE_DONE':
        setState(() {
          _ppgWindowActive = false;
          _windowSampleCount = _windowSamples.length;
          _monitoringStatus = 'PPG acquisition completed • '
              '$_windowSampleCount samples collected';
        });

        // The collected IR and RED samples remain separate.
        // Do not interpret raw IR/RED values as blood volume.
        break;

      case 'PPG_SENSOR_ERROR':
        setState(() {
          _ppgWindowActive = false;
          _monitoringStatus = 'PPG sensor error: $message';
        });
        break;

      case 'SESSION_STARTED':
        setState(() {
          _monitoringStatus = 'Massage session started';
        });
        break;

      case 'SESSION_PAUSED':
        setState(() {
          _monitoringStatus = 'Massage session paused';
        });
        break;

      case 'SESSION_RESUMED':
        setState(() {
          _monitoringStatus = 'Massage session resumed';
        });
        break;

      case 'SESSION_STOPPED':
        setState(() {
          _ppgWindowActive = false;
          _monitoringStatus = 'Massage session stopped';
        });
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // BACKEND WEBSOCKET
  // ---------------------------------------------------------------------------

  void _syncMonitoring() {
    final sessionId = _massage.activeSessionId;
    final token = AuthService.instance.token;

    final canMonitor = _bt.isConnected &&
        _massage.active &&
        sessionId != null &&
        token != null &&
        token.isNotEmpty;

    if (!canMonitor) {
      _stopMonitoring();

      if (!_bt.isConnected) {
        _monitoringStatus = 'Waiting for NeuroCalm-C3 connection';
      } else if (!_massage.active) {
        _monitoringStatus = _data.isLive
            ? 'BLE connected • waiting for a massage session'
            : 'Connected • waiting for PPG samples';
      } else {
        _monitoringStatus = 'Waiting for authentication';
      }

      return;
    }

    if (_monitoringSessionId != sessionId) {
      _stopMonitoring();
      _monitoringSessionId = sessionId;
    }

    if (_socket == null && !_socketConnecting) {
      _connectMonitoring(sessionId, token);
    }
  }

  Future<void> _connectMonitoring(
    int sessionId,
    String token,
  ) async {
    _socketConnecting = true;

    try {
      final wsBase = ApiConfig.baseUrl
          .replaceFirst('https://', 'wss://')
          .replaceFirst('http://', 'ws://');

      final uri = Uri.parse('$wsBase/ws/monitoring');

      final socket = await WebSocket.connect(
        uri.toString(),
        headers: {
          HttpHeaders.authorizationHeader: 'Bearer $token',
        },
      );

      // Discard an outdated connection.
      if (!mounted || _monitoringSessionId != sessionId) {
        await socket.close();
        return;
      }

      _socket = socket;

      _socketSubscription = socket.listen(
        (event) {
          try {
            final decoded = jsonDecode(event.toString());

            if (decoded is! Map<String, dynamic>) return;

            final incomingSessionId = (decoded['sessionId'] as num?)?.toInt();

            if (incomingSessionId != sessionId) return;

            final snapshot = _snapshotFromWebSocket(decoded);

            if (!mounted) return;

            setState(() {
              _data = snapshot;

              _monitoringStatus = _data.isLive
                  ? 'BLE PPG live • Backend WebSocket connected'
                  : 'Backend WebSocket connected';
            });
          } catch (e) {
            debugPrint('WebSocket message parsing error: $e');
          }
        },
        onError: (error) {
          if (!mounted) return;

          setState(() {
            _monitoringStatus =
                'BLE sensor active • Backend WebSocket unavailable';
          });
        },
        onDone: () {
          _socket = null;
          _socketSubscription = null;

          if (!mounted) return;

          setState(() {
            _monitoringStatus =
                'BLE sensor active • Backend WebSocket disconnected';
          });
        },
      );
    } catch (e) {
      debugPrint('Monitoring WebSocket connection error: $e');

      if (mounted) {
        setState(() {
          _monitoringStatus =
              'BLE sensor active • Backend WebSocket unavailable';
        });
      }
    } finally {
      _socketConnecting = false;
    }
  }

  // ---------------------------------------------------------------------------
  // BACKEND SNAPSHOT PARSING
  // ---------------------------------------------------------------------------

  SensorSnapshot _snapshotFromWebSocket(
    Map<String, dynamic> json,
  ) {
    final timestamp = DateTime.tryParse(
      json['timestamp']?.toString() ?? '',
    );

    final motors = json['motors'] is List ? json['motors'] as List : const [];

    return SensorSnapshot(
      // Preserve actual IR and RED BLE graph data.
      ppg: _data.ppg,
      bvp: _data.bvp,

      heartRate: (json['heartRate'] as num?)?.toInt(),

      quality: json['quality']?.toString().toLowerCase() ?? 'unknown',

      time: timestamp?.toLocal() ?? _data.time,

      isLive: _data.isLive,

      heartRateEstimated: json['heartRateEstimated'] as bool?,

      motorInterferenceSuspected: json['motorInterferenceSuspected'] == true,

      motorInterferenceNote: json['motorInterferenceNote']?.toString(),

      motorStates: motors.map((motor) {
        if (motor is! Map) return 'Unknown';

        final zone = motor['zone']?.toString() ?? 'Unknown';

        final active = motor['active'] == true;

        return '$zone: ${active ? 'ON' : 'OFF'}';
      }).toList(),

      dataNote: json['dataNote']?.toString(),
      recommendationStatus: json['recommendationStatus']?.toString(),
      recommendationMessage: json['recommendationMessage']?.toString(),
      recommendedIntensity: json['recommendedIntensity']?.toString(),
      recommendationReason: json['recommendationReason']?.toString(),
    );
  }

  // ---------------------------------------------------------------------------
  // CLEANUP
  // ---------------------------------------------------------------------------

  void _stopMonitoring() {
    _monitoringSessionId = null;

    _socketSubscription?.cancel();
    _socketSubscription = null;

    final socket = _socket;
    _socket = null;

    if (socket != null) {
      unawaited(socket.close());
    }
  }

  @override
  void dispose() {
    _stopMonitoring();

    _ppgSubscription?.cancel();
    _deviceEventSubscription?.cancel();

    _bt.removeListener(_onStateChanged);
    _massage.removeListener(_onStateChanged);

    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // DASHBOARD UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final connected = _bt.isConnected;

    final qualityColor = switch (_data.quality.toLowerCase()) {
      'good' => AppColors.ok,
      'moderate' => Colors.orange,
      'poor' => Colors.red,
      _ => Colors.black54,
    };
    final recommendationColor =
        switch (_data.recommendationStatus?.toUpperCase()) {
      'READY' => AppColors.ok,
      'WAIT' => Colors.deepOrange,
      _ => Colors.black54,
    };

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              AppColors.lavender,
              AppColors.bg,
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                // ------------------------------------------------------------
                // HEADER
                // ------------------------------------------------------------

                Row(
                  children: [
                    const NeuroLogo(size: 40),
                    const SizedBox(width: 10),
                    const Text(
                      'NeuroCalm',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primary,
                      ),
                    ),
                    const Spacer(),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.circle,
                                size: 10,
                                color: connected ? AppColors.ok : Colors.grey,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                connected ? 'Connected' : 'Disconnected',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 2),
                        TextButton.icon(
                          onPressed: () => showSettingsSheet(context),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            foregroundColor: AppColors.primary,
                          ),
                          icon: const Icon(
                            Icons.settings,
                            size: 15,
                          ),
                          label: const Text(
                            'Settings',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),

                const SizedBox(height: 18),

                const Text(
                  'Welcome to NeuroCalm',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: AppColors.deep,
                  ),
                ),

                const Text(
                  'Relax • Monitor • Feel Better',
                  style: TextStyle(color: AppColors.deep),
                ),

                const SizedBox(height: 18),

                // ------------------------------------------------------------
                // DASHBOARD ACTION CARDS
                // ------------------------------------------------------------

                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.5,
                  children: [
                    ActionCard(
                      icon: Icons.bluetooth,
                      label: 'Connection',
                      color: AppColors.lightBlue,
                      onTap: () => showConnectionSheet(context),
                    ),
                    ActionCard(
                      icon: Icons.monitor_heart,
                      label: 'PPG Check',
                      color: AppColors.lavender,
                      onTap: () => showPpgCheckSheet(context),
                    ),
                    ActionCard(
                      icon: Icons.spa,
                      label: 'Massage',
                      color: AppColors.lavender,
                      onTap: () => showMassageSheet(
                        context,
                        latest: _data,
                      ),
                    ),
                    ActionCard(
                      icon: Icons.history,
                      label: 'History',
                      color: AppColors.lightBlue,
                      onTap: () => showHistorySheet(
                        context,
                        _replay,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 18),

                // ------------------------------------------------------------
                // MONITORING PANEL
                // ------------------------------------------------------------

                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.monitor_heart,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Monitoring',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          if (_massage.active) ...[
                            if (_massage.state == RunState.running)
                              IconButton.filledTonal(
                                tooltip: 'Pause massage',
                                visualDensity: VisualDensity.compact,
                                onPressed: _massage.pause,
                                icon: const Icon(Icons.pause),
                              ),
                            if (_massage.state == RunState.paused)
                              IconButton.filledTonal(
                                tooltip: 'Resume massage',
                                visualDensity: VisualDensity.compact,
                                onPressed: _massage.resume,
                                icon: const Icon(Icons.play_arrow),
                              ),
                            IconButton.filledTonal(
                              tooltip: 'Stop massage',
                              visualDensity: VisualDensity.compact,
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.red.shade50,
                                foregroundColor: Colors.red,
                              ),
                              onPressed: () => _massage.stop(),
                              icon: const Icon(Icons.stop),
                            ),
                          ],
                        ],
                      ),

                      const SizedBox(height: 6),

                      Text(
                        _monitoringStatus,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.deepPurple,
                          fontWeight: FontWeight.w600,
                        ),
                      ),

                      const SizedBox(height: 5),

                      Text(
                        'Signal quality: '
                        '${_data.quality.toUpperCase()}',
                        style: TextStyle(
                          fontSize: 12,
                          color: qualityColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),

                      if (_data.heartRate != null)
                        Text(
                          'HR: ${_data.heartRate} bpm'
                          '${_data.heartRateEstimated == true ? ' (estimated)' : ''}',
                          style: const TextStyle(fontSize: 12),
                        ),

                      if (_data.motorInterferenceSuspected)
                        Text(
                          'Motor interference suspected'
                          '${_data.motorInterferenceNote != null ? ': ${_data.motorInterferenceNote}' : ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.deepOrange,
                          ),
                        ),

                      if (_data.recommendationStatus != null ||
                          _data.recommendationMessage != null)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(top: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: recommendationColor.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color:
                                  recommendationColor.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    _data.recommendationStatus?.toUpperCase() ==
                                            'READY'
                                        ? Icons.check_circle
                                        : Icons.warning_amber_rounded,
                                    color: recommendationColor,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Massage Recommendation: '
                                      '${_data.recommendationStatus?.toUpperCase() ?? 'PENDING'}',
                                      style: TextStyle(
                                        color: recommendationColor,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (_data.recommendationMessage != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  _data.recommendationMessage!,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ],
                              if (_data.recommendedIntensity != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Suggested intensity: '
                                  '${_data.recommendedIntensity!.toUpperCase()}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                              if (_data.recommendationReason != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  'Reason: ${_data.recommendationReason}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.black54,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),

                      if (_data.motorStates.isNotEmpty)
                        Text(
                          _data.motorStates.join('  •  '),
                          style: const TextStyle(fontSize: 11),
                        ),

                      if (_data.dataNote != null)
                        Text(
                          _data.dataNote!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.black54,
                          ),
                        ),

                      const SizedBox(height: 10),

                      // ------------------------------------------------------
                      // RAW IR GRAPH
                      // ------------------------------------------------------

                      MonitoringGraph(
                        title: 'Raw IR PPG Signal',
                        values: _data.ppg,
                        color: AppColors.primary,
                      ),

                      const SizedBox(height: 12),

                      // ------------------------------------------------------
                      // RAW RED GRAPH
                      // ------------------------------------------------------

                      MonitoringGraph(
                        title: 'Raw RED PPG Signal',
                        values: _data.bvp,
                        color: const Color(0xFF3B8EEA),
                      ),

                      const SizedBox(height: 8),

                      Text(
                        'IR samples: ${_data.ppg.length}  •  '
                        'RED samples: ${_data.bvp.length}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),

                      if (_ppgWindowActive)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Current PPG window: '
                            '$_windowSampleCount samples',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.ok,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // HISTORY REPLAY
  // ---------------------------------------------------------------------------

  void _replay(MassageSession session) {
    // Loads previous settings only.
    // Never starts motors automatically.
    MassageService.instance.applySession(session);

    showMassageSheet(
      context,
      latest: _data,
    );
  }
}
