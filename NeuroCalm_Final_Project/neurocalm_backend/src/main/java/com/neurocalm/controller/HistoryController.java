package com.neurocalm.controller;

import com.neurocalm.dto.SessionDetailDTO;
import com.neurocalm.dto.SessionResponseDTO;
import com.neurocalm.service.HistoryService;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/history")
public class HistoryController {
    private final HistoryService historyService;

    public HistoryController(HistoryService historyService) {
        this.historyService = historyService;
    }

    @GetMapping
    public ResponseEntity<List<SessionResponseDTO>> getMyHistory(Authentication authentication) {
        Long userId = (Long) authentication.getPrincipal();
        return ResponseEntity.ok(historyService.getUserHistory(userId));
    }

    @GetMapping("/{userId}")
    public ResponseEntity<List<SessionResponseDTO>> getHistory(
            @PathVariable Long userId, Authentication authentication) {
        if (!userId.equals(authentication.getPrincipal())) {
            return ResponseEntity.status(HttpStatus.FORBIDDEN).build();
        }
        return ResponseEntity.ok(historyService.getUserHistory(userId));
    }

    @GetMapping("/{userId}/{sessionId}")
    public ResponseEntity<SessionDetailDTO> getSessionDetail(
            @PathVariable Long userId, @PathVariable Long sessionId,
            Authentication authentication) {
        if (!userId.equals(authentication.getPrincipal())) {
            return ResponseEntity.status(HttpStatus.FORBIDDEN).build();
        }
        return ResponseEntity.ok(historyService.getUserSessionDetail(userId, sessionId));
    }
}
