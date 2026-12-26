
#include <Arduino.h>
#include <Wire.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <freertos/FreeRTOS.h>
#include <freertos/queue.h>
#include <string.h>
#include "MAX30100.h"

// ==========================================
// NEUROCALM - INTEGRATED FIRMWARE
// ESP32-C3 | MAX30100 | BLE | MOTORS
// ==========================================

// MOTOR PINS
#define TEMPLE_PIN 10
#define REAR_PIN   7

// PPG PINS
#define PPG_SDA_PIN 4
#define PPG_SCL_PIN 5

#define MAX30100_ADDRESS 0x57

// BLE CONFIGURATION
#define DEVICE_NAME "NeuroCalm-C3"

#define SERVICE_UUID \
"4fafc201-1fb5-459e-8fcc-c5c9c331914b"

#define CHARACTERISTIC_UUID \
"beb5483e-36e1-4688-b7f5-ea07361b26a8"

// SESSION TIMING
#define ACTIVE_PERIOD 15000UL
#define REST_PERIOD 5000UL
#define MAX_SESSION_SECONDS 1800UL
#define SEQUENCE_GAP 200UL

// PPG CONFIGURATION
#define PPG_SAMPLE_DIVIDER 4
#define PPG_I2C_CLOCK_HZ 100000UL
#define PPG_I2C_TIMEOUT_MS 50
#define PPG_CAPTURE_DURATION 8000UL

// BLE COMMAND QUEUE
#define BLE_COMMAND_QUEUE_LENGTH 8
#define BLE_COMMAND_MAX_LENGTH 128

// ==========================================
// BLE VARIABLES
// ==========================================

BLEServer *pServer = nullptr;
BLECharacteristic *pCharacteristic = nullptr;

volatile bool deviceConnected = false;
volatile bool bleDisconnectCleanupRequested = false;

struct BleCommand {
  char value[BLE_COMMAND_MAX_LENGTH];
};

QueueHandle_t commandQueue = nullptr;

// ==========================================
// PPG VARIABLES
// ==========================================

MAX30100 ppgSensor;

volatile bool ppgReady = false;
volatile bool ppgStreaming = false;
volatile bool ppgWindowActive = false;
volatile bool ppgResetRequested = false;
volatile bool ppgWindowSkipped = false;

bool i2cStarted = false;
bool ppgSamplingEnabled = false;

bool standalonePpgCapture = false;
unsigned long standalonePpgStart = 0;

unsigned long lastPpgInitAttempt = 0;

const unsigned long PPG_RETRY_INTERVAL = 3000UL;
const unsigned long PPG_BOOT_SETTLE_TIME = 2500UL;

const int PPG_STARTUP_ATTEMPTS = 10;

uint8_t ppgSampleCounter = 0;

unsigned long bleSamplesTotal = 0;

uint16_t latestIR = 0;
uint16_t latestRED = 0;

// ==========================================
// SESSION VARIABLES
// ==========================================

volatile bool sessionRunning = false;
volatile bool sessionPaused = false;

String selectedIntensity = "LIGHT";
String selectedPattern = "sequentialwave";
String selectedZone = "both";

unsigned long sessionDuration = 0;
unsigned long sessionStart = 0;
unsigned long pauseStart = 0;
unsigned long pausedTotal = 0;

// ==========================================
// INTENSITY TIMINGS
// ==========================================

unsigned long motorOnTime = 200;
unsigned long motorOffTime = 800;

// ==========================================
// MOTOR CONTROL
// ==========================================

void stopMotors() {
  digitalWrite(TEMPLE_PIN, LOW);
  digitalWrite(REAR_PIN, LOW);
}

void setMotors(bool temple, bool rear) {

  if (selectedZone == "temple") {

    digitalWrite(TEMPLE_PIN, temple ? HIGH : LOW);
    digitalWrite(REAR_PIN, LOW);

  }
  else if (selectedZone == "rear") {

    digitalWrite(TEMPLE_PIN, LOW);
    digitalWrite(REAR_PIN, rear ? HIGH : LOW);

  }
  else {

    digitalWrite(TEMPLE_PIN, temple ? HIGH : LOW);
    digitalWrite(REAR_PIN, rear ? HIGH : LOW);

  }
}

// ==========================================
// INTENSITY CONFIGURATION
// ==========================================

