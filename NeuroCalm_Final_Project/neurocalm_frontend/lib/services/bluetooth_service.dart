import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../models/device_model.dart';
import '../models/ppg_sample.dart';

/// Raw PPG sample received from the ESP32-C3 MAX30100 sensor.
/// IR and RED are raw sensor values, not blood-volume measurements.
class BluetoothService extends ChangeNotifier {
  BluetoothService._();

  static final instance = BluetoothService._();

  static final Guid serviceUuid = Guid(
    '4fafc201-1fb5-459e-8fcc-c5c9c331914b',
  );

  static final Guid characteristicUuid = Guid(
    'beb5483e-36e1-4688-b7f5-ea07361b26a8',
  );

  // ------------------------------------------------------------
  // DEVICE STATE
  // ------------------------------------------------------------

  List<NeuroDevice> devices = [];
  NeuroDevice? connected;

  bool scanning = false;
  String? lastError;
  String? lastResponse;

  BluetoothDevice? _bleDevice;
  BluetoothCharacteristic? _commandCharacteristic;

  StreamSubscription<List<ScanResult>>? _scanSubscription;
  StreamSubscription<BluetoothConnectionState>? _connectionSubscription;
  StreamSubscription<List<int>>? _notificationSubscription;

  final Map<String, BluetoothDevice> _discoveredDevices = {};

  bool _waitingForAcknowledgement = false;

  bool get isConnected => connected != null && _commandCharacteristic != null;

  bool get isDemoConnection => false;

  // ------------------------------------------------------------
  // STREAMS
  // ------------------------------------------------------------

  /// Normal ESP32 responses and command acknowledgements.
  final StreamController<String> _responseController =
      StreamController<String>.broadcast();

  /// Real MAX30100 PPG samples.
  final StreamController<PpgSample> _ppgController =
      StreamController<PpgSample>.broadcast();

  /// ESP32 events, including PPG capture and motor-cycle events.
  final StreamController<String> _deviceEventController =
      StreamController<String>.broadcast();

  Stream<String> get responseStream => _responseController.stream;

  Stream<PpgSample> get ppgStream => _ppgController.stream;

  Stream<String> get deviceEventStream => _deviceEventController.stream;

  /// Kept for compatibility with older frontend code.
  /// Use ppgStream for actual MAX30100 readings.
  Stream<List<double>> get sensorStream => const Stream.empty();

  // ------------------------------------------------------------
  // NOTIFICATION PARSING
  // ------------------------------------------------------------

