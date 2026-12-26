
package com.neurocalm.service;

import com.neurocalm.dto.LiveMonitoringDTO;
import com.neurocalm.dto.MotorStateDTO;
import com.neurocalm.dto.PpgDataDTO;
import com.neurocalm.dto.SessionDetailDTO;
import com.neurocalm.dto.SessionResponseDTO;
import com.neurocalm.dto.TelemetryRequest;
import com.neurocalm.enums.ActivityType;
import com.neurocalm.enums.MotorZone;
import com.neurocalm.enums.SessionStatus;
import com.neurocalm.enums.SignalQuality;
import com.neurocalm.exception.InvalidTelemetryException;
import com.neurocalm.exception.ResourceNotFoundException;
import com.neurocalm.model.MotorEvent;
import com.neurocalm.model.PpgReading;
import com.neurocalm.model.Session;
import com.neurocalm.model.SessionSummary;
import com.neurocalm.repository.MotorEventRepository;
import com.neurocalm.repository.PpgReadingRepository;
import com.neurocalm.repository.SessionRepository;
import com.neurocalm.repository.SessionSummaryRepository;
import com.neurocalm.websocket.MonitoringBroadcaster;

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * Receives telemetry from Flutter, stores it, analyses it and broadcasts
 * the result.
 *
 * MAX30100 raw IR and RED channels are stored independently.
 * IR is used as the primary signal for PPG processing.
 * Raw RED is never interpreted as BVP.
 */
@Service
public class TelemetryService {

    private static final int MIN_PLAUSIBLE_HEART_RATE = 30;
    private static final int MAX_PLAUSIBLE_HEART_RATE = 220;

    private static final long DEFAULT_SAMPLE_SPACING_MS = 40;

    private static final String DATA_NOTE =
            "Raw IR and RED are measured MAX30100 sensor channels. "
            + "BVP is optional and separate. Heart rate is estimated when "
            + "heartRateEstimated=true. Derived pulse is calculated. "
            + "Not clinically validated.";

    private final SessionRepository sessionRepository;
    private final PpgReadingRepository ppgReadingRepository;
    private final MotorEventRepository motorEventRepository;
    private final SessionSummaryRepository summaryRepository;
    private final PpgProcessingService ppgProcessingService;
    private final SignalQualityService signalQualityService;
    private final MotorCorrelationService motorCorrelationService;
    private final MonitoringBroadcaster broadcaster;

    public TelemetryService(
            SessionRepository sessionRepository,
            PpgReadingRepository ppgReadingRepository,
            MotorEventRepository motorEventRepository,
            SessionSummaryRepository summaryRepository,
            PpgProcessingService ppgProcessingService,
            SignalQualityService signalQualityService,
            MotorCorrelationService motorCorrelationService,
            MonitoringBroadcaster broadcaster) {

        this.sessionRepository = sessionRepository;
        this.ppgReadingRepository = ppgReadingRepository;
        this.motorEventRepository = motorEventRepository;
        this.summaryRepository = summaryRepository;
        this.ppgProcessingService = ppgProcessingService;
        this.signalQualityService = signalQualityService;
        this.motorCorrelationService = motorCorrelationService;
        this.broadcaster = broadcaster;
    }

    /**
     * Main flow:
     * validate -> store motor events -> store PPG -> analyse -> broadcast.
     */
    @Transactional
    public LiveMonitoringDTO processTelemetry(TelemetryRequest request) {
        return processTelemetry(request, null);
    }

