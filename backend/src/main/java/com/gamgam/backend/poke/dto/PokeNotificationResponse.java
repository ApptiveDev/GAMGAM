package com.gamgam.backend.poke.dto;

import com.gamgam.backend.poke.entity.PokeNotification;
import java.time.Instant;

public record PokeNotificationResponse(
        String id, String appointmentId, String senderId, String recipientId, Instant createdAt, Instant readAt) {
    public static PokeNotificationResponse from(PokeNotification notification) {
        return new PokeNotificationResponse(
                notification.getId(), notification.getAppointmentId(), notification.getSenderId(),
                notification.getRecipientId(), notification.getCreatedAt(), notification.getReadAt());
    }
}
