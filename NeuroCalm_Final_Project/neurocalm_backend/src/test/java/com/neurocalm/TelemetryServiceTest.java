
package com.neurocalm;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.neurocalm.dto.LiveMonitoringDTO;
import com.neurocalm.dto.MotorStateDTO;
import com.neurocalm.dto.PpgDataDTO;
import com.neurocalm.dto.TelemetryRequest;
import com.neurocalm.enums.ActivityType;
import com.neurocalm.enums.MotorZone;
import com.neurocalm.enums.MassageIntensity;
import com.neurocalm.enums.SessionStatus;
import com.neurocalm.exception.InvalidTelemetryException;
import com.neurocalm.exception.ResourceNotFoundException;
import com.neurocalm.model.MotorEvent;
import com.neurocalm.model.PpgReading;
import com.neurocalm.model.Session;
import com.neurocalm.repository.MotorEventRepository;
import com.neurocalm.repository.PpgReadingRepository;
import com.neurocalm.repository.SessionRepository;
import com.neurocalm.repository.SessionSummaryRepository;
import com.neurocalm.service.MotorCorrelationService;
import com.neurocalm.service.PpgProcessingService;
import com.neurocalm.service.SignalQualityService;
import com.neurocalm.service.TelemetryService;
import com.neurocalm.websocket.MonitoringBroadcaster;

import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Optional;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Captor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

@ExtendWith(MockitoExtension.class)
class TelemetryServiceTest {

    @Mock
    private SessionRepository sessionRepository;

    @Mock
    private PpgReadingRepository ppgReadingRepository;

    @Mock
    private MotorEventRepository motorEventRepository;

    @Mock
    private SessionSummaryRepository summaryRepository;

    @Mock
    private MonitoringBroadcaster broadcaster;

    @Captor
    private ArgumentCaptor<List<PpgReading>> readingsCaptor;

    @Captor
    private ArgumentCaptor<List<MotorEvent>> eventsCaptor;

    private TelemetryService service;
    private Session session;

    private final Instant start = Instant.now().minusSeconds(20);

    @BeforeEach
    void setUp() {

        PpgProcessingService ppg = new PpgProcessingService();

        service = new TelemetryService(
                sessionRepository,
                ppgReadingRepository,
                motorEventRepository,
                summaryRepository,
                ppg,
                new SignalQualityService(ppg),
                new MotorCorrelationService(ppg),
                broadcaster
        );

        session = new Session();
        session.setId(1L);
        session.setStatus(SessionStatus.ACTIVE);
        session.setIntensity(MassageIntensity.MEDIUM);
        session.setStartTime(Instant.now().minusSeconds(60));
    }

    /**
     * 10 seconds of a 72 bpm pulse sampled at 25 Hz.
     *
     * Uses the legacy value field to verify backward compatibility.
     */
    private List<PpgDataDTO> pulseSamples() {

        List<PpgDataDTO> samples = new ArrayList<>();

        for (int i = 0; i < 250; i++) {

            double value =
                    100 + 20 * Math.sin(2 * Math.PI * 1.2 * i / 25.0);

            samples.add(new PpgDataDTO(
                    start.plusMillis(i * 40L),
                    value,
                    0.1,
                    null,
                    null
            ));
        }

        return samples;
    }

    /**
     * 10 seconds of MAX30100-style samples.
     *
     * IR contains the pulse waveform.
     * RED is stored independently.
     */
    private List<PpgDataDTO> max30100Samples() {

        List<PpgDataDTO> samples = new ArrayList<>();

        for (int i = 0; i < 250; i++) {

            double ir =
                    10000 + 1000 * Math.sin(2 * Math.PI * 1.2 * i / 25.0);

            double red =
                    8000 + 500 * Math.sin(2 * Math.PI * 1.2 * i / 25.0);

            samples.add(new PpgDataDTO(
                    start.plusMillis(i * 40L),
                    null,
                    null,
                    ir,
                    red
            ));
        }

        return samples;
    }


private List<PpgReading> baselineSamples(double amplitude) {

    List<PpgReading> samples = new ArrayList<>();

    for (int i = 0; i < 250; i++) {

        PpgReading reading = new PpgReading();

        reading.setRawValue(
                100 + amplitude
                        * Math.sin(2 * Math.PI * 1.2 * i / 25.0)
        );

        reading.setMotorActiveDuring(false);

        samples.add(reading);
    }

    return samples;
}

