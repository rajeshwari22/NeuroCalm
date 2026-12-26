
package com.neurocalm.websocket;

import com.neurocalm.config.JwtWebSocketHandshakeInterceptor;

import java.io.IOException;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArraySet;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;
import org.springframework.web.socket.handler.TextWebSocketHandler;

@Component
public class MonitoringWebSocketHandler extends TextWebSocketHandler {

    private static final Logger log =
            LoggerFactory.getLogger(MonitoringWebSocketHandler.class);

    private final Set<WebSocketSession> clients =
            new CopyOnWriteArraySet<>();

    @Override
    public void afterConnectionEstablished(WebSocketSession session)
            throws Exception {

        Object authenticatedUserId = session.getAttributes().get(
                JwtWebSocketHandshakeInterceptor.USER_ID_ATTRIBUTE);

        if (!(authenticatedUserId instanceof Long userId)
                || userId <= 0) {

            log.warn("Rejecting WebSocket connection without valid user ID");
            session.close(CloseStatus.NOT_ACCEPTABLE);
            return;
        }

        clients.add(session);

        log.info(
                "Monitoring client connected: user={}, session={}",
                userId,
                session.getId()
        );
    }

    @Override
    public void afterConnectionClosed(
            WebSocketSession session,
            CloseStatus status) {

        clients.remove(session);

        log.info(
                "Monitoring client disconnected: {}",
                session.getId()
        );
    }

    @Override
    public void handleTransportError(
            WebSocketSession session,
            Throwable exception) {

        clients.remove(session);

        log.warn(
                "WebSocket transport error for {}: {}",
                session.getId(),
                exception.getMessage()
        );
    }

    /**
     * Sends telemetry only to connections belonging
     * to the specified authenticated user.
     */
    public void broadcast(Long userId, String json) {

        if (userId == null || userId <= 0 || json == null) {
            return;
        }

        TextMessage message = new TextMessage(json);

        for (WebSocketSession client : clients) {

            if (!client.isOpen()) {
                clients.remove(client);
                continue;
            }

            Object connectedUserId = client.getAttributes().get(
                    JwtWebSocketHandshakeInterceptor.USER_ID_ATTRIBUTE);

            if (!userId.equals(connectedUserId)) {
                continue;
            }

            try {
                synchronized (client) {
                    client.sendMessage(message);
                }

            } catch (IOException e) {

                log.warn(
                        "Could not send to client {}: {}",
                        client.getId(),
                        e.getMessage()
                );

                clients.remove(client);
            }
        }
    }

    public int connectedClientCount() {
        return clients.size();
    }
}