bool setIntensity(String intensity) {

  intensity.trim();
  intensity.toUpperCase();

  if (intensity == "LIGHT") {

    selectedIntensity = "LIGHT";

    motorOnTime = 200;
    motorOffTime = 800;

  }
  else if (intensity == "MEDIUM") {

    selectedIntensity = "MEDIUM";

    motorOnTime = 400;
    motorOffTime = 600;

  }
  else if (intensity == "HEAVY") {

    selectedIntensity = "HEAVY";

    motorOnTime = 600;
    motorOffTime = 400;

  }
  else {

    Serial.println("Invalid intensity received.");
    return false;

  }

  Serial.println("Intensity: " + selectedIntensity);
  Serial.println("Motor ON: " + String(motorOnTime));
  Serial.println("Motor OFF: " + String(motorOffTime));

  return true;
}

// ==========================================
// BLE RESPONSE
// ==========================================

void sendResponse(String response) {

  if (pCharacteristic != nullptr) {

    pCharacteristic->setValue(response.c_str());

    if (deviceConnected) {
      pCharacteristic->notify();
    }

  }

  Serial.println("BLE: " + response);
}

// ==========================================
// PPG COUNTER RESET
// ==========================================

void resetPpgCounters() {

  ppgSampleCounter = 0;
  bleSamplesTotal = 0;

  latestIR = 0;
  latestRED = 0;
}

// ==========================================
// I2C INITIALIZATION AND RECOVERY
// ==========================================

bool startI2C() {

  if (i2cStarted) {
    return true;
  }

  Serial.println("Starting MAX30100 I2C bus...");

  bool started = Wire.begin(PPG_SDA_PIN, PPG_SCL_PIN);

  if (!started) {

    Serial.println("I2C initialization failed.");
    return false;

  }

  Wire.setTimeOut(PPG_I2C_TIMEOUT_MS);
  Wire.setClock(PPG_I2C_CLOCK_HZ);

  delay(200);

  i2cStarted = true;

  Serial.println("I2C READY.");
  Serial.println("SDA: " + String(PPG_SDA_PIN));
  Serial.println("SCL: " + String(PPG_SCL_PIN));

  return true;
}

void restartI2CBus() {

  Serial.println("Restarting I2C bus...");

  if (i2cStarted) {

    Wire.end();
    i2cStarted = false;

  }

  delay(200);

  if (startI2C()) {
    delay(700);
  }
}

// ==========================================
// I2C SENSOR DETECTION
// ==========================================

bool detectMAX30100() {

  if (!startI2C()) {
    return false;
  }

  Wire.setClock(PPG_I2C_CLOCK_HZ);

  Wire.beginTransmission(MAX30100_ADDRESS);

  byte error = Wire.endTransmission();

  if (error == 0) {

    Serial.println("MAX30100 I2C device detected at 0x57.");
    return true;

  }

  Serial.print("MAX30100 not detected. I2C error: ");
  Serial.println(error);

  return false;
}

// ==========================================
// PPG INITIALIZATION
// ==========================================

void configurePPG() {

  ppgSensor.setMode(MAX30100_MODE_SPO2_HR);

  ppgSensor.setLedsCurrent(
    MAX30100_LED_CURR_7_6MA,
    MAX30100_LED_CURR_7_6MA
  );

  ppgSensor.setSamplingRate(MAX30100_SAMPRATE_100HZ);

  ppgSensor.setLedsPulseWidth(
    MAX30100_SPC_PW_1600US_16BITS
  );

  ppgSensor.setHighresModeEnabled(true);

  ppgSensor.resetFifo();

  ppgSampleCounter = 0;

  Serial.println("MAX30100 configuration completed.");
}

// ==========================================
// PPG SAMPLING POWER CONTROL
// ==========================================

void enablePpgSampling() {

  if (!ppgReady || ppgSamplingEnabled) {
    return;
  }

  ppgSensor.resume();
  ppgSensor.resetFifo();

  ppgSamplingEnabled = true;
  ppgSampleCounter = 0;

  Serial.println("MAX30100 ACTIVE: PPG sampling enabled.");
}

void disablePpgSampling() {

  if (ppgReady && ppgSamplingEnabled) {
    ppgSensor.shutdown();
  }

  ppgSamplingEnabled = false;
  ppgSampleCounter = 0;

  Serial.println("MAX30100 SLEEP: PPG sampling disabled.");
}

