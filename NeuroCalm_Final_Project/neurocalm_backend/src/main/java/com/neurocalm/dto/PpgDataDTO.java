
package com.neurocalm.dto;

import java.time.Instant;

/**
 * One PPG sample received from the MAX30100 through Flutter.
 *
 * ir    - raw infrared sensor reading.
 * red   - raw red-light sensor reading.
 * value - legacy raw PPG field, retained for backward compatibility.
 * bvp   - optional processed BVP value; not populated from raw RED data.
 *
 * The backend stores IR and RED independently.
 * It must not treat raw RED values as BVP.
 */
public record PpgDataDTO(
        Instant timestamp,
        Double value,
        Double bvp,
        Double ir,
        Double red) {
}