  /// Processes notifications received from the ESP32.
  ///
  /// Firmware PPG format:
  /// PPG,<IR>,<RED>
  ///
  /// Optional timestamp format:
  /// PPG,<IR>,<RED>,<TIMESTAMP>
  void _handleNotification(List<int> value) {
    if (value.isEmpty) return;

    final message = utf8.decode(value, allowMalformed: true).trim();

    if (message.isEmpty) return;

    // Process newline-separated messages independently.
    final messages = message
        .split(RegExp(r'[\r\n]+'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty);

    for (final item in messages) {
      _processMessage(item);
    }
  }

  void _processMessage(String message) {
    // ----------------------------------------------------------
    // 1. REAL PPG DATA
    // ----------------------------------------------------------

    if (message.startsWith('PPG,')) {
      _processPpgMessage(message);
      return;
    }

    // ----------------------------------------------------------
    // 2. DEVICE EVENTS
    // ----------------------------------------------------------

    if (_isDeviceEvent(message)) {
      _deviceEventController.add(message);
    }

    // ----------------------------------------------------------
    // 3. NORMAL ESP32 RESPONSES / ACKNOWLEDGEMENTS
    // ----------------------------------------------------------

    lastResponse = message;

    _responseController.add(message);

    notifyListeners();
  }

  /// Parses a raw PPG notification.
  void _processPpgMessage(String message) {
    try {
      final parts = message.split(',');

      if (parts.length < 3) {
        debugPrint('Invalid PPG notification: $message');
        return;
      }

      final ir = int.tryParse(parts[1].trim());
      final red = int.tryParse(parts[2].trim());

      if (ir == null || red == null) {
        debugPrint('Invalid PPG values: $message');
        return;
      }

      final timestamp = parts.length >= 4
          ? int.tryParse(parts[3].trim()) ??
              DateTime.now().millisecondsSinceEpoch
          : DateTime.now().millisecondsSinceEpoch;

      final sample = PpgSample(
        ir: ir,
        red: red,
        timestamp: timestamp,
      );

      _ppgController.add(sample);

      // PPG packets are kept separate from command responses.
    } catch (e) {
      debugPrint('PPG parsing error: $e');
    }
  }

  /// Identifies events sent by the updated ESP32 firmware.
  bool _isDeviceEvent(String message) {
    const eventPrefixes = [
      'PPG_CAPTURE_STARTED',
      'PPG_CAPTURE_DONE',
      'PPG_WINDOW_START',
      'PPG_WINDOW_END',
      'PPG_SENSOR_ERROR',
      'SESSION_STARTED',
      'SESSION_PAUSED',
      'SESSION_RESUMED',
      'SESSION_STOPPED',
    ];

    return eventPrefixes.any((prefix) {
      return message == prefix ||
          message.startsWith('$prefix;') ||
          message.startsWith('$prefix:') ||
          message.startsWith('$prefix,');
    });
  }

  // ------------------------------------------------------------
  // BLE SCANNING
  // ------------------------------------------------------------

  /// Scans for nearby BLE devices.
  Future<void> scan() async {
    if (scanning) return;

    scanning = true;
    lastError = null;
    devices = [];
    _discoveredDevices.clear();

    notifyListeners();

    try {
      final adapterState = await FlutterBluePlus.adapterState.first;

      if (adapterState != BluetoothAdapterState.on) {
        throw Exception(
          'Please turn on Bluetooth on your phone.',
        );
      }

      await _scanSubscription?.cancel();

      _scanSubscription = FlutterBluePlus.onScanResults.listen(
        (results) {
          for (final result in results) {
            final device = result.device;

            final name = result.advertisementData.advName.isNotEmpty
                ? result.advertisementData.advName
                : device.platformName;

            if (name.isEmpty) continue;

            final id = device.remoteId.str;

            _discoveredDevices[id] = device;

            final index = devices.indexWhere(
              (d) => d.id == id,
            );

            final entry = NeuroDevice(
              id: id,
              name: name,
              rssi: result.rssi,
            );

            if (index == -1) {
              devices.add(entry);
            } else {
              devices[index] = entry;
            }
          }

          devices.sort(
            (a, b) => b.rssi.compareTo(a.rssi),
          );

          notifyListeners();
        },
        onError: (error) {
          lastError = 'BLE scan error: $error';
          notifyListeners();
        },
      );

      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 12),
      );

      await FlutterBluePlus.isScanning.where((value) => value == false).first;
    } catch (e) {
      lastError = e.toString();
    } finally {
      await _scanSubscription?.cancel();
      _scanSubscription = null;

      scanning = false;

      notifyListeners();
    }
  }

  // ------------------------------------------------------------
  // BLE CONNECTION
  // ------------------------------------------------------------

  /// Connects to a real BLE device and discovers
  /// the NeuroCalm ESP32-C3 service.
  Future<void> connect(NeuroDevice d) async {
    lastError = null;

    final device = _discoveredDevices[d.id];

    if (device == null) {
      lastError = 'Device not found. Please scan again.';
      notifyListeners();
      return;
    }

    try {
      await disconnect();

      _bleDevice = device;

      _connectionSubscription = device.connectionState.listen(
        (state) {
          if (state == BluetoothConnectionState.disconnected &&
              identical(_bleDevice, device)) {
            connected = null;
            _commandCharacteristic = null;

            lastResponse = 'DISCONNECTED';

            notifyListeners();
          }
        },
      );

      await device.connect(
        timeout: const Duration(seconds: 15),
      );

      final services = await device.discoverServices();

      BluetoothCharacteristic? commandCharacteristic;

      for (final service in services) {
        if (service.uuid == serviceUuid) {
          for (final characteristic in service.characteristics) {
            if (characteristic.uuid == characteristicUuid) {
              commandCharacteristic = characteristic;
              break;
            }
          }
        }
      }

      if (commandCharacteristic == null) {
        throw Exception(
          'NeuroCalm BLE service or characteristic not found.',
        );
      }

      if (!commandCharacteristic.properties.write) {
        throw Exception(
          'Command characteristic does not support writing.',
        );
      }

      if (!commandCharacteristic.properties.notify) {
        throw Exception(
          'NeuroCalm characteristic does not support notifications.',
        );
      }

      _commandCharacteristic = commandCharacteristic;

      // Register the listener before enabling notifications.
      await _notificationSubscription?.cancel();

      _notificationSubscription = commandCharacteristic.onValueReceived.listen(
        _handleNotification,
        onError: (error) {
          lastError = 'BLE notification error: $error';
          notifyListeners();
        },
      );

      await commandCharacteristic.setNotifyValue(true);

      device.cancelWhenDisconnected(
        _notificationSubscription!,
      );

      connected = d;
      lastResponse = 'CONNECTED';

      notifyListeners();
    } catch (e) {
      lastError = 'Connection failed: $e';

      try {
        await device.disconnect();
      } catch (_) {}

      connected = null;
      _commandCharacteristic = null;
      _bleDevice = null;

      await _notificationSubscription?.cancel();
      _notificationSubscription = null;

      await _connectionSubscription?.cancel();
      _connectionSubscription = null;

      notifyListeners();
    }
  }

  // ------------------------------------------------------------
  // DISCONNECT
  // ------------------------------------------------------------

  /// Disconnects from the physical ESP32-C3.
  Future<void> disconnect() async {
    final device = _bleDevice;

    await _notificationSubscription?.cancel();
    _notificationSubscription = null;

    await _connectionSubscription?.cancel();
    _connectionSubscription = null;

    _commandCharacteristic = null;
    _bleDevice = null;
    connected = null;

    if (device != null) {
      try {
        await device.disconnect();
      } catch (_) {}
    }

    lastResponse = 'DISCONNECTED';
    lastError = null;

    notifyListeners();
  }

  // ------------------------------------------------------------
  // COMMAND TRANSMISSION
  // ------------------------------------------------------------

  /// Writes a command to the ESP32-C3.
  ///
  /// A successful result means the BLE write succeeded.
  /// It does not confirm that the ESP32 accepted the command.
  Future<bool> sendCommand(String command) async {
    final characteristic = _commandCharacteristic;

    if (!isConnected || characteristic == null) {
      lastError = 'No NeuroCalm device is connected.';
      notifyListeners();
      return false;
    }

    if (_waitingForAcknowledgement) {
      lastError = 'Another command is waiting for an ESP32 response.';
      notifyListeners();
      return false;
    }

    try {
      await characteristic.write(
        utf8.encode(command),
        withoutResponse: false,
      );

      lastError = null;

      return true;
    } catch (e) {
      lastError = 'Command transmission failed: $e';
      notifyListeners();

      return false;
    }
  }

  // ------------------------------------------------------------
  // COMMAND + ACKNOWLEDGEMENT
  // ------------------------------------------------------------

  /// Sends a command and waits for its ESP32 acknowledgement.
  ///
  /// PPG notifications are excluded from responseStream.
  Future<bool> sendCommandAndWait(
    String command, {
    required String expectedResponse,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final characteristic = _commandCharacteristic;

    if (!isConnected || characteristic == null) {
      lastError = 'No NeuroCalm device is connected.';
      notifyListeners();
      return false;
    }

    if (_waitingForAcknowledgement) {
      lastError = 'Another command is already waiting for an acknowledgement.';
      notifyListeners();
      return false;
    }

    if (!characteristic.properties.notify) {
      lastError = 'ESP32 notifications are not available.';
      notifyListeners();
      return false;
    }

    _waitingForAcknowledgement = true;

    final completer = Completer<bool>();

    StreamSubscription<String>? acknowledgementSubscription;

    try {
      // Register listener BEFORE writing the command.
      acknowledgementSubscription = responseStream.listen(
        (response) {
          final normalized = response.trim();

          if (normalized == expectedResponse ||
              normalized.startsWith('$expectedResponse;')) {
            if (!completer.isCompleted) {
              completer.complete(true);
            }
          } else if (normalized.startsWith('ERROR') ||
              normalized.startsWith('PPG_SENSOR_ERROR')) {
            if (!completer.isCompleted) {
              completer.complete(false);
            }
          }
        },
      );

      await characteristic.write(
        utf8.encode(command),
        withoutResponse: false,
      );

      final acknowledged = await completer.future.timeout(timeout);

      if (acknowledged) {
        lastError = null;
      } else {
        lastError =
            'ESP32 rejected the command. Response: ${lastResponse ?? "Unknown"}';
      }

      notifyListeners();

      return acknowledged;
    } on TimeoutException {
      lastError =
          'ESP32 acknowledgement timed out. Expected: $expectedResponse';

      notifyListeners();

      return false;
    } catch (e) {
      lastError = 'Command acknowledgement failed: $e';

      notifyListeners();

      return false;
    } finally {
      await acknowledgementSubscription?.cancel();

      _waitingForAcknowledgement = false;
    }
  }

  // ------------------------------------------------------------
  // INTENSITY
  // ------------------------------------------------------------

  /// Sends a predefined intensity selection to the ESP32.
  Future<bool> setIntensity(String intensity) async {
    final normalized = intensity.trim().toUpperCase();

    const allowed = {
      'LIGHT',
      'MEDIUM',
      'HEAVY',
    };

    if (!allowed.contains(normalized)) {
      lastError = 'Invalid intensity: $intensity';
      notifyListeners();

      return false;
    }

    return sendCommand('INTENSITY:$normalized');
  }

  // ------------------------------------------------------------
  // MAX30100 STANDALONE CAPTURE
  // ------------------------------------------------------------

  /// Starts standalone PPG capture.
  ///
  /// ESP32 acknowledgement:
  /// PPG_CAPTURE_STARTED
  ///
  /// Actual sensor samples arrive through ppgStream.
  Future<bool> startPpgCapture() async {
    if (!isConnected) {
      lastError = 'Connect NeuroCalm before starting PPG capture.';
      notifyListeners();

      return false;
    }

    return sendCommandAndWait(
      'PPG_START',
      expectedResponse: 'PPG_CAPTURE_STARTED',
      timeout: const Duration(seconds: 5),
    );
  }

  /// Stops standalone PPG capture.
  ///
  /// ESP32 acknowledgement:
  /// PPG_CAPTURE_DONE
  Future<bool> stopPpgCapture() async {
    if (!isConnected) {
      lastError = 'No NeuroCalm device is connected.';
      notifyListeners();

      return false;
    }

    return sendCommandAndWait(
      'PPG_STOP',
      expectedResponse: 'PPG_CAPTURE_DONE',
      timeout: const Duration(seconds: 12),
    );
  }

  // ------------------------------------------------------------
  // CLEANUP
  // ------------------------------------------------------------

  @override
  void dispose() {
    _scanSubscription?.cancel();
    _connectionSubscription?.cancel();
    _notificationSubscription?.cancel();

    _responseController.close();
    _ppgController.close();
    _deviceEventController.close();

    super.dispose();
  }
}
