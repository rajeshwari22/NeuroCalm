package com.neurocalm.controller;

import com.neurocalm.dto.LiveMonitoringDTO;
import com.neurocalm.dto.SessionDetailDTO;
import com.neurocalm.dto.TelemetryRequest;
import com.neurocalm.service.TelemetryService;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/telemetry")
public class TelemetryController {
    private final TelemetryService telemetryService;

    public TelemetryController(TelemetryService telemetryService) {
        this.telemetryService = telemetryService;
    }

    @PostMapping
    public ResponseEntity<LiveMonitoringDTO> receiveTelemetry(
            @Valid @RequestBody TelemetryRequest request,
            Authentication authentication) {
        return ResponseEntity.status(HttpStatus.CREATED).body(
                telemetryService.processTelemetry(request, (Long) authentication.getPrincipal()));
    }

    @GetMapping("/{sessionId}")
    public ResponseEntity<SessionDetailDTO> getTelemetry(
            @PathVariable Long sessionId, Authentication authentication) {
        return ResponseEntity.ok(telemetryService.getTelemetry(
                sessionId, (Long) authentication.getPrincipal()));
    }
}
