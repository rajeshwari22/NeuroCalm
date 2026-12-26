import 'dart:async';

import 'package:flutter/material.dart';

import '../models/device_model.dart';
import '../models/massage_model.dart';
import '../models/ppg_sample.dart';
import '../models/session_model.dart';
import '../screens/login_screen.dart';
import '../services/auth_service.dart';
import '../services/backend_service.dart';
import '../services/bluetooth_service.dart';
import '../services/massage_service.dart';
import '../services/ppg_recommendation_engine.dart';
import '../utils/app_theme.dart';

Future<void> _showSheet(
  BuildContext context,
  Widget child, {
  bool dark = false,
}) =>
    showModalBottomSheet(
      context: context,
      isScrollControlled: false,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: BoxDecoration(
          color: dark ? null : Colors.white,
          gradient: dark
              ? const LinearGradient(
                  colors: [Color(0xFF6A5AE0), Color(0xFF4B3FC9)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : null,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(26),
          ),
        ),
        padding: EdgeInsets.fromLTRB(
          18,
          16,
          18,
          18 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(child: child),
      ),
    );

class _Header extends StatelessWidget {
  final IconData icon;
  final String title;

  const _Header(this.icon, this.title);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          children: [
            Icon(icon, color: AppColors.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.deep,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
      );
}

// ---------------------------------------------------------------- Connection

void showConnectionSheet(BuildContext context) {
  final bt = BluetoothService.instance;

  if (bt.devices.isEmpty && !bt.scanning) {
    bt.scan();
  }

  _showSheet(
    context,
    ListenableBuilder(
      listenable: bt,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Header(Icons.bluetooth, 'Connect to Device'),
          Text(
            bt.isConnected
                ? 'Connected: ${bt.connected!.name}'
                : 'Status: Not connected',
            style: TextStyle(
              color: bt.isConnected ? AppColors.ok : Colors.black54,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Nearby devices discovered through Bluetooth LE.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 12),
          const Text(
            'Devices in Range:',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (bt.scanning)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (!bt.scanning && bt.devices.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('No Bluetooth devices found. Try scanning again.'),
            ),
          if (!bt.scanning)
            for (final d in bt.devices) _DeviceTile(d, bt),
          if (bt.lastError != null) ...[
            const SizedBox(height: 8),
            Text(
              bt.lastError!,
              style: const TextStyle(
                color: AppColors.danger,
                fontSize: 12,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: bt.scanning ? null : bt.scan,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Scan for Devices'),
                ),
              ),
              if (bt.isConnected) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                    ),
                    onPressed: () async {
                      await MassageService.instance.stop(
                        reason: 'Device disconnected - session stopped.',
                      );
                      await bt.disconnect();
                    },
                    icon: const Icon(Icons.link_off),
                    label: const Text('Disconnect'),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    ),
  );
}

class _DeviceTile extends StatelessWidget {
  final NeuroDevice d;
  final BluetoothService bt;

  const _DeviceTile(this.d, this.bt);

  @override
  Widget build(BuildContext context) {
    final isThis = bt.connected?.id == d.id;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.headset, color: AppColors.deep),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              d.name,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          Row(
            children: [
              for (var i = 1; i <= 4; i++)
                Container(
                  width: 4,
                  height: 5.0 + i * 4,
                  margin: const EdgeInsets.only(left: 2),
                  color: i <= d.bars ? AppColors.ok : Colors.grey.shade300,
                ),
            ],
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: isThis ? null : () => bt.connect(d),
            style: FilledButton.styleFrom(
              minimumSize: const Size(84, 38),
            ),
            child: Text(isThis ? 'Connected' : 'Connect'),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------- Massage

void showMassageSheet(
  BuildContext context, {
  SensorSnapshot? latest,
}) {
  final m = MassageService.instance;

  _showSheet(
    context,
    ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        if (m.active) {
          return const _SessionStartedView();
        }

        return _SetupView(m);
      },
    ),
  );
}

class _SessionStartedView extends StatelessWidget {
  const _SessionStartedView();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _Header(Icons.check_circle, 'Massage Started'),
        const Text(
          'Your session is running. You can control it from the Monitoring section on the home screen.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Go to Monitoring'),
          ),
        ),
      ],
    );
  }
}