bool tryInitializePPG() {

  Serial.println("Checking MAX30100 at I2C address 0x57...");

  if (!startI2C()) {

    ppgReady = false;
    return false;

  }

  Wire.setClock(PPG_I2C_CLOCK_HZ);
  Wire.setTimeOut(PPG_I2C_TIMEOUT_MS);

  if (!detectMAX30100()) {

    Serial.println("MAX30100 is not responding.");

    ppgReady = false;
    return false;

  }

  Serial.println("MAX30100 DETECTED");
  Serial.println("Starting MAX30100 driver...");

  if (!ppgSensor.begin()) {

    Wire.setClock(PPG_I2C_CLOCK_HZ);
    Wire.setTimeOut(PPG_I2C_TIMEOUT_MS);

    Serial.println("MAX30100 driver initialization failed.");

    ppgReady = false;
    return false;

  }

  Wire.setClock(PPG_I2C_CLOCK_HZ);
  Wire.setTimeOut(PPG_I2C_TIMEOUT_MS);

  Serial.println("MAX30100 LIBRARY READY");

  configurePPG();

  ppgReady = true;

  // Initialize at power-on, but do not continuously sample.
  ppgSensor.shutdown();

  ppgSamplingEnabled = false;

  Serial.println("MAX30100 initialized and placed in sleep mode.");

  Serial.println("PPG INITIALIZATION SUCCESSFUL");
  Serial.println("Sensor mode: SPO2 + HEART RATE");
  Serial.println("Sampling rate: 100 Hz");
  Serial.println("BLE transmission rate: approximately 25 Hz");

  return true;
}

void initializePPG() {

  Serial.println();
  Serial.println("================================");
  Serial.println("MAX30100 POWER-ON INITIALIZATION");
  Serial.println("================================");

  ppgReady = false;

  Serial.println("Waiting for sensor power to stabilize...");

  delay(PPG_BOOT_SETTLE_TIME);

  if (!startI2C()) {

    Serial.println("I2C could not be initialized at boot.");

    lastPpgInitAttempt = millis();
    return;

  }

  for (
    int attempt = 1;
    attempt <= PPG_STARTUP_ATTEMPTS;
    attempt++
  ) {

    Serial.println();
    Serial.println("MAX30100 startup attempt " + String(attempt));

    if (tryInitializePPG()) {

      Serial.println("PPG READY AT POWER-ON.");

      lastPpgInitAttempt = millis();
      return;

    }

    ppgReady = false;

    Serial.println("Initialization failed.");

    if (attempt < PPG_STARTUP_ATTEMPTS) {
      restartI2CBus();
    }

  }

  Serial.println();
  Serial.println("MAX30100 NOT READY AFTER STARTUP.");
  Serial.println("Background BLE-triggered initialization will continue.");

  lastPpgInitAttempt = millis();
}

void retryPPGInitialization(bool force = false) {

  if (ppgReady) {
    return;
  }

  if (
    !force &&
    millis() - lastPpgInitAttempt < PPG_RETRY_INTERVAL
  ) {
    return;
  }

  lastPpgInitAttempt = millis();

  Serial.println();
  Serial.println("==============================");
  Serial.println("MAX30100 RECOVERY ATTEMPT");
  Serial.println("==============================");

  ppgReady = false;

  restartI2CBus();

  if (tryInitializePPG()) {

    Serial.println("MAX30100 RECOVERED SUCCESSFULLY.");

    sendResponse("PPG_READY");

  }
  else {

    Serial.println("MAX30100 STILL UNAVAILABLE.");
    Serial.println("Will retry automatically.");

  }
}

// ==========================================
// PPG WINDOW CONTROL
// ==========================================

void startPpgWindow() {

  // Do not start the same PPG window repeatedly.
  if (ppgWindowActive) {
    return;
  }

  if (!ppgReady) {

    ppgStreaming = false;

    if (!ppgWindowSkipped) {

      Serial.println("PPG rest window skipped: sensor is not ready.");

      sendResponse("PPG_SENSOR_ERROR");

      ppgWindowSkipped = true;

    }

    return;
  }

  ppgWindowSkipped = false;
  ppgResetRequested = true;

  resetPpgCounters();

  ppgWindowActive = true;
  ppgStreaming = true;

  enablePpgSampling();

  Serial.println("PPG rest window started.");

  sendResponse("PPG_WINDOW_START");
}

