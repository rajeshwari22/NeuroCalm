
package com.neurocalm.config;

import com.neurocalm.websocket.MonitoringWebSocketHandler;

import org.springframework.context.annotation.Configuration;
import org.springframework.web.socket.config.annotation.EnableWebSocket;
import org.springframework.web.socket.config.annotation.WebSocketConfigurer;
import org.springframework.web.socket.config.annotation.WebSocketHandlerRegistry;

@Configuration
@EnableWebSocket
public class WebSocketConfig implements WebSocketConfigurer {

    private final MonitoringWebSocketHandler monitoringHandler;
    private final JwtWebSocketHandshakeInterceptor handshakeInterceptor;

    public WebSocketConfig(
            MonitoringWebSocketHandler monitoringHandler,
            JwtWebSocketHandshakeInterceptor handshakeInterceptor) {

        this.monitoringHandler = monitoringHandler;
        this.handshakeInterceptor = handshakeInterceptor;
    }

    @Override
    public void registerWebSocketHandlers(WebSocketHandlerRegistry registry) {

        registry.addHandler(monitoringHandler, "/ws/monitoring")
                .addInterceptors(handshakeInterceptor)
                .setAllowedOriginPatterns("*");
    }
}
