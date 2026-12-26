
package com.neurocalm.dto;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import java.util.List;

/**
 * Body of POST /api/telemetry.
 *
 * Each PPG sample can contain:
 * - ir: raw infrared sensor reading
 * - red: raw red-light sensor reading
 * - timestamp: sample timestamp
 *
 * Legacy value and bvp fields are retained for backward compatibility.
 * Motors and heartRate are optional.
 */
public record TelemetryRequest(
        @NotNull Long sessionId,
        @NotEmpty List<@Valid PpgDataDTO> ppg,
        List<@Valid MotorStateDTO> motors,
        Integer heartRate) {
}