    @Transactional
    public LiveMonitoringDTO processTelemetry(
            TelemetryRequest request,
            Long ownerId) {

        Session session = findActiveSession(request.sessionId(), ownerId);

        /*
         * IR is the preferred PPG signal.
         * The legacy value field is used when IR is unavailable.
         */
        List<Double> rawValues = request.ppg()
                .stream()
                .map(this::getProcessingValue)
                .toList();

        List<Double> validValues =
                ppgProcessingService.cleanSamples(rawValues);

        if (validValues.isEmpty()) {
            throw new InvalidTelemetryException(
                    "Request contains no valid PPG samples");
        }

        // 1. Store motor events before matching PPG timestamps.
        List<MotorEvent> events = new ArrayList<>(
                motorEventRepository
                        .findBySessionIdOrderByEventTimeAsc(session.getId()));

        saveMotorEvents(session, request.motors(), events);

        // 2. Build and store PPG readings, including raw IR and RED.
        List<PpgReading> readings =
                buildReadings(session, request.ppg(), events);

        if (readings.isEmpty()) {
            throw new InvalidTelemetryException(
                    "Request contains no valid PPG samples");
        }

        boolean motorActiveInBlock = readings.stream()
                .anyMatch(PpgReading::isMotorActiveDuring);

        // 3. Analyse the primary PPG signal.
        SignalQuality quality =
                signalQualityService.assess(rawValues, motorActiveInBlock);

        Integer heartRate = null;
        boolean estimated = false;

        // Do not publish a heart-rate value for a POOR-quality block.
        if (quality != SignalQuality.POOR) {

            heartRate = request.heartRate();

            if (!isPlausibleHeartRate(heartRate)) {
                heartRate = estimateHeartRate(
                        readings,
                        validValues,
                        quality);

                estimated = heartRate != null;
            }
        }

        for (PpgReading reading : readings) {
            reading.setQuality(quality);
            reading.setHeartRate(heartRate);
            reading.setHeartRateEstimated(estimated);
        }

        ppgReadingRepository.saveAll(readings);

        // 4. Motor-aware signal assessment.
        readings.sort(
                Comparator.comparing(PpgReading::getRecordedAt));

        List<Double> orderedValidValues = readings.stream()
                .map(PpgReading::getRawValue)
                .toList();

        Instant lastTime =
                readings.get(readings.size() - 1).getRecordedAt();

        // Current motor state at the end of this batch.
        Map<MotorZone, MotorEvent> activeMotors =
                motorCorrelationService.activeMotorsAt(lastTime, events);

        // Motor states observed anywhere during this batch.
        Map<MotorZone, MotorEvent> motorsObserved =
                new EnumMap<>(MotorZone.class);

        List<Double> motorActiveSamples = new ArrayList<>();

        for (PpgReading reading : readings) {

            Map<MotorZone, MotorEvent> states =
                    motorCorrelationService.activeMotorsAt(
                            reading.getRecordedAt(),
                            events);

            if (!states.isEmpty()) {

                motorActiveSamples.add(reading.getRawValue());

                states.forEach((zone, event) -> {

                    MotorEvent previous = motorsObserved.get(zone);

                    if (previous == null
                            || event.getPwmDuty() > previous.getPwmDuty()) {

                        motorsObserved.put(zone, event);
                    }
                });
            }
        }

        // Retrieve motor-OFF baseline readings.
        List<Double> baseline = ppgReadingRepository
                .findTop200BySessionIdAndMotorActiveDuringFalseOrderByRecordedAtDesc(
                        session.getId())
                .stream()
                .map(PpgReading::getRawValue)
                .toList();

        // Assess only samples actually recorded while a motor was active.
        MotorCorrelationService.InterferenceAssessment interference =
                motorCorrelationService.assess(
                        motorActiveSamples,
                        motorsObserved.values(),
                        quality,
                        baseline);

        // 5. Build and broadcast the live response.
        LiveMonitoringDTO live = buildLiveResponse(
                session,
                readings,
                orderedValidValues,
                quality,
                heartRate,
                estimated,
                activeMotors,
                interference,
                lastTime);

        broadcaster.broadcast(ownerId, live);

        return live;
    }

    /**
     * Returns IR when available and valid.
     * Falls back to the legacy value field for older clients.
     */
    private Double getProcessingValue(PpgDataDTO sample) {

        if (isFinite(sample.ir())) {
            return sample.ir();
        }

        if (isFinite(sample.value())) {
            return sample.value();
        }

        return null;
    }

    private boolean isFinite(Double value) {
        return value != null && Double.isFinite(value);
    }

    /**
     * All stored telemetry (PPG + motor events) of a session.
     */
    @Transactional(readOnly = true)
    public SessionDetailDTO getTelemetry(Long sessionId) {
        return getTelemetry(sessionId, null);
    }

