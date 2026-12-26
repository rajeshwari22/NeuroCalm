
package com.neurocalm.websocket;

import com.neurocalm.config.JwtWebSocketHandshakeInterceptor;

import java.util.HashMap;
import java.util.Map;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;

import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.Mockito.*;

@ExtendWith(MockitoExtension.class)
class MonitoringWebSocketHandlerTest {

    private static final Long USER_ONE = 7L;
    private static final Long USER_TWO = 99L;

    @Mock
    private WebSocketSession userOneSession;

    @Mock
    private WebSocketSession userTwoSession;

    private MonitoringWebSocketHandler handler;

    @BeforeEach
    void setUp() {

        handler = new MonitoringWebSocketHandler();

        Map<String, Object> userOneAttributes = new HashMap<>();
        userOneAttributes.put(
                JwtWebSocketHandshakeInterceptor.USER_ID_ATTRIBUTE,
                USER_ONE
        );

        Map<String, Object> userTwoAttributes = new HashMap<>();
        userTwoAttributes.put(
                JwtWebSocketHandshakeInterceptor.USER_ID_ATTRIBUTE,
                USER_TWO
        );

        lenient().when(userOneSession.getAttributes())
                .thenReturn(userOneAttributes);

        lenient().when(userTwoSession.getAttributes())
                .thenReturn(userTwoAttributes);

        lenient().when(userOneSession.isOpen()).thenReturn(true);
        lenient().when(userTwoSession.isOpen()).thenReturn(true);
    }

    @Test
    void broadcast_sendsMessageOnlyToMatchingUser() throws Exception {

        handler.afterConnectionEstablished(userOneSession);
        handler.afterConnectionEstablished(userTwoSession);

        String message = "{\"sessionId\":1,\"heartRate\":72}";

        handler.broadcast(USER_ONE, message);

        verify(userOneSession, times(1))
                .sendMessage(argThat(
                        msg -> msg.getPayload().equals(message)
                ));

        verify(userTwoSession, never())
                .sendMessage(any(TextMessage.class));
    }

    @Test
    void broadcast_sendsMessageToAllConnectionsOfSameUser()
            throws Exception {

        WebSocketSession secondUserOneSession =
                mock(WebSocketSession.class);

        Map<String, Object> attributes = new HashMap<>();
        attributes.put(
                JwtWebSocketHandshakeInterceptor.USER_ID_ATTRIBUTE,
                USER_ONE
        );

        when(secondUserOneSession.getAttributes())
                .thenReturn(attributes);

        when(secondUserOneSession.isOpen()).thenReturn(true);

        handler.afterConnectionEstablished(userOneSession);
        handler.afterConnectionEstablished(secondUserOneSession);
        handler.afterConnectionEstablished(userTwoSession);

        handler.broadcast(USER_ONE, "{\"heartRate\":80}");

        verify(userOneSession, times(1))
                .sendMessage(any(TextMessage.class));

        verify(secondUserOneSession, times(1))
                .sendMessage(any(TextMessage.class));

        verify(userTwoSession, never())
                .sendMessage(any(TextMessage.class));
    }

    @Test
    void connectionWithoutAuthenticatedUserIsRejected()
            throws Exception {

        WebSocketSession unauthenticatedSession =
                mock(WebSocketSession.class);

        when(unauthenticatedSession.getAttributes())
                .thenReturn(new HashMap<>());

        handler.afterConnectionEstablished(unauthenticatedSession);

        verify(unauthenticatedSession)
                .close(CloseStatus.NOT_ACCEPTABLE);

        assertEquals(0, handler.connectedClientCount());
    }

    @Test
    void broadcastWithInvalidUserIdSendsNothing() throws Exception {

        handler.afterConnectionEstablished(userOneSession);

        handler.broadcast(null, "{\"heartRate\":72}");

        verify(userOneSession, never())
                .sendMessage(any(TextMessage.class));
    }

    @Test
    void disconnectedClientIsRemovedDuringBroadcast()
            throws Exception {

        handler.afterConnectionEstablished(userOneSession);

        when(userOneSession.isOpen()).thenReturn(false);

        handler.broadcast(USER_ONE, "{\"heartRate\":72}");

        verify(userOneSession, never())
                .sendMessage(any(TextMessage.class));

        assertEquals(0, handler.connectedClientCount());
    }
}
