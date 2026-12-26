
package com.neurocalm;

import static org.junit.jupiter.api.Assertions.*;

import com.neurocalm.enums.SignalQuality;
import com.neurocalm.service.PpgProcessingService;
import com.neurocalm.service.SignalQualityService;

import java.util.ArrayList;
import java.util.List;

import org.junit.jupiter.api.Test;

class SignalQualityServiceTest {

    private final SignalQualityService service =
            new SignalQualityService(new PpgProcessingService());

    private List<Double> cleanSignal() {
        List<Double> samples = new ArrayList<>();

        for (int i = 0; i < 100; i++) {
            samples.add(1000.0 + 100.0 *
                    Math.sin(2 * Math.PI * i / 25.0));
        }

        return samples;
    }

    @Test
    void cleanSignalWithoutMotor_shouldBeGood() {
        assertEquals(
                SignalQuality.GOOD,
                service.assess(cleanSignal(), false)
        );
    }

    @Test
    void flatSignal_shouldBePoor() {
        List<Double> samples = new ArrayList<>();

        for (int i = 0; i < 100; i++) {
            samples.add(1000.0);
        }

        assertEquals(
                SignalQuality.POOR,
                service.assess(samples, false)
        );
    }

    @Test
    void insufficientSamples_shouldBePoor() {
        assertEquals(
                SignalQuality.POOR,
                service.assess(List.of(100.0, 110.0, 105.0), false)
        );
    }

    @Test
    void cleanSignalWithMotor_shouldRemainGood() {
        assertEquals(
                SignalQuality.GOOD,
                service.assess(cleanSignal(), true)
        );
    }

    @Test
    void signalWithManyInvalidSamples_shouldBePoor() {
        List<Double> samples = cleanSignal();

        for (int i = 0; i < 40; i++) {
            samples.set(i, Double.NaN);
        }

        assertEquals(
                SignalQuality.POOR,
                service.assess(samples, false)
        );
    }
}
