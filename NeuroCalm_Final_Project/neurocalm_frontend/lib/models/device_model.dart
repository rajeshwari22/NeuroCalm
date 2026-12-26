/// A BLE device discovered through Bluetooth Low Energy.
class NeuroDevice {
  final String id;
  final String name;
  final int rssi; // dBm
  const NeuroDevice({required this.id, required this.name, required this.rssi});

  /// 1..4 signal bars derived from RSSI.
  int get bars => rssi > -55 ? 4 : rssi > -65 ? 3 : rssi > -75 ? 2 : 1;
}