    private void sessionExists() {
        when(sessionRepository.findById(1L))
                .thenReturn(Optional.of(session));
    }

    @Test
    void processTelemetry_storesRawReadingsEstimatesHeartRateAndBroadcasts() {

        sessionExists();

        LiveMonitoringDTO live = service.processTelemetry(
                new TelemetryRequest(1L, pulseSamples(), null, null)
        );

        verify(ppgReadingRepository).saveAll(readingsCaptor.capture());

        assertEquals(250, readingsCaptor.getValue().size());

        assertEquals(
                100.0,
                readingsCaptor.getValue().get(0).getRawValue(),
                1e-9
        );

        assertEquals("good", live.quality());
        assertTrue(live.heartRateEstimated());
        assertEquals(72, live.heartRate(), 6);
        assertEquals(250, live.ppg().size());
        assertEquals(250, live.bvp().size());
        assertEquals(3, live.motors().size());
        assertFalse(live.motorInterferenceSuspected());

        verify(broadcaster).broadcast(null, live);
    }

    @Test
    void processTelemetry_storesMax30100IrAndRedIndependently() {

        sessionExists();

        LiveMonitoringDTO live = service.processTelemetry(
                new TelemetryRequest(1L, max30100Samples(), null, null)
        );

        verify(ppgReadingRepository).saveAll(readingsCaptor.capture());

        List<PpgReading> readings = readingsCaptor.getValue();

        assertEquals(250, readings.size());

        PpgReading first = readings.get(0);

        assertEquals(10000.0, first.getIr(), 1e-9);
        assertEquals(8000.0, first.getRed(), 1e-9);

        // IR is the primary processing signal.
        assertEquals(10000.0, first.getRawValue(), 1e-9);

        // Raw RED must not be stored as BVP.
        assertNull(first.getBvp());

        assertEquals(250, live.ppg().size());

        verify(broadcaster).broadcast(null, live);
    }

    @Test
    void processTelemetry_usesDeviceHeartRateWhenProvided() {

        sessionExists();

        LiveMonitoringDTO live = service.processTelemetry(
                new TelemetryRequest(1L, pulseSamples(), null, 80)
        );

        assertEquals(80, live.heartRate().intValue());
        assertFalse(live.heartRateEstimated());
    }

    @Test
    void processTelemetry_motorOnIsStoredAndReadingsAreFlagged() {

        sessionExists();

        List<MotorStateDTO> motors = List.of(
                new MotorStateDTO(
                        MotorZone.LEFT,
                        true,
                        60,
                        "wave",
                        start
                )
        );

        LiveMonitoringDTO live = service.processTelemetry(
                new TelemetryRequest(1L, pulseSamples(), motors, null)
        );

        verify(motorEventRepository).saveAll(eventsCaptor.capture());

        assertEquals(1, eventsCaptor.getValue().size());

        assertEquals(
                ActivityType.MOTOR_ON,
                eventsCaptor.getValue().get(0).getActivityType()
        );

        assertEquals(60, eventsCaptor.getValue().get(0).getPwmDuty());

        verify(ppgReadingRepository).saveAll(readingsCaptor.capture());

        assertTrue(
                readingsCaptor.getValue()
                        .stream()
                        .allMatch(PpgReading::isMotorActiveDuring)
        );

        MotorStateDTO left = live.motors().get(0);

        assertEquals(MotorZone.LEFT, left.zone());
        assertTrue(left.active());
        assertEquals(60, left.pwmDuty());
    }

    @Test
    void processTelemetry_motorOffWithoutPreviousOnCreatesNoEvent() {

        sessionExists();

        List<MotorStateDTO> motors = List.of(
                new MotorStateDTO(
                        MotorZone.RIGHT,
                        false,
                        0,
                        null,
                        start
                )
        );

        service.processTelemetry(
                new TelemetryRequest(1L, pulseSamples(), motors, null)
        );

        verify(motorEventRepository, never()).saveAll(any());
    }