// ==========================================
// FIXED PPG WINDOW STOP
// ==========================================

void stopPpgWindow(bool notifyApp = true) {

  // Remember whether a PPG window was actually running.
  bool wasWindowActive = ppgWindowActive;

  // Immediately disable streaming flags.
  ppgStreaming = false;
  ppgWindowActive = false;

  ppgWindowSkipped = false;
  ppgResetRequested = false;

  ppgSampleCounter = 0;

  // Only shut down the sensor if sampling was enabled.
  if (ppgSamplingEnabled) {
    disablePpgSampling();
  }

  // Send PPG_WINDOW_END only once per active window.
  if (wasWindowActive) {

    Serial.println("PPG rest window stopped.");

    if (notifyApp) {
      sendResponse("PPG_WINDOW_END");
    }

  }
}

// ==========================================
// PPG READING AND BLE TRANSMISSION
// ==========================================

void updatePPG() {

  if (!ppgReady || !ppgSamplingEnabled) {
    return;
  }

  if (ppgResetRequested) {

    ppgResetRequested = false;

    ppgSensor.resetFifo();

    ppgSampleCounter = 0;

  }

  ppgSensor.update();

  uint16_t irValue = 0;
  uint16_t redValue = 0;

  while (ppgSensor.getRawValues(&irValue, &redValue)) {

    latestIR = irValue;
    latestRED = redValue;

    if (
      !ppgStreaming ||
      !deviceConnected ||
      pCharacteristic == nullptr
    ) {
      continue;
    }

    if (irValue == 0 && redValue == 0) {
      continue;
    }

    // Convert approximately 100 Hz to 25 Hz.
    ppgSampleCounter++;

    if (ppgSampleCounter < PPG_SAMPLE_DIVIDER) {
      continue;
    }

    ppgSampleCounter = 0;

    // Flutter packet format: PPG,IR,RED
    char packet[40];

    snprintf(
      packet,
      sizeof(packet),
      "PPG,%u,%u",
      (unsigned int)irValue,
      (unsigned int)redValue
    );

    pCharacteristic->setValue(packet);
    pCharacteristic->notify();

    bleSamplesTotal++;

    Serial.print("PPG DATA | IR: ");
    Serial.print(irValue);

    Serial.print(" | RED: ");
    Serial.print(redValue);

    Serial.print(" | BLE samples: ");
    Serial.println(bleSamplesTotal);

  }
}

// ==========================================
// START MASSAGE SESSION
// START;LIGHT;sequentialwave;both;60
// ==========================================

void startSession(String command) {

  if (sessionRunning) {

    sendResponse("ERROR:SESSION_ALREADY_RUNNING");
    return;

  }

  if (standalonePpgCapture) {

    sendResponse("ERROR:PPG_CAPTURE_RUNNING");
    return;

  }

  int first = command.indexOf(';');
  int second = command.indexOf(';', first + 1);
  int third = command.indexOf(';', second + 1);
  int fourth = command.indexOf(';', third + 1);

  if (
    first < 0 ||
    second < 0 ||
    third < 0 ||
    fourth < 0
  ) {

    sendResponse("ERROR:INVALID_START_COMMAND");
    return;

  }

  String intensity = command.substring(first + 1, second);
  String pattern = command.substring(second + 1, third);
  String zone = command.substring(third + 1, fourth);
  String durationText = command.substring(fourth + 1);

  intensity.trim();
  pattern.trim();
  zone.trim();
  durationText.trim();

  intensity.toUpperCase();
  pattern.toLowerCase();
  zone.toLowerCase();

  unsigned long duration = durationText.toInt();

  if (duration < 1 || duration > MAX_SESSION_SECONDS) {

    sendResponse("ERROR:INVALID_DURATION");
    return;

  }

  if (
    intensity != "LIGHT" &&
    intensity != "MEDIUM" &&
    intensity != "HEAVY"
  ) {

    sendResponse("ERROR:INVALID_INTENSITY");
    return;

  }

  if (
    zone != "both" &&
    zone != "temple" &&
    zone != "rear"
  ) {

    sendResponse("ERROR:INVALID_ZONE");
    return;

  }

  if (
    pattern != "sequentialwave" &&
    pattern != "synchronouspulse" &&
    pattern != "alternating" &&
    pattern != "gradualpulse"
  ) {

    sendResponse("ERROR:INVALID_PATTERN");
    return;

  }

  // Configure the new session.
  selectedZone = zone;
  selectedPattern = pattern;

  if (!setIntensity(intensity)) {

    sendResponse("ERROR:INVALID_INTENSITY");
    return;

  }

  // Clear any leftover PPG state.
  stopPpgWindow(false);

  standalonePpgCapture = false;
  ppgStreaming = false;

  if (ppgSamplingEnabled) {
    disablePpgSampling();
  }

  resetPpgCounters();

  // Initialize session timing.
  sessionDuration = duration * 1000UL;
  sessionStart = millis();

  pauseStart = 0;
  pausedTotal = 0;

  sessionPaused = false;

  stopMotors();

  sessionRunning = true;

  Serial.println();
  Serial.println("==============================");
  Serial.println("NEUROCALM SESSION STARTED");
  Serial.println("Intensity: " + selectedIntensity);
  Serial.println("Pattern: " + selectedPattern);
  Serial.println("Zone: " + selectedZone);
  Serial.println("Duration: " + String(duration));
  Serial.println("ON time: " + String(motorOnTime));
  Serial.println("OFF time: " + String(motorOffTime));
  Serial.println("Cycle: 15 sec active / 5 sec PPG rest");
  Serial.println("==============================");

  sendResponse("SESSION_STARTED");
}

