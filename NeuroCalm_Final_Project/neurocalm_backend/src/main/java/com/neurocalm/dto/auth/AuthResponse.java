package com.neurocalm.dto.auth;

public record AuthResponse(
        Long userId,
        String name,
        String email,
        String accessToken,
        String tokenType
) {
}