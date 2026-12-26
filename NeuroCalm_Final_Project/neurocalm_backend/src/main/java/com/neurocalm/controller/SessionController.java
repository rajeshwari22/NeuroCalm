package com.neurocalm.controller;

import com.neurocalm.dto.SessionEndDTO;
import com.neurocalm.dto.SessionResponseDTO;
import com.neurocalm.dto.SessionStartDTO;
import com.neurocalm.service.SessionService;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/sessions")
public class SessionController {
    private final SessionService sessionService;

    public SessionController(SessionService sessionService) {
        this.sessionService = sessionService;
    }

    @PostMapping("/start")
    public ResponseEntity<SessionResponseDTO> start(
            @Valid @RequestBody SessionStartDTO request,
            Authentication authentication) {
        Long ownerId = (Long) authentication.getPrincipal();
        SessionStartDTO ownedRequest = new SessionStartDTO(
                ownerId, request.intensity(), request.rhythm(), request.zone());
        return ResponseEntity.status(HttpStatus.CREATED)
                .body(sessionService.startSession(ownedRequest));
    }

    @PostMapping("/{sessionId}/end")
    public ResponseEntity<SessionResponseDTO> end(
            @PathVariable Long sessionId,
            @RequestBody(required = false) SessionEndDTO request,
            Authentication authentication) {
        return ResponseEntity.ok(sessionService.endSession(
                sessionId, request, (Long) authentication.getPrincipal()));
    }

    @GetMapping("/{sessionId}")
    public ResponseEntity<SessionResponseDTO> get(
            @PathVariable Long sessionId,
            Authentication authentication) {
        return ResponseEntity.ok(sessionService.getSession(
                sessionId, (Long) authentication.getPrincipal()));
    }
}
