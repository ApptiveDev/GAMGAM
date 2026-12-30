package com.gamgam.backend.poke.repository;

import com.gamgam.backend.poke.entity.PokeNotification;
import jakarta.persistence.LockModeType;
import java.time.Instant;
import java.util.List;
import java.util.Optional;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;

public interface PokeNotificationRepository extends JpaRepository<PokeNotification,String> {
    @Query("""
            select max(p.createdAt) from PokeNotification p
            where p.appointmentId = :appointmentId and p.senderId = :senderId
              and p.recipientId = :recipientId and p.replyToId is null
            """)
    Optional<Instant> findLastPokeAt(String appointmentId, String senderId, String recipientId);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    Optional<PokeNotification> findByIdAndRecipientId(String id, String recipientId);

    Optional<PokeNotification> findByReplyToId(String replyToId);

    List<PokeNotification> findTop100ByRecipientIdOrderByCreatedAtDesc(String recipientId);
}