// ==========================================
// PAUSE SESSION
// ==========================================

void pauseSession() {

  if (sessionRunning && !sessionPaused) {

    sessionPaused = true;
    pauseStart = millis();

    stopMotors();

    stopPpgWindow();

    standalonePpgCapture = false;

    ppgStreaming = false;

    if (ppgSamplingEnabled) {
      disablePpgSampling();
    }

    sendResponse("SESSION_PAUSED");

  }
  else {

    sendResponse("ERROR:SESSION_NOT_RUNNING");

  }
}

// ==========================================
// RESUME SESSION
// ==========================================

void resumeSession() {

  if (sessionRunning && sessionPaused) {

    pausedTotal += millis() - pauseStart;

    sessionPaused = false;

    sendResponse("SESSION_RESUMED");

  }
  else {

    sendResponse("ERROR:SESSION_NOT_PAUSED");

  }
}

// ==========================================
// STOP SESSION
// ==========================================

void stopSession() {

  Serial.println("STOP COMMAND EXECUTED");

  // Stop session timing.
  sessionRunning = false;
  sessionPaused = false;

  // Stop motors immediately.
  stopMotors();

  // Stop every PPG capture mode.
  standalonePpgCapture = false;

  ppgStreaming = false;

  stopPpgWindow(false);

  ppgWindowActive = false;
  ppgWindowSkipped = false;
  ppgResetRequested = false;

  // Force sensor into sleep mode if sampling.
  if (ppgSamplingEnabled) {
    disablePpgSampling();
  }

  // Clear previous readings.
  resetPpgCounters();

  Serial.println("SESSION STOPPED");
  Serial.println("ALL MOTORS OFF");
  Serial.println("PPG STREAMING OFF");
  Serial.println("MAX30100 SAMPLING OFF");

  sendResponse("SESSION_STOPPED");
}

// ==========================================
// PATTERN 1: SEQUENTIAL WAVE
// Temple ON -> Gap -> Rear ON -> OFF
// ==========================================

void runSequentialWave(unsigned long position) {

  // One complete cycle:
  // Temple ON + Gap + Rear ON + OFF.
  unsigned long cycle =
    (2 * motorOnTime) +
    SEQUENCE_GAP +
    motorOffTime;

  unsigned long phase = position % cycle;

  if (phase < motorOnTime) {

    setMotors(true, false);

  }
  else if (phase < motorOnTime + SEQUENCE_GAP) {

    stopMotors();

  }
  else if (
    phase < (2 * motorOnTime) + SEQUENCE_GAP
  ) {

    setMotors(false, true);

  }
  else {

    stopMotors();

  }
}

// ==========================================
// PATTERN 2: SYNCHRONOUS PULSE
// ==========================================

void runSynchronousPulse(unsigned long position) {

  unsigned long cycle =
    motorOnTime + motorOffTime;

  unsigned long phase = position % cycle;

  if (phase < motorOnTime) {

    setMotors(true, true);

  }
  else {

    stopMotors();

  }
}

