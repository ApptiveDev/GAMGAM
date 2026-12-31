package com.gamgam.backend.poke.entity;

import com.gamgam.backend.poke.vo.NoteCard;
import com.gamgam.backend.poke.vo.PlacedSticker;
import com.gamgam.backend.poke.vo.PokeReply;
import com.gamgam.backend.poke.vo.PokeType;
import jakarta.persistence.*;
import java.time.Instant;
import java.util.List;
import lombok.*;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

@Entity @Getter @NoArgsConstructor(access=AccessLevel.PROTECTED)
@Table(name="poke_notifications", indexes={@Index(columnList="recipientId,createdAt"),@Index(columnList="appointmentId,senderId,recipientId,createdAt")})
public class PokeNotification {
    @Id private String id;
    @Column(nullable=false) private String appointmentId;
    @Column(nullable=false) private String senderId;
    @Column(nullable=false) private String recipientId;
    @Column(nullable=false) private Instant createdAt;
    private Instant readAt;
    @Enumerated(EnumType.STRING)
    @Column(length = 20)
    private NoteCard card;
    @Column(name = "note_text", length = 200)
    private String text;
    @JdbcTypeCode(SqlTypes.JSON)
    private List<PlacedSticker> stickers;
    @Column(name = "reply_to_id", unique = true)
    private String replyToId;
    @Enumerated(EnumType.STRING)
    @Column(length = 20)
    private PokeReply reply;

    public PokeNotification(String appointmentId,String senderId,String recipientId) {
        this(appointmentId, senderId, recipientId, null, null, List.of());
    }

    public PokeNotification(String appointmentId, String senderId, String recipientId,
                            NoteCard card, String text, List<PlacedSticker> stickers) {
        this.id=java.util.UUID.randomUUID().toString();
        this.appointmentId=appointmentId;
        this.senderId=senderId;
        this.recipientId=recipientId;
        this.createdAt=Instant.now();
        this.card = card;
        this.text = text;
        this.stickers = List.copyOf(stickers);
    }

    public PokeType getType() {
        return replyToId == null ? PokeType.POKE : PokeType.REPLY;
    }

    public PokeNotification createReply(PokeReply choice) {
        var response = new PokeNotification(appointmentId, recipientId, senderId);
        response.replyToId = id;
        response.reply = choice;
        return response;
    }

    // 쪽지 도입 전에 저장한 알림은 stickers 컬럼이 null이다.
    public List<PlacedSticker> getStickers() {
        return stickers == null ? List.of() : stickers;
    }

    public void markRead() { if(readAt==null) readAt=Instant.now(); }
}