class _SetupView extends StatefulWidget {
  final MassageService m;

  const _SetupView(this.m);

  @override
  State<_SetupView> createState() => _SetupViewState();
}

class _SetupViewState extends State<_SetupView> {
  bool intensitySending = false;
  String? intensityStatus;

  Future<void> _selectIntensity(Intensity intensity) async {
    final bt = BluetoothService.instance;

    if (!bt.isConnected) {
      setState(() {
        intensityStatus = 'Connect NeuroCalm-C3 before selecting an intensity.';
      });
      return;
    }

    if (intensitySending) return;

    setState(() {
      intensitySending = true;
      intensityStatus = null;
    });

    try {
      final commandSent = await widget.m.setIntensity(intensity);

      if (!mounted) return;

      if (commandSent) {
        setState(() {
          intensityStatus = '${intensity.label} selection sent to ESP32.';
        });
      } else {
        setState(() {
          intensityStatus = BluetoothService.instance.lastError ??
              'Could not send intensity command. Check Bluetooth connection.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        intensityStatus = 'Intensity command failed: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          intensitySending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m;

    final durations = {
      1,
      2,
      5,
      10,
      15,
      20,
      MassageService.maxMinutes,
      m.minutes,
    }.toList()
      ..sort();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Header(Icons.spa, 'Massage Modes'),
        Row(
          children: [
            for (final i in Intensity.values)
              Expanded(
                child: IntensityCard(
                  intensity: i,
                  selected: m.intensity == i,
                  onTap: intensitySending ? () {} : () => _selectIntensity(i),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          m.intensity.description,
          style: const TextStyle(
            fontSize: 12,
            color: Colors.black54,
          ),
        ),
        if (intensitySending || intensityStatus != null) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (intensitySending) ...[
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  intensitySending
                      ? 'Sending intensity command...'
                      : intensityStatus!,
                  style: TextStyle(
                    fontSize: 12,
                    color: intensityStatus != null &&
                            intensityStatus!.contains('Could not')
                        ? AppColors.danger
                        : AppColors.deep,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        const Text(
          'Massage Pattern',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        _drop<MassagePattern>(
          m.pattern,
          MassagePattern.values,
          (p) => p.label,
          m.setPattern,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Motor Zone',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  _drop<MotorZone>(
                    m.zone,
                    MotorZone.values,
                    (z) => z.label,
                    m.setZone,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Duration',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  _drop<int>(
                    m.minutes,
                    durations,
                    (d) => '$d min',
                    m.setMinutes,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Temple Zone = 2 motors together. Rear Zone = 1 independent motor.',
          style: TextStyle(
            fontSize: 11,
            color: Colors.black54,
          ),
        ),
        const SizedBox(height: 14),
        if (m.message != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              m.message!,
              style: const TextStyle(color: AppColors.danger),
            ),
          ),
        SizedBox(
          width: double.infinity,
          child: ListenableBuilder(
            listenable: m,
            builder: (context, _) => FilledButton.icon(
              onPressed: (m.active || m.busy)
                  ? null
                  : () async {
                      await m.start();
                    },
              icon: const Icon(Icons.play_arrow),
              label: Text(
                m.busy
                    ? 'Please wait...'
                    : (m.active ? 'Session active' : 'Start Massage'),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Choose a comfortable massage intensity and duration. Stop the session if you feel discomfort. Sensor readings are for wellness monitoring and are not a medical diagnosis.',
          style: TextStyle(fontSize: 11, color: Colors.black54),
        ),
        const SizedBox(height: 14),
      ],
    );
  }

  Widget _drop<T>(
    T value,
    List<T> items,
    String Function(T) label,
    void Function(T) onChanged,
  ) =>
      DropdownButtonFormField<T>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
          filled: true,
          fillColor: AppColors.bg,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
        items: [
          for (final i in items)
            DropdownMenuItem(
              value: i,
              child: Text(
                label(i),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (v) => v == null ? null : onChanged(v),
      );
}

class IntensityCard extends StatelessWidget {
  final Intensity intensity;
  final bool selected;
  final VoidCallback onTap;

  const IntensityCard({
    super.key,
    required this.intensity,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final icon = switch (intensity) {
      Intensity.light => Icons.eco,
      Intensity.medium => Icons.spa,
      Intensity.heavy => Icons.fitness_center,
    };

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: selected ? AppColors.lavender : AppColors.bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppColors.primary : Colors.transparent,
            width: 2,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: AppColors.primary, size: 28),
            const SizedBox(height: 4),
            Text(
              intensity.label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Text(
              '(${intensity.defaultMinutes} min)',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------- History

void showHistorySheet(
  BuildContext context,
  void Function(MassageSession) onReplay,
) {
  String fmt(DateTime t) {
    const mon = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];

    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;

    return '${mon[t.month - 1]} ${t.day}, ${t.year} • $h:${t.minute.toString().padLeft(2, '0')} ${t.hour >= 12 ? 'PM' : 'AM'}';
  }

  _showSheet(
    context,
    FutureBuilder<List<MassageSession>>(
      future: BackendService.instance.fetchHistory(
        token: AuthService.instance.token!,
      ),
      builder: (context, snap) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Header(Icons.history, 'Session History'),
          const Text(
            'Your completed massage sessions saved to your account.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 8),
          if (!snap.hasData) const Center(child: CircularProgressIndicator()),
          if (snap.hasError)
            Text(
              'Unable to load session history: ${snap.error}',
              style: const TextStyle(color: AppColors.danger),
            ),
          if (snap.hasData && snap.data!.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: Text('No completed sessions yet.')),
            ),
          for (final s in snap.data ?? const <MassageSession>[])
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${s.id} • ${fmt(s.time)}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          '${s.intensity.label} • ${s.pattern.label} • ${s.zone.label} • ${s.minutes} min',
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          s.avgHr == null
                              ? 'Heart rate: not available'
                              : 'Avg HR ${s.avgHr} • Peak HR ${s.peakHr ?? '-'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(72, 38),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                      onReplay(s);
                    },
                    child: const Text('Replay'),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------- PPG Check

void showPpgCheckSheet(BuildContext context) {
  _showSheet(
    context,
    const _PpgCheckView(),
  );
}

class _PpgCheckView extends StatefulWidget {
  const _PpgCheckView();

  @override
  State<_PpgCheckView> createState() => _PpgCheckViewState();
}

class _PpgCheckViewState extends State<_PpgCheckView> {
  static const Duration captureDuration = Duration(seconds: 8);

  final BluetoothService _bt = BluetoothService.instance;

  StreamSubscription<PpgSample>? _ppgSubscription;
  StreamSubscription<String>? _eventSubscription;

  Timer? _progressTimer;

  PpgSample? _latestSample;
  final List<PpgSample> _capturedSamples = [];

  int _sampleCount = 0;

  bool _applyingRecommendation = false;
  bool _recommendationApplied = false;
  PpgRecommendation? _recommendation;
  String? _recommendationUnavailableReason;

  bool _starting = false;
  bool _capturing = false;
  bool _captureComplete = false;
  bool _stopRequested = false;

  double _progress = 0;

  String _status = 'Ready to capture PPG readings.';
  String? _error;

  DateTime? _captureStartedAt;

  @override
  void initState() {
    super.initState();

    // Listen to actual MAX30100 samples from the ESP32.
    _ppgSubscription = _bt.ppgStream.listen(
      _handlePpgSample,
      onError: (error) {
        if (!mounted) return;

        setState(() {
          _error = 'PPG stream error: $error';
        });
      },
    );

    // Listen for capture lifecycle events from the ESP32.
    _eventSubscription = _bt.deviceEventStream.listen(
      _handleDeviceEvent,
    );
  }

  void _handlePpgSample(PpgSample sample) {
    if (!mounted || !_capturing) return;

    setState(() {
      _latestSample = sample;
      _capturedSamples.add(sample);
      _sampleCount++;
    });
  }

  void _handleDeviceEvent(String event) {
    if (!mounted) return;

    if (event == 'PPG_CAPTURE_STARTED') {
      _beginCaptureProgress();
    } else if (event == 'PPG_CAPTURE_DONE') {
      _completeCapture();
    } else if (event.startsWith('PPG_SENSOR_ERROR')) {
      _progressTimer?.cancel();

      setState(() {
        _capturing = false;
        _starting = false;
        _stopRequested = false;
        _error = event;
        _status = 'Sensor reported an error.';
      });
    }
  }

  void _beginCaptureProgress() {
    if (!mounted) return;

    _progressTimer?.cancel();

    setState(() {
      _starting = false;
      _capturing = true;
      _captureComplete = false;
      _stopRequested = false;
      _captureStartedAt = DateTime.now();
      _progress = 0;
      _status = 'Capturing raw MAX30100 readings...';
      _error = null;
    });

    _progressTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (timer) {
        if (!mounted || !_capturing) {
          timer.cancel();
          return;
        }

        final startedAt = _captureStartedAt;
        if (startedAt == null) return;

        final elapsed = DateTime.now().difference(startedAt);
        final progress =
            elapsed.inMilliseconds / captureDuration.inMilliseconds;

        setState(() {
          _progress = progress.clamp(0.0, 1.0);
        });

        // Automatically stop the sensor capture after 8 seconds.
        if (elapsed >= captureDuration && !_stopRequested) {
          unawaited(_stopCapture());
        }
      },
    );
  }

  Future<void> _stopCapture() async {
    if (!mounted || !_capturing || _stopRequested) return;

    setState(() {
      _stopRequested = true;
      _status = '8 seconds completed. Stopping PPG capture...';
      _progress = 1;
    });

    _progressTimer?.cancel();

    try {
      final success = await _bt.stopPpgCapture();

      if (!mounted) return;

      if (!success && _capturing) {
        setState(() {
          _capturing = false;
          _stopRequested = false;
          _error = _bt.lastError ??
              'ESP32 did not confirm that PPG capture stopped.';
          _status = 'Could not confirm capture completion.';
        });
      }
      // On success, PPG_CAPTURE_DONE calls _completeCapture().
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _capturing = false;
        _stopRequested = false;
        _error = 'Could not stop PPG capture: $e';
        _status = 'Capture stop failed.';
      });
    }
  }

  void _completeCapture() {
    if (!mounted) return;

    _progressTimer?.cancel();
    final result = PpgRecommendationEngine.generate(_capturedSamples);

    setState(() {
      _capturing = false;
      _starting = false;
      _captureComplete = true;
      _stopRequested = false;
      _progress = 1;
      _recommendation = result;
      _recommendationUnavailableReason = result == null
          ? PpgRecommendationEngine.unavailableReason(_capturedSamples)
          : null;
      _status = 'PPG capture completed.';
    });
  }

  bool get _hasUsableCapture => _recommendation != null;

  Future<void> _applyRecommendation() async {
    if (!_hasUsableCapture || _applyingRecommendation) return;

    final massage = MassageService.instance;

    if (!_bt.isConnected) {
      setState(() {
        _error = 'Reconnect NeuroCalm-C3 before applying the recommendation.';
      });
      return;
    }

    if (massage.active || massage.busy) {
      setState(() {
        _error = 'Stop the current session before applying new settings.';
      });
      return;
    }

    final recommendation = _recommendation;
    if (recommendation == null) return;

    setState(() {
      _applyingRecommendation = true;
      _error = null;
    });

    try {
      // Send the calculated intensity to the ESP32 first.
      final intensityApplied =
          await massage.setIntensity(recommendation.intensity);

      if (!mounted) return;

      if (!intensityApplied) {
        setState(() {
          _error = BluetoothService.instance.lastError ??
              'Could not apply the recommended intensity. Check Bluetooth.';
        });
        return;
      }

      // Apply the calculated settings without starting the motors.
      massage.setPattern(recommendation.pattern);
      massage.setZone(MotorZone.both);
      massage.setMinutes(recommendation.durationMinutes);

      setState(() {
        _recommendationApplied = true;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = 'Could not apply recommendation: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _applyingRecommendation = false;
        });
      }
    }
  }

  Future<void> _startCapture() async {
    if (!_bt.isConnected) {
      setState(() {
        _error = 'Connect NeuroCalm-C3 before starting PPG capture.';
      });
      return;
    }

    if (_starting || _capturing) return;

    setState(() {
      _starting = true;
      _captureComplete = false;
      _sampleCount = 0;
      _latestSample = null;
      _capturedSamples.clear();
      _recommendation = null;
      _recommendationUnavailableReason = null;
      _recommendationApplied = false;
      _progress = 0;
      _error = null;
      _status = 'Starting MAX30100 capture...';
      _stopRequested = false;
    });

    try {
      final success = await _bt.startPpgCapture();

      if (!mounted) return;

      if (!success) {
        setState(() {
          _starting = false;
          _capturing = false;
          _status = 'Could not start PPG capture.';
          _error = _bt.lastError ??
              'The ESP32 did not acknowledge the capture command.';
        });
      } else if (!_capturing) {
        // Fallback if the acknowledgement was received but the
        // separate device event was not delivered to this view.
        _beginCaptureProgress();
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _starting = false;
        _capturing = false;
        _status = 'Capture could not start.';
        _error = e.toString();
      });
    }
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _ppgSubscription?.cancel();
    _eventSubscription?.cancel();

    super.dispose();
  }

  Widget _recommendationRow(
    IconData icon,
    String label,
    String value,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            icon,
            size: 19,
            color: AppColors.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                color: Colors.black54,
              ),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.deep,
            ),
          ),
        ],
      ),
    );
  }

  Widget _readingCard({
    required String label,
    required String value,
    required IconData icon,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.bg,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon,
              color: AppColors.primary,
              size: 21,
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: Colors.black54,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: AppColors.deep,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = _bt.isConnected;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Header(
          Icons.monitor_heart,
          'PPG Check',
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.bg,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.bluetooth,
                    color: connected ? AppColors.ok : Colors.grey,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      connected
                          ? 'NeuroCalm-C3 connected'
                          : 'NeuroCalm-C3 disconnected',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    connected ? Icons.check_circle : Icons.cancel,
                    color: connected ? AppColors.ok : AppColors.danger,
                    size: 18,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Row(
                children: [
                  Icon(
                    Icons.sensors,
                    color: AppColors.primary,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'MAX30100 optical PPG sensor',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Live Sensor Readings',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _readingCard(
              label: 'Infrared (IR)',
              value: _latestSample?.ir.toString() ?? '--',
              icon: Icons.light_mode,
            ),
            const SizedBox(width: 10),
            _readingCard(
              label: 'Red',
              value: _latestSample?.red.toString() ?? '--',
              icon: Icons.circle,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.bg,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Capture Progress',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '${(_progress * 100).round()}%',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: _progress,
                minHeight: 8,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: Colors.grey.shade300,
                color: AppColors.primary,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(
                    Icons.data_usage,
                    size: 18,
                    color: AppColors.deep,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Samples received: $_sampleCount',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _status,
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.black54,
                ),
              ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.danger.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _error!,
              style: const TextStyle(
                color: AppColors.danger,
                fontSize: 12,
              ),
            ),
          ),
        ],
        if (_captureComplete) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.ok.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.check_circle,
                  color: AppColors.ok,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Capture completed. $_sampleCount raw samples received.',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_captureComplete) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.lavender.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.3),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.recommend,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Suggested Massage Settings',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: AppColors.deep,
                        ),
                      ),
                    ),
                    if (_hasUsableCapture)
                      const Icon(
                        Icons.check_circle,
                        color: AppColors.ok,
                        size: 20,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (!_hasUsableCapture) ...[
                  Text(
                    _recommendationUnavailableReason ??
                        'The captured readings are outside the configured prototype range. '
                        'Adjust the sensor and capture again.',
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ] else ...[
                  const Text(
                    'Suggested settings calculated from the average captured IR and RED readings:',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _recommendationRow(
                    Icons.analytics_outlined,
                    'Average IR',
                    _recommendation!.averageIr.toStringAsFixed(0),
                  ),
                  _recommendationRow(
                    Icons.analytics_outlined,
                    'Average RED',
                    _recommendation!.averageRed.toStringAsFixed(0),
                  ),
                  _recommendationRow(
                    Icons.calculate_outlined,
                    'Combined average',
                    _recommendation!.combinedAverage.toStringAsFixed(0),
                  ),
                  _recommendationRow(
                    Icons.eco,
                    'Intensity',
                    _recommendation!.intensity.label,
                  ),
                  _recommendationRow(
                    Icons.waves,
                    'Pattern',
                    _recommendation!.pattern.label,
                  ),
                  _recommendationRow(
                    Icons.timer,
                    'Duration',
                    '${_recommendation!.durationMinutes} minutes',
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed:
                          _applyingRecommendation ? null : _applyRecommendation,
                      icon: _applyingRecommendation
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              _recommendationApplied ? Icons.check : Icons.tune,
                            ),
                      label: Text(
                        _applyingRecommendation
                            ? 'Applying Settings...'
                            : _recommendationApplied
                                ? 'Recommendation Applied'
                                : 'Apply Recommendation',
                      ),
                    ),
                  ),
                  if (_recommendationApplied) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Massage Modes have been updated. Review the settings '
                      'and press Start Massage when ready.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.ok,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 10),
                const Text(
                  'Experimental prototype rule using your observed raw sensor ranges. '
                  'It is not a validated stress measurement or medical recommendation. '
                  'Movement, sensor fit and contact can change these readings.',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.4,
                    color: Colors.black54,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                (!connected || _starting || _capturing) ? null : _startCapture,
            icon: _starting || _capturing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    _captureComplete ? Icons.refresh : Icons.sensors,
                  ),
            label: Text(
              _starting
                  ? 'Starting Capture...'
                  : _capturing
                      ? (_stopRequested
                          ? 'Stopping Capture...'
                          : 'Capturing PPG...')
                      : _captureComplete
                          ? 'Capture Again'
                          : 'Start 8-Second PPG Capture',
            ),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Keep the PPG sensor gently and steadily in contact with your temple during capture. '
          'Readings are raw optical values for wellness monitoring, not a medical assessment.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            height: 1.4,
            color: Colors.black54,
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ Settings

void showSettingsSheet(BuildContext context) {
  final nav = Navigator.of(context);

  void dialog(String title, Widget body) => showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(title),
          content: body,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );

  Widget tile(
    IconData i,
    String t,
    VoidCallback f,
  ) =>
      ListTile(
        leading: Icon(i, color: AppColors.deep),
        title: Text(
          t,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: f,
      );

  _showSheet(
    context,
    Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _Header(Icons.settings, 'Settings'),
        tile(
          Icons.person,
          'Profile',
          () async {
            final auth = AuthService.instance;

            if (auth.userId == null || auth.token == null) {
              dialog(
                'Profile',
                const Text('Please log in again to view your profile.'),
              );
              return;
            }

            try {
              final p = await BackendService.instance.fetchProfile(
                userId: auth.userId!,
                token: auth.token!,
              );

              dialog(
                'Profile',
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final e in p.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Text('${e.key}: ${e.value}'),
                      ),
                  ],
                ),
              );
            } catch (e) {
              dialog('Profile', Text('Unable to load profile.\n$e'));
            }
          },
        ),
        tile(
          Icons.notifications,
          'Notifications',
          () => dialog('Notifications', const _NotifySwitch()),
        ),
        tile(
          Icons.help,
          'Help & Support',
          () => dialog(
            'Help & Support',
            const Text(
              '1. Connect NeuroCalm-C3 using the Connection option.\n'
              '2. Wear the device comfortably and ensure the PPG sensor is in gentle contact with your temple.\n'
              '3. Check the PPG readings, choose your massage settings, and start a session.\n'
              '4. Stop the session whenever you feel discomfort.',
            ),
          ),
        ),
        tile(
          Icons.info,
          'About NeuroCalm',
          () => dialog(
            'About NeuroCalm',
            const Text(
              'NeuroCalm v1.0.0\n'
              'An intelligent wearable head-massage and physiological monitoring system.',
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.lavender,
              foregroundColor: AppColors.danger,
            ),
            onPressed: () async {
              await MassageService.instance.stop(
                reason: 'Logged out - session stopped.',
              );

              await AuthService.instance.logout();

              nav.pop();

              nav.pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => const LoginScreen(),
                ),
                (_) => false,
              );
            },
            icon: const Icon(Icons.logout),
            label: const Text('Logout'),
          ),
        ),
      ],
    ),
  );
}

class _NotifySwitch extends StatefulWidget {
  const _NotifySwitch();

  @override
  State<_NotifySwitch> createState() => _NotifySwitchState();
}

class _NotifySwitchState extends State<_NotifySwitch> {
  bool on = true;

  @override
  Widget build(BuildContext context) => SwitchListTile(
        title: const Text('Session reminders'),
        subtitle: const Text('Turn session reminders on or off.'),
        value: on,
        onChanged: (v) => setState(() => on = v),
      );
}