// ==========================================
// PATTERN 3: ALTERNATING
// ==========================================

void runAlternating(unsigned long position) {

  unsigned long slot =
    motorOnTime + motorOffTime;

  unsigned long phase = position % (2 * slot);

  if (phase < motorOnTime) {

    setMotors(true, false);

  }
  else if (phase < slot) {

    stopMotors();

  }
  else if (phase < slot + motorOnTime) {

    setMotors(false, true);

  }
  else {

    stopMotors();

  }
}

// ==========================================
// PATTERN 4: GRADUAL PULSE
// ==========================================

void runGradualPulse(unsigned long position) {

  unsigned long stage =
    (position % 5000UL) / 1000UL;

  const uint8_t levels[5] = {
    40, 55, 70, 85, 100
  };

  unsigned long gradualOnTime =
    (motorOnTime * levels[stage]) / 100;

  unsigned long phase =
    position % 1000UL;

  if (phase < gradualOnTime) {

    setMotors(true, true);

  }
  else {

    stopMotors();

  }
}

// ==========================================
// PATTERN SELECTOR
// ==========================================

void runSelectedPattern(unsigned long position) {

  if (selectedPattern == "sequentialwave") {

    runSequentialWave(position);

  }
  else if (selectedPattern == "synchronouspulse") {

    runSynchronousPulse(position);

  }
  else if (selectedPattern == "alternating") {

    runAlternating(position);

  }
  else if (selectedPattern == "gradualpulse") {

    runGradualPulse(position);

  }
  else {

    stopMotors();

  }
}

// ==========================================
// SESSION ENGINE
// ==========================================

void updateSession() {

  if (!sessionRunning) {
    return;
  }

  if (sessionPaused) {

    stopMotors();
    return;

  }

  unsigned long elapsed =
    millis() - sessionStart - pausedTotal;

  // SESSION COMPLETED
  if (elapsed >= sessionDuration) {

    sessionRunning = false;
    sessionPaused = false;

    stopMotors();

    stopPpgWindow();

    standalonePpgCapture = false;
    ppgStreaming = false;

    if (ppgSamplingEnabled) {
      disablePpgSampling();
    }

    Serial.println("Session duration completed.");

    sendResponse("SESSION_STOPPED");

    return;
  }

  unsigned long sessionCycle =
    ACTIVE_PERIOD + REST_PERIOD;

  unsigned long cyclePosition =
    elapsed % sessionCycle;

  // FIRST 15 SECONDS: MOTOR ACTIVE
  if (cyclePosition < ACTIVE_PERIOD) {

    // This is now safe to call repeatedly.
    // It sends no repeated BLE notifications.
    stopPpgWindow();

    runSelectedPattern(cyclePosition);

    return;
  }

  // NEXT 5 SECONDS: PPG REST WINDOW
  stopMotors();

  startPpgWindow();
}

// ==========================================
// BLE COMMAND PROCESSOR
// ==========================================

void scanMAX30100FromCommand() {

  sendResponse("SCAN:START");

  if (detectMAX30100()) {

    sendResponse("MAX30100:FOUND");

  }
  else {

    sendResponse("MAX30100:NOT_FOUND");

  }

  sendResponse("SCAN:DONE");
}