    @Transactional(readOnly = true)
    public SessionDetailDTO getTelemetry(
            Long sessionId,
            Long ownerId) {

        Session session = ownerId == null
                ? sessionRepository.findById(sessionId)
                        .orElseThrow(() ->
                                new ResourceNotFoundException(
                                        "Session not found: " + sessionId))
                : sessionRepository.findByIdAndUserId(sessionId, ownerId)
                        .orElseThrow(() ->
                                new ResourceNotFoundException(
                                        "Session not found for authenticated user"));

        SessionSummary summary =
                summaryRepository.findBySessionId(sessionId).orElse(null);

        List<SessionDetailDTO.PpgItem> ppgItems =
                ppgReadingRepository
                        .findBySessionIdOrderByRecordedAtAsc(sessionId)
                        .stream()
                        .map(r -> new SessionDetailDTO.PpgItem(
                                r.getRecordedAt(),
                                r.getRawValue(),
                                r.getBvp(),
                                r.getHeartRate(),
                                r.isHeartRateEstimated(),
                                r.getQuality(),
                                r.isMotorActiveDuring()))
                        .toList();

        List<SessionDetailDTO.MotorEventItem> motorItems =
                motorEventRepository
                        .findBySessionIdOrderByEventTimeAsc(sessionId)
                        .stream()
                        .map(e -> new SessionDetailDTO.MotorEventItem(
                                e.getEventTime(),
                                e.getZone(),
                                e.getActivityType(),
                                e.getPwmDuty(),
                                e.getRhythm()))
                        .toList();

        return new SessionDetailDTO(
                SessionResponseDTO.from(session, summary),
                ppgItems,
                motorItems);
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    private Session findActiveSession(Long sessionId) {
        return findActiveSession(sessionId, null);
    }

    private Session findActiveSession(
            Long sessionId,
            Long ownerId) {

        Session session = ownerId == null
                ? sessionRepository.findById(sessionId)
                        .orElseThrow(() ->
                                new ResourceNotFoundException(
                                        "Session not found: " + sessionId))
                : sessionRepository.findByIdAndUserId(sessionId, ownerId)
                        .orElseThrow(() ->
                                new ResourceNotFoundException(
                                        "Session not found for authenticated user"));

        if (session.getStatus() != SessionStatus.ACTIVE) {
            throw new InvalidTelemetryException(
                    "Session " + sessionId + " is not active");
        }

        return session;
    }

    /**
     * Only stores an event when a motor actually changes state.
     */
    private void saveMotorEvents(
            Session session,
            List<MotorStateDTO> motors,
            List<MotorEvent> events) {

        if (motors == null || motors.isEmpty()) {
            return;
        }

        List<MotorEvent> newEvents = new ArrayList<>();

        for (MotorStateDTO motor : motors) {

            Instant time = motor.timestamp() != null
                    ? motor.timestamp()
                    : Instant.now();

            MotorEvent previous =
                    motorCorrelationService
                            .activeMotorsAt(time, events)
                            .get(motor.zone());

            boolean nowActive =
                    motor.active() && motor.pwmDuty() > 0;

            ActivityType type =
                    decideActivityType(previous, nowActive, motor.pwmDuty());

            if (type == null) {
                continue;
            }

            MotorEvent event = new MotorEvent();

            event.setSession(session);
            event.setZone(motor.zone());
            event.setActivityType(type);
            event.setPwmDuty(nowActive ? motor.pwmDuty() : 0);
            event.setRhythm(motor.rhythm());
            event.setEventTime(time);

            events.add(event);
            events.sort(
                    Comparator.comparing(MotorEvent::getEventTime));

            newEvents.add(event);
        }

        if (!newEvents.isEmpty()) {
            motorEventRepository.saveAll(newEvents);
        }
    }

    private ActivityType decideActivityType(
            MotorEvent previous,
            boolean nowActive,
            int pwmDuty) {

        if (previous == null) {
            return nowActive ? ActivityType.MOTOR_ON : null;
        }

        if (!nowActive) {
            return ActivityType.MOTOR_OFF;
        }

        return previous.getPwmDuty() != pwmDuty
                ? ActivityType.INTENSITY_CHANGE
                : null;
    }

    /**
     * Creates one PpgReading per valid sample.
     *
     * IR and RED are stored independently.
     * The processing value is IR when available, otherwise legacy value.
     */
    private List<PpgReading> buildReadings(
            Session session,
            List<PpgDataDTO> samples,
            List<MotorEvent> events) {

        List<PpgReading> readings = new ArrayList<>();
        Instant now = Instant.now();

        for (int i = 0; i < samples.size(); i++) {

            PpgDataDTO sample = samples.get(i);

            Double processingValue = getProcessingValue(sample);

            if (!isFinite(processingValue)) {
                continue;
            }

            Instant time = sample.timestamp() != null
                    ? sample.timestamp()
                    : now.minusMillis(
                            (samples.size() - 1L - i)
                                    * DEFAULT_SAMPLE_SPACING_MS);

            PpgReading reading = new PpgReading();

            reading.setSession(session);
            reading.setRecordedAt(time);

            // Primary signal used by existing PPG analysis.
            reading.setRawValue(processingValue);

            // Preserve the original MAX30100 channels independently.
            reading.setIr(
                    isFinite(sample.ir()) ? sample.ir() : null);

            reading.setRed(
                    isFinite(sample.red()) ? sample.red() : null);

            // BVP remains separate from raw RED.
            reading.setBvp(
                    isFinite(sample.bvp()) ? sample.bvp() : null);

            reading.setMotorActiveDuring(
                    !motorCorrelationService
                            .activeMotorsAt(time, events)
                            .isEmpty());

            readings.add(reading);
        }

        return readings;
    }

    private boolean isPlausibleHeartRate(Integer heartRate) {
        return heartRate != null
                && heartRate >= MIN_PLAUSIBLE_HEART_RATE
                && heartRate <= MAX_PLAUSIBLE_HEART_RATE;
    }

    /**
     * Heart rate is not estimated from poor-quality signals.
     */
    private Integer estimateHeartRate(
            List<PpgReading> readings,
            List<Double> validValues,
            SignalQuality quality) {

        if (quality == SignalQuality.POOR) {
            return null;
        }

        List<Instant> times = readings.stream()
                .map(PpgReading::getRecordedAt)
                .toList();

        double sampleRate =
                ppgProcessingService.estimateSampleRate(times);

        return ppgProcessingService.estimateHeartRate(
                validValues,
                sampleRate);
    }

    private LiveMonitoringDTO buildLiveResponse(
            Session session,
            List<PpgReading> readings,
            List<Double> validValues,
            SignalQuality quality,
            Integer heartRate,
            boolean estimated,
            Map<MotorZone, MotorEvent> activeMotors,
            MotorCorrelationService.InterferenceAssessment interference,
            Instant lastTime) {

        // Only actual BVP values are included here.
        List<Double> bvp = readings.stream()
                .map(PpgReading::getBvp)
                .filter(v -> v != null)
                .toList();

        /*
         * Preserve IR and RED independently.
         * These lists retain sample alignment with the readings list.
         * Null means that channel was not supplied for that sample.
         */
        List<Double> ir = readings.stream()
                .map(PpgReading::getIr)
                .toList();

        List<Double> red = readings.stream()
                .map(PpgReading::getRed)
                .toList();

        List<MotorStateDTO> motorStates = new ArrayList<>();

        // Always report all motor zones.
        for (MotorZone zone : MotorZone.values()) {

            MotorEvent event = activeMotors.get(zone);

            motorStates.add(event == null
                    ? new MotorStateDTO(
                            zone, false, 0, null, lastTime)
                    : new MotorStateDTO(
                            zone,
                            true,
                            event.getPwmDuty(),
                            event.getRhythm(),
                            event.getEventTime()));
        }

        long duration = Math.max(
                0,
                Duration.between(
                        session.getStartTime(),
                        lastTime).getSeconds());

                // 6. Generate a conservative, rule-based recommendation.
        String recommendationStatus;
        String recommendationMessage;
        String recommendedIntensity = null;
        String recommendationReason;


if (quality == SignalQuality.POOR) {

    recommendationStatus = "WAIT";
    recommendationMessage =
            "PPG signal quality is poor. Adjust the sensor position "
            + "and collect another reading.";

    recommendationReason =
            "Poor signal quality. No intensity recommendation "
            + "can be made.";

} else if (quality == SignalQuality.MODERATE) {

    recommendationStatus = "WAIT";
    recommendationMessage =
            "Signal quality is moderate. Continue monitoring "
            + "before making any intensity changes.";

    recommendationReason =
            "Signal contains inconsistencies. More reliable "
            + "readings are needed.";

} else if (interference.interferenceSuspected()) {

    recommendationStatus = "WAIT";
    recommendationMessage =
            "Possible motor interference detected. Wait for a "
            + "motor-off reading before making a recommendation.";

    recommendationReason = interference.note();

} else if (interference.motorActive()
        && interference.variabilityRatio() == null) {

    recommendationStatus = "WAIT";
    recommendationMessage =
            "Motors are active, but a reliable motor-off baseline "
            + "is not available. Collect a motor-off reading first.";

    recommendationReason =
            "Motor interference cannot yet be assessed because "
            + "there is insufficient baseline data.";

} else {

    recommendationStatus = "READY";
    recommendationMessage =
            "Signal quality is good. Maintain your currently "
            + "selected massage intensity.";

    recommendedIntensity = session.getIntensity() == null
            ? null
            : session.getIntensity().name();

    recommendationReason =
            interference.motorActive()
                    ? "Good signal quality. Motor-off baseline is available "
                      + "and no significant interference was detected. "
                      + "No intensity increase is suggested."
                    : "Good signal quality with no motor activity. "
                      + "No intensity increase is suggested.";
}


        return new LiveMonitoringDTO(
                session.getId(),
                validValues,
                bvp,
                heartRate,
                estimated,
                quality.name().toLowerCase(),
                motorStates,
                interference.interferenceSuspected(),
                interference.note(),
                ppgProcessingService.derivePulse(validValues),
                duration,
                lastTime,
                DATA_NOTE,
                ir,
                red,
                recommendationStatus,
                recommendationMessage,
                recommendedIntensity,
                recommendationReason);
    }
}
