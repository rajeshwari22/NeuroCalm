
package com.neurocalm.config;

import com.neurocalm.service.JwtService;

import java.util.HashMap;
import java.util.Map;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;

import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import org.springframework.http.HttpHeaders;
import org.springframework.http.server.ServerHttpRequest;
import org.springframework.http.server.ServerHttpResponse;
import org.springframework.web.socket.WebSocketHandler;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

@ExtendWith(MockitoExtension.class)
class JwtWebSocketHandshakeInterceptorTest {

    private static final Long USER_ID = 7L;

    @Mock
    private JwtService jwtService;

    @Mock
    private ServerHttpRequest request;

    @Mock
    private ServerHttpResponse response;

    @Mock
    private WebSocketHandler webSocketHandler;

    private JwtWebSocketHandshakeInterceptor interceptor;

    private HttpHeaders headers;

    @BeforeEach
    void setUp() {

        interceptor = new JwtWebSocketHandshakeInterceptor(jwtService);
        headers = new HttpHeaders();

        when(request.getHeaders()).thenReturn(headers);
    }

    @Test
    void missingAuthorizationHeaderIsRejected() throws Exception {

        Map<String, Object> attributes = new HashMap<>();

        boolean result = interceptor.beforeHandshake(
                request,
                response,
                webSocketHandler,
                attributes
        );

        assertFalse(result);
        assertFalse(
                attributes.containsKey(
                        JwtWebSocketHandshakeInterceptor.USER_ID_ATTRIBUTE
                )
        );

        verifyNoInteractions(jwtService);
    }

    @Test
    void nonBearerAuthorizationHeaderIsRejected() throws Exception {

        headers.set(HttpHeaders.AUTHORIZATION, "Basic some-token");

        Map<String, Object> attributes = new HashMap<>();

        boolean result = interceptor.beforeHandshake(
                request,
                response,
                webSocketHandler,
                attributes
        );

        assertFalse(result);
        verifyNoInteractions(jwtService);
    }

    @Test
    void invalidTokenIsRejected() throws Exception {

        headers.set(HttpHeaders.AUTHORIZATION, "Bearer invalid-token");

        when(jwtService.isTokenValid("invalid-token"))
                .thenReturn(false);

        Map<String, Object> attributes = new HashMap<>();

        boolean result = interceptor.beforeHandshake(
                request,
                response,
                webSocketHandler,
                attributes
        );

        assertFalse(result);

        verify(jwtService).isTokenValid("invalid-token");
        verify(jwtService, never()).extractUserId(anyString());
    }

    @Test
    void expiredTokenIsRejected() throws Exception {

        headers.set(HttpHeaders.AUTHORIZATION, "Bearer expired-token");

        when(jwtService.isTokenValid("expired-token"))
                .thenReturn(false);

        Map<String, Object> attributes = new HashMap<>();

        boolean result = interceptor.beforeHandshake(
                request,
                response,
                webSocketHandler,
                attributes
        );

        assertFalse(result);

        verify(jwtService).isTokenValid("expired-token");
        verify(jwtService, never()).extractUserId(anyString());
    }

    @Test
    void validTokenIsAcceptedAndUserIdIsStored() throws Exception {

        headers.set(HttpHeaders.AUTHORIZATION, "Bearer valid-token");

        when(jwtService.isTokenValid("valid-token"))
                .thenReturn(true);

        when(jwtService.extractUserId("valid-token"))
                .thenReturn(USER_ID);

        Map<String, Object> attributes = new HashMap<>();

        boolean result = interceptor.beforeHandshake(
                request,
                response,
                webSocketHandler,
                attributes
        );

        assertTrue(result);

        assertEquals(
                USER_ID,
                attributes.get(
                        JwtWebSocketHandshakeInterceptor.USER_ID_ATTRIBUTE
                )
        );

        verify(jwtService).isTokenValid("valid-token");
        verify(jwtService).extractUserId("valid-token");
    }
}