void processCommand(String command) {

  command.trim();

  Serial.println("Received: " + command);

  Serial.print("PPG READY STATE: ");
  Serial.println(ppgReady ? "TRUE" : "FALSE");

  Serial.print("SESSION RUNNING: ");
  Serial.println(sessionRunning ? "TRUE" : "FALSE");

  if (command == "VERSION") {

    sendResponse("NEUROCALM_INTEGRATED_PPG_V06");

  }

  else if (command == "SCAN") {

    scanMAX30100FromCommand();

  }

  else if (command == "INIT") {

    if (ppgReady) {

      sendResponse("PPG_ALREADY_READY");

    }
    else {

      Serial.println("BLE requested MAX30100 initialization.");

      retryPPGInitialization(true);

      if (!ppgReady) {
        sendResponse("PPG_INIT_FAILED");
      }

    }
  }

  else if (command.startsWith("INTENSITY:")) {

    String intensity = command.substring(10);
    intensity.trim();

    if (setIntensity(intensity)) {

      sendResponse("INTENSITY_SET:" + selectedIntensity);

    }
    else {

      sendResponse("ERROR:INVALID_INTENSITY");

    }

  }

  else if (command.startsWith("START;")) {

    startSession(command);

  }

  else if (command == "PAUSE") {

    pauseSession();

  }

  else if (command == "RESUME") {

    resumeSession();

  }

  else if (command == "STOP") {

    stopSession();

  }

  // ========================================
  // STANDALONE PPG START
  // ========================================

  else if (command == "PPG_START") {

    if (!ppgReady) {

      sendResponse("PPG_SENSOR_ERROR");
      return;

    }

    if (sessionRunning) {

      sendResponse("ERROR:SESSION_RUNNING");
      return;

    }

    if (standalonePpgCapture) {

      sendResponse("PPG_CAPTURE_ALREADY_RUNNING");
      return;

    }

    stopMotors();

    stopPpgWindow(false);

    resetPpgCounters();

    ppgWindowActive = false;
    ppgWindowSkipped = false;

    standalonePpgCapture = true;
    standalonePpgStart = millis();

    ppgStreaming = true;

    enablePpgSampling();

    Serial.println("8 SECOND PPG CAPTURE STARTED");

    sendResponse("PPG_CAPTURE_STARTED");

  }

  // ========================================
  // STANDALONE PPG STOP
  // ========================================

  else if (command == "PPG_STOP") {

    if (standalonePpgCapture) {

      standalonePpgCapture = false;
      ppgStreaming = false;

      if (ppgSamplingEnabled) {
        disablePpgSampling();
      }

      ppgSampleCounter = 0;

      Serial.println("PPG CAPTURE STOPPED BY APP");

      sendResponse("PPG_CAPTURE_DONE");

    }
    else {

      sendResponse("PPG_CAPTURE_NOT_RUNNING");

    }

  }

  else {

    sendResponse("ERROR:UNKNOWN_COMMAND");

  }
}

// ==========================================
// PROCESS QUEUED BLE COMMANDS IN loop()
// ==========================================

void processQueuedBleCommands() {

  if (commandQueue == nullptr) {
    return;
  }

  BleCommand queuedCommand;

  while (
    xQueueReceive(
      commandQueue,
      &queuedCommand,
      0
    ) == pdTRUE
  ) {

    processCommand(String(queuedCommand.value));

  }
}

// ==========================================
// BLE CHARACTERISTIC CALLBACKS
// ==========================================

class CharacteristicCallbacks :
  public BLECharacteristicCallbacks {

  void onWrite(
    BLECharacteristic *characteristic
  ) override {

    String receivedValue =
      characteristic->getValue();

    receivedValue.trim();

    if (receivedValue.length() == 0) {
      return;
    }

    Serial.print("Flutter command received: ");
    Serial.println(receivedValue);

    if (commandQueue == nullptr) {

      Serial.println("BLE command queue is not available.");
      return;

    }

    BleCommand queuedCommand = {};

    receivedValue.toCharArray(
      queuedCommand.value,
      sizeof(queuedCommand.value)
    );

    if (
      xQueueSend(
        commandQueue,
        &queuedCommand,
        0
      ) != pdTRUE
    ) {

      Serial.println("BLE command queue full; command dropped.");

    }
  }
};

// ==========================================
// BLE SERVER CALLBACKS
// ==========================================

class ServerCallbacks : public BLEServerCallbacks {

  void onConnect(BLEServer *server) override {

    deviceConnected = true;

    Serial.println("Flutter app connected.");

  }

  void onDisconnect(BLEServer *server) override {

    deviceConnected = false;

    // Do not perform I2C operations or delays here.
    // The main loop will perform complete cleanup.
    bleDisconnectCleanupRequested = true;

    // Immediately switch off the motors.
    stopMotors();

    Serial.println("BLE disconnected.");
    Serial.println("Disconnect cleanup requested.");

  }
};

// ==========================================
// BLE DISCONNECT CLEANUP
// Runs safely inside loop()
// ==========================================

