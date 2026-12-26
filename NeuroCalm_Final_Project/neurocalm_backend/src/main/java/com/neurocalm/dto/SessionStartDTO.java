package com.neurocalm.dto;

import com.neurocalm.enums.MassageIntensity;

public record SessionStartDTO(Long userId, MassageIntensity intensity, String rhythm, String zone) {
    public SessionStartDTO(Long userId, MassageIntensity intensity, String rhythm) {
        this(userId, intensity, rhythm, "BOTH");
    }
}
