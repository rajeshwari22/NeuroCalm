# NeuroCalm — Clean Prototype Source

This archive contains the reconstructed Flutter Android client and Spring Boot/MySQL backend from the uploaded source archive.

## Project layout

- `neurocalm_frontend/` — Flutter application
- `neurocalm_backend/` — Spring Boot 3.3.5 / Java 21 backend
- `hardware/` — integration notes for the ESP32-C3 BLE protocol

## Important prototype status

- AI/recommendation UI has been removed.
- The unsupported `Custom Mode` option has been removed. Users can configure intensity, one of four predefined patterns, motor zone and duration.
- Flutter session lifecycle now waits for `SESSION_STARTED`, `SESSION_PAUSED`, `SESSION_RESUMED` and `SESSION_STOPPED` acknowledgements.
- Simulated monitoring remains labelled as simulated in the dashboard. The uploaded source did not include real sensor integration or the Arduino sketch.
- ESP32 firmware must independently enforce motor safety and disconnect shutdown. Verify that the firmware actually emits the acknowledgement strings above before using the session controls.
- The uploaded archive contained flattened paths. This package restores the conventional project structure and removes duplicate files/build artifacts. It has not been built in this environment because Flutter/Dart and Maven are not installed here.

## Flutter setup

1. Install Flutter and Android SDK.
2. Open `neurocalm_frontend`.
3. Set `ApiConfig.baseUrl` in `lib/services/backend_service.dart` to the backend host reachable from the Android phone.
4. Run:

   ```bash
   flutter pub get
   flutter analyze
   flutter test
   flutter run
   ```

## Backend setup

1. Install Java 21, Maven and MySQL 8+.
2. Create a database named `neurocalm`.
3. Set the environment variables shown in `neurocalm_backend/.env.example` in the terminal (do not commit real secrets).
4. Run:

   ```bash
   mvn test
   mvn spring-boot:run
   ```

Flyway creates the MySQL schema on first startup. If you already have a database created with an older incompatible migration, back it up and use a clean development database before running this reconstructed migration set.

## Safety

This is a prototype, not a medical device. PPG/heart-rate estimates are not clinically validated. Do not enable or test motors on a person until motor voltage/current, battery protection, MOSFET gate drive, flyback protection, thermal behaviour, and independent ESP32 shutdown limits have been verified.
