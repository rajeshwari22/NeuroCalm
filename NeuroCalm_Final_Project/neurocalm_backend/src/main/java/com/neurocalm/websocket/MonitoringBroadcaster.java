
package com.neurocalm.websocket;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.neurocalm.dto.LiveMonitoringDTO;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

@Component
public class MonitoringBroadcaster {

    private static final Logger log =
            LoggerFactory.getLogger(MonitoringBroadcaster.class);

    private final ObjectMapper objectMapper;
    private final MonitoringWebSocketHandler handler;

    public MonitoringBroadcaster(
            ObjectMapper objectMapper,
            MonitoringWebSocketHandler handler) {

        this.objectMapper = objectMapper;
        this.handler = handler;
    }

    /**
     * Broadcasts telemetry only to connections belonging
     * to the authenticated session owner.
     */
    public void broadcast(Long userId, LiveMonitoringDTO data) {

        if (userId == null || userId <= 0 || data == null) {
            return;
        }

        try {
            String json = objectMapper.writeValueAsString(data);
            handler.broadcast(userId, json);

        } catch (Exception e) {
            // A broadcast problem must never make telemetry processing fail.
            log.warn("Live broadcast failed: {}", e.getMessage());
        }
    }
}