    @Test
    void processTelemetry_invalidSamplesAreSkippedNotStored() {

        sessionExists();

        List<PpgDataDTO> samples =
                new ArrayList<>(pulseSamples());

        samples.set(
                3,
                new PpgDataDTO(start, null, null, null, null)
        );

        samples.set(
                4,
                new PpgDataDTO(start, Double.NaN, null, null, null)
        );

        service.processTelemetry(
                new TelemetryRequest(1L, samples, null, null)
        );

        verify(ppgReadingRepository).saveAll(readingsCaptor.capture());

        assertEquals(248, readingsCaptor.getValue().size());
    }

    @Test
    void processTelemetry_allInvalidSamplesThrows() {

        sessionExists();

        List<PpgDataDTO> samples = Arrays.asList(
                new PpgDataDTO(start, null, null, null, null),
                new PpgDataDTO(start, null, null, null, null)
        );

        assertThrows(
                InvalidTelemetryException.class,
                () -> service.processTelemetry(
                        new TelemetryRequest(1L, samples, null, null)
                )
        );
    }

    @Test
    void processTelemetry_unknownSessionThrowsNotFound() {

        when(sessionRepository.findById(1L))
                .thenReturn(Optional.empty());

        assertThrows(
                ResourceNotFoundException.class,
                () -> service.processTelemetry(
                        new TelemetryRequest(1L, pulseSamples(), null, null)
                )
        );
    }

    @Test
    void processTelemetry_completedSessionIsRejected() {

        session.setStatus(SessionStatus.COMPLETED);
        sessionExists();

        assertThrows(
                InvalidTelemetryException.class,
                () -> service.processTelemetry(
                        new TelemetryRequest(1L, pulseSamples(), null, null)
                )
        );
    }

