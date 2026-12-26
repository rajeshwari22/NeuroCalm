import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/massage_model.dart';
import '../models/session_model.dart';
import 'auth_service.dart';
import 'backend_service.dart';
import 'bluetooth_service.dart';

enum RunState { idle, running, paused }

class MassageService extends ChangeNotifier {
  MassageService._() {
    _bt.addListener(_onBluetooth);
  }

  static final instance = MassageService._();
  static const maxMinutes = 30;

  final BluetoothService _bt = BluetoothService.instance;
  final BackendService _backend = BackendService.instance;

  Intensity intensity = Intensity.medium;
  MassagePattern pattern = MassagePattern.sequentialWave;
  MotorZone zone = MotorZone.both;
  int minutes = Intensity.medium.defaultMinutes;

  RunState state = RunState.idle;
  int remaining = 0;
  int total = 0;
  String? message;

  Timer? _timer;
  int? _backendSessionId;
  bool _starting = false;
  bool _stopping = false;
  bool _commandInProgress = false;

  bool get active => state != RunState.idle || _starting;
  int? get activeSessionId => _backendSessionId;
  bool get busy => _starting || _stopping || _commandInProgress;
  double get progress => total == 0 ? 0 : 1 - remaining / total;

  Future<bool> setIntensity(Intensity value) async {
    if (active || busy || !_bt.isConnected) return false;
    final sent = await _bt.setIntensity(value.name);
    if (!sent) return false;
    intensity = value;
    minutes = value.defaultMinutes;
    notifyListeners();
    return true;
  }

  void setPattern(MassagePattern value) {
    if (active) return;
    pattern = value;
    notifyListeners();
  }

  void setZone(MotorZone value) {
    if (active) return;
    zone = value;
    notifyListeners();
  }

  void setMinutes(int value) {
    if (active) return;
    minutes = value.clamp(1, maxMinutes);
    notifyListeners();
  }

  void applySession(MassageSession session) {
    if (active) return;
    intensity = session.intensity;
    pattern = session.pattern;
    zone = session.zone;
    minutes = session.minutes.clamp(1, maxMinutes);
    notifyListeners();
  }

  Future<void> start() async {
    if (active || busy) return;
    if (!_bt.isConnected) {
      message = 'Connect NeuroCalm-C3 before starting.';
      notifyListeners();
      return;
    }

    final token = AuthService.instance.token;
    if (token == null || token.isEmpty) {
      message = 'Please log in again before starting a session.';
      notifyListeners();
      return;
    }

    _starting = true;
    message = null;
    notifyListeners();

    int? sessionId;
    try {
      sessionId = await _backend.startSession(
        token: token,
        intensity: intensity,
        rhythm: pattern.name,
        zone: zone.name.toUpperCase(),
      );
      _backendSessionId = sessionId;

      final acknowledged = await _bt.sendCommandAndWait(
        'START;${intensity.name};${pattern.name};${zone.name};${minutes * 60}',
        expectedResponse: 'SESSION_STARTED',
        timeout: const Duration(seconds: 8),
      );

      if (!acknowledged) {
        await _closeBackendSession(
          token,
          sessionId,
          0,
          'ESP32 did not acknowledge session start.',
        );
        _backendSessionId = null;
        message = _bt.lastError ?? 'ESP32 did not start the session.';
        return;
      }

      total = remaining = minutes * 60;
      state = RunState.running;
      _startTimer();
      message = 'Session started.';
    } catch (error) {
      if (sessionId != null) {
        try {
          await _closeBackendSession(
            token,
            sessionId,
            0,
            'Session start failed: $error',
          );
        } catch (_) {}
      }
      _backendSessionId = null;
      state = RunState.idle;
      message = 'Could not start session: $error';
    } finally {
      _starting = false;
      notifyListeners();
    }
  }

  Future<void> pause() async {
    if (state != RunState.running || busy) return;
    _commandInProgress = true;
    notifyListeners();
    try {
      final ok = await _bt.sendCommandAndWait(
        'PAUSE',
        expectedResponse: 'SESSION_PAUSED',
      );
      if (!ok) {
        message = _bt.lastError ?? 'Pause was not confirmed by the ESP32.';
        return;
      }
      state = RunState.paused;
      message = 'Session paused.';
    } finally {
      _commandInProgress = false;
      notifyListeners();
    }
  }

  Future<void> resume() async {
    if (state != RunState.paused || busy) return;
    _commandInProgress = true;
    notifyListeners();
    try {
      final ok = await _bt.sendCommandAndWait(
        'RESUME',
        expectedResponse: 'SESSION_RESUMED',
      );
      if (!ok) {
        message = _bt.lastError ?? 'Resume was not confirmed by the ESP32.';
        return;
      }
      state = RunState.running;
      message = 'Session resumed.';
    } finally {
      _commandInProgress = false;
      notifyListeners();
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (state != RunState.running) return;
      if (remaining > 0) remaining--;
      if (remaining <= 0) {
        unawaited(stop(reason: 'Session completed.'));
      } else {
        notifyListeners();
      }
    });
  }

  Future<void> stop({String? reason}) async {
    if ((!active && !_starting) || _stopping) return;
    _stopping = true;
    _timer?.cancel();
    _timer = null;

    final elapsed = (total - remaining).clamp(0, total);
    final sessionId = _backendSessionId;
    final token = AuthService.instance.token;
    final wasConnected = _bt.isConnected;

    // Stop the local UI timer immediately. The ESP32 has its own disconnect
    // and maximum-runtime safety controls.
    state = RunState.idle;
    _backendSessionId = null;
    message = reason ?? 'Session stopped.';
    notifyListeners();

    try {
      var stopConfirmed = false;
      if (wasConnected) {
        stopConfirmed = await _bt.sendCommandAndWait(
          'STOP',
          expectedResponse: 'SESSION_STOPPED',
          timeout: const Duration(seconds: 4),
        );
      }

      if (sessionId != null && token != null && token.isNotEmpty) {
        await _closeBackendSession(
          token,
          sessionId,
          elapsed,
          reason ?? (stopConfirmed ? null : 'ESP32 stop acknowledgement unavailable.'),
        );
      }

      if (!stopConfirmed && wasConnected) {
        message = 'Session closed and saved; ESP32 stop acknowledgement was not received.';
      } else {
        message = reason ?? 'Session stopped and saved.';
      }
    } catch (error) {
      message = 'Session stopped locally, but backend saving failed: $error';
    } finally {
      _stopping = false;
      notifyListeners();
    }
  }

  Future<void> _closeBackendSession(
    String token,
    int sessionId,
    int durationSeconds,
    String? note,
  ) {
    return _backend.endSession(
      token: token,
      sessionId: sessionId,
      durationSeconds: durationSeconds,
      note: note,
    );
  }

  void _onBluetooth() {
    if (active && !_bt.isConnected && !_stopping) {
      unawaited(stop(reason: 'Device disconnected. Session closed locally.'));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _bt.removeListener(_onBluetooth);
    super.dispose();
  }
}