void handleBleDisconnectCleanup() {

  if (!bleDisconnectCleanupRequested) {
    return;
  }

  bleDisconnectCleanupRequested = false;

  Serial.println("Performing BLE disconnect cleanup...");

  // Stop session.
  sessionRunning = false;
  sessionPaused = false;

  // Stop motors.
  stopMotors();

  // Stop all PPG modes.
  standalonePpgCapture = false;

  ppgStreaming = false;
  ppgWindowActive = false;
  ppgWindowSkipped = false;
  ppgResetRequested = false;

  // Shut down MAX30100 from main loop, not BLE callback.
  if (ppgSamplingEnabled) {
    disablePpgSampling();
  }

  resetPpgCounters();

  // Remove any commands that were queued before disconnect.
  if (commandQueue != nullptr) {
    xQueueReset(commandQueue);
  }

  Serial.println("BLE disconnect cleanup completed.");
  Serial.println("ALL MOTORS OFF");
  Serial.println("PPG STREAMING OFF");

  Serial.println("Restarting BLE advertising...");

  if (pServer != nullptr) {

    pServer->startAdvertising();

    Serial.println("BLE advertising restarted.");

  }
}

// ==========================================
// SETUP
// ==========================================

void setup() {

  Serial.begin(115200);

  delay(1500);

  Serial.println();
  Serial.println("================================");
  Serial.println("NEUROCALM ESP32-C3 INTEGRATED V06");
  Serial.println("================================");

  commandQueue = xQueueCreate(
    BLE_COMMAND_QUEUE_LENGTH,
    sizeof(BleCommand)
  );

  if (commandQueue == nullptr) {

    Serial.println("ERROR: BLE command queue creation failed.");

  }
  else {

    Serial.println("BLE command queue ready.");

  }

  pinMode(TEMPLE_PIN, OUTPUT);
  pinMode(REAR_PIN, OUTPUT);

  stopMotors();

  Serial.println("Motor pins initialized.");

  // Initialize MAX30100 first.
  initializePPG();

  // ========================================
  // BLE INITIALIZATION
  // ========================================

  Serial.println("Initializing BLE...");

  BLEDevice::init(DEVICE_NAME);

  pServer = BLEDevice::createServer();

  pServer->setCallbacks(
    new ServerCallbacks()
  );

  BLEService *service =
    pServer->createService(SERVICE_UUID);

  pCharacteristic =
    service->createCharacteristic(

      CHARACTERISTIC_UUID,

      BLECharacteristic::PROPERTY_READ |
      BLECharacteristic::PROPERTY_WRITE |
      BLECharacteristic::PROPERTY_NOTIFY

    );

  pCharacteristic->addDescriptor(
    new BLE2902()
  );

  pCharacteristic->setCallbacks(
    new CharacteristicCallbacks()
  );

  pCharacteristic->setValue("READY");

  service->start();

  BLEAdvertising *advertising =
    BLEDevice::getAdvertising();

  advertising->addServiceUUID(SERVICE_UUID);

  advertising->setScanResponse(true);

  BLEDevice::startAdvertising();

  Serial.println();
  Serial.println("================================");
  Serial.println("NEUROCALM-C3 READY");
  Serial.println("Device: NeuroCalm-C3");
  Serial.println("Temple GPIO: 10");
  Serial.println("Rear GPIO: 7");

  Serial.println(
    "PPG sensor: " +
    String(ppgReady ? "READY" : "UNAVAILABLE")
  );

  Serial.println("Motor control: Digital ON/OFF");
  Serial.println("BLE advertising started.");
  Serial.println("Waiting for Flutter commands...");
  Serial.println("================================");
}

// ==========================================
// MAIN LOOP
// ==========================================

void loop() {

  // 1. Handle BLE disconnect cleanup first.
  handleBleDisconnectCleanup();

  // 2. Process BLE commands.
  processQueuedBleCommands();

  // 3. Recover sensor if initialization failed.
  retryPPGInitialization();

  // 4. Automatically stop standalone PPG after 8 seconds.
  if (
    standalonePpgCapture &&
    millis() - standalonePpgStart >= PPG_CAPTURE_DURATION
  ) {

    standalonePpgCapture = false;

    ppgStreaming = false;

    if (ppgSamplingEnabled) {
      disablePpgSampling();
    }

    ppgSampleCounter = 0;

    Serial.println("8 SECOND PPG CAPTURE COMPLETED");

    sendResponse("PPG_CAPTURE_DONE");

  }

  // 5. Update massage engine.
  updateSession();

  // 6. Read and transmit only while sampling is enabled.
  updatePPG();

  delay(1);
}