    @Test
    void processTelemetry_detectsMotorActivityEvenWhenMotorStopsBeforeBatchEnds() {

        sessionExists();

        Instant motorOn = start;
        Instant motorOff = start.plusSeconds(5);

        List<MotorStateDTO> motors = List.of(
                new MotorStateDTO(
                        MotorZone.LEFT,
                        true,
                        60,
                        "wave",
                        motorOn
                ),
                new MotorStateDTO(
                        MotorZone.LEFT,
                        false,
                        0,
                        "wave",
                        motorOff
                )
        );

        LiveMonitoringDTO live = service.processTelemetry(
                new TelemetryRequest(1L, pulseSamples(), motors, null)
        );

        verify(motorEventRepository).saveAll(eventsCaptor.capture());

        assertEquals(2, eventsCaptor.getValue().size());

        assertEquals(
                ActivityType.MOTOR_ON,
                eventsCaptor.getValue().get(0).getActivityType()
        );

        assertEquals(
                ActivityType.MOTOR_OFF,
                eventsCaptor.getValue().get(1).getActivityType()
        );

        verify(ppgReadingRepository).saveAll(readingsCaptor.capture());

        List<PpgReading> readings = readingsCaptor.getValue();

        assertTrue(
                readings.stream()
                        .anyMatch(PpgReading::isMotorActiveDuring)
        );

        assertTrue(
                readings.stream()
                        .anyMatch(r -> !r.isMotorActiveDuring())
        );

        // Motor has stopped by the end of the batch.
        assertFalse(
                live.motors()
                        .stream()
                        .filter(m -> m.zone() == MotorZone.LEFT)
                        .findFirst()
                        .orElseThrow()
                        .active()
        );

        // The batch-level assessment must still acknowledge motor activity.
        assertTrue(
                live.motorInterferenceNote().contains("Motor active")
        );
}
        @Test
void processTelemetry_goodQualityWithoutInterference_returnsReadyRecommendation() {

    sessionExists();

    LiveMonitoringDTO live = service.processTelemetry(
            new TelemetryRequest(1L, pulseSamples(), null, null)
    );

    assertEquals("good", live.quality());

    assertEquals("READY", live.recommendationStatus());

    assertEquals("MEDIUM", live.recommendedIntensity());

    assertNotNull(live.recommendationMessage());
    assertFalse(live.recommendationMessage().isBlank());

    assertNotNull(live.recommendationReason());
    assertFalse(live.recommendationReason().isBlank());
}

@Test
void processTelemetry_poorSignalQuality_returnsWaitWithoutIntensityRecommendation() {

    sessionExists();

    List<PpgDataDTO> flatSamples = new ArrayList<>();

    for (int i = 0; i < 250; i++) {

        flatSamples.add(new PpgDataDTO(
                start.plusMillis(i * 40L),
                100.0,
                null,
                null,
                null
        ));
    }

    LiveMonitoringDTO live = service.processTelemetry(
            new TelemetryRequest(1L, flatSamples, null, null)
    );

    assertEquals("poor", live.quality());

    assertEquals("WAIT", live.recommendationStatus());

    assertNull(live.recommendedIntensity());

    assertNotNull(live.recommendationMessage());
    assertFalse(live.recommendationMessage().isBlank());
    }

@Test
void processTelemetry_motorActiveWithoutBaseline_returnsWait() {

    sessionExists();

    List<MotorStateDTO> motors = List.of(
            new MotorStateDTO(
                    MotorZone.LEFT,
                    true,
                    60,
                    "wave",
                    start
            )
    );

    LiveMonitoringDTO live = service.processTelemetry(
            new TelemetryRequest(1L, pulseSamples(), motors, null)
    );

    assertEquals("good", live.quality());
    assertFalse(live.motorInterferenceSuspected());
    assertEquals("WAIT", live.recommendationStatus());
    assertNull(live.recommendedIntensity());
}


@Test
void processTelemetry_confirmedMotorInterference_returnsWait() {

    sessionExists();

    when(ppgReadingRepository
            .findTop200BySessionIdAndMotorActiveDuringFalseOrderByRecordedAtDesc(1L))
            .thenReturn(baselineSamples(0.1));

    List<MotorStateDTO> motors = List.of(
            new MotorStateDTO(
                    MotorZone.LEFT,
                    true,
                    60,
                    "wave",
                    start
            )
    );

    LiveMonitoringDTO live = service.processTelemetry(
            new TelemetryRequest(1L, pulseSamples(), motors, null)
    );

    assertEquals("good", live.quality());
    assertTrue(live.motorInterferenceSuspected());
    assertEquals("WAIT", live.recommendationStatus());
    assertNull(live.recommendedIntensity());
}


@Test
void processTelemetry_motorActiveWithBaselineAndNoInterference_returnsReady() {

    sessionExists();

    when(ppgReadingRepository
            .findTop200BySessionIdAndMotorActiveDuringFalseOrderByRecordedAtDesc(1L))
            .thenReturn(baselineSamples(20.0));

    List<MotorStateDTO> motors = List.of(
            new MotorStateDTO(
                    MotorZone.LEFT,
                    true,
                    60,
                    "wave",
                    start
            )
    );

    LiveMonitoringDTO live = service.processTelemetry(
            new TelemetryRequest(1L, pulseSamples(), motors, null)
    );

    assertEquals("good", live.quality());
    assertTrue(live.motorInterferenceSuspected() == false);
    assertEquals("READY", live.recommendationStatus());
    assertEquals("MEDIUM", live.recommendedIntensity());
}

@Test
void processTelemetry_moderateSignalQuality_returnsWaitWithoutIntensityRecommendation() {

    sessionExists();

    List<PpgDataDTO> samples =
            new ArrayList<>(pulseSamples());

    // One missing sample produces one signal-quality penalty.
    samples.set(
            3,
            new PpgDataDTO(start, null, null, null, null)
    );

    LiveMonitoringDTO live = service.processTelemetry(
            new TelemetryRequest(1L, samples, null, null)
    );

    assertEquals("moderate", live.quality());

    assertEquals("WAIT", live.recommendationStatus());

    assertNull(live.recommendedIntensity());

    assertNotNull(live.recommendationMessage());
    assertFalse(live.recommendationMessage().isBlank());

    assertNotNull(live.recommendationReason());
    assertFalse(live.recommendationReason().isBlank());
}

}
