
package com.neurocalm.dto;

import java.time.Instant;
import java.util.List;

/**
 * Sent over WebSocket after every telemetry batch.
 *
 * MEASURED:
 * - ir: raw infrared readings from MAX30100.
 * - red: raw red-light readings from MAX30100.
 * - ppg: primary PPG processing signal (IR when available).
 * - bvp: optional processed BVP readings, never raw RED.
 *
 * heartRate:
 * - Measured when heartRateEstimated=false.
 * - Estimated when heartRateEstimated=true.
 *
 * DERIVED:
 * - derivedPulse: PPG signal with its average removed.
 *
 * quality uses lowercase values: good, moderate, poor.
 *
 * Sensor readings and derived metrics are not clinically validated.
 */
public record LiveMonitoringDTO(
        Long sessionId,
        List<Double> ppg,
        List<Double> bvp,
        Integer heartRate,
        boolean heartRateEstimated,
        String quality,
        List<MotorStateDTO> motors,
        boolean motorInterferenceSuspected,
        String motorInterferenceNote,
        List<Double> derivedPulse,
        long sessionDurationSeconds,
        Instant timestamp,
        String dataNote,
                List<Double> ir,
        List<Double> red,

        // Rule-based wellness recommendation.
        String recommendationStatus,
        String recommendationMessage,
        String recommendedIntensity,
        String recommendationReason) {
}
