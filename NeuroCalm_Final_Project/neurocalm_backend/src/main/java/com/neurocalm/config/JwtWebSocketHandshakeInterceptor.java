
package com.neurocalm.config;

import com.neurocalm.service.JwtService;

import java.util.Map;

import org.springframework.http.HttpHeaders;
import org.springframework.http.server.ServerHttpRequest;
import org.springframework.http.server.ServerHttpResponse;
import org.springframework.stereotype.Component;
import org.springframework.web.socket.WebSocketHandler;
import org.springframework.web.socket.server.HandshakeInterceptor;

/**
 * Validates the JWT before allowing a WebSocket connection.
 * Stores the authenticated user ID in the WebSocket session.
 */
@Component
public class JwtWebSocketHandshakeInterceptor implements HandshakeInterceptor {

    public static final String USER_ID_ATTRIBUTE = "authenticatedUserId";

    private final JwtService jwtService;

    public JwtWebSocketHandshakeInterceptor(JwtService jwtService) {
        this.jwtService = jwtService;
    }

    @Override
    public boolean beforeHandshake(
            ServerHttpRequest request,
            ServerHttpResponse response,
            WebSocketHandler wsHandler,
            Map<String, Object> attributes) {

        String authorization = request.getHeaders()
                .getFirst(HttpHeaders.AUTHORIZATION);

        if (authorization == null
                || !authorization.regionMatches(
                        true, 0, "Bearer ", 0, 7)) {
            return false;
        }

        String token = authorization.substring(7).trim();

        if (token.isEmpty() || !jwtService.isTokenValid(token)) {
            return false;
        }

        try {
            Long userId = jwtService.extractUserId(token);

            if (userId == null || userId <= 0) {
                return false;
            }

            attributes.put(USER_ID_ATTRIBUTE, userId);
            return true;

        } catch (Exception exception) {
            return false;
        }
    }

    @Override
    public void afterHandshake(
            ServerHttpRequest request,
            ServerHttpResponse response,
            WebSocketHandler wsHandler,
            Exception exception) {
        // No additional action required.
    }
}
