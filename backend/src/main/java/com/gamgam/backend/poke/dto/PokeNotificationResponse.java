package com.gamgam.backend.poke.dto;

import com.gamgam.backend.poke.entity.PokeNotification;
import com.gamgam.backend.poke.vo.NoteCard;
import com.gamgam.backend.poke.vo.PlacedSticker;
import java.time.Instant;
import java.util.List;

public record PokeNotificationResponse(
        String id, String appointmentId, String senderId, String recipientId, Instant createdAt, Instant readAt,
        NoteCard card, String text, List<PlacedSticker> stickers) {
    public static PokeNotificationResponse from(PokeNotification notification) {
        return new PokeNotificationResponse(
                notification.getId(), notification.getAppointmentId(), notification.getSenderId(),
                notification.getRecipientId(), notification.getCreatedAt(), notification.getReadAt(),
                notification.getCard(), notification.getText(), notification.getStickers());
    }
}
