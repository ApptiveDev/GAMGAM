package com.gamgam.backend.poke.repository;

import com.gamgam.backend.poke.entity.PokeNotification;
import java.util.List;
import java.util.Optional;
import org.springframework.data.jpa.repository.JpaRepository;

public interface PokeNotificationRepository extends JpaRepository<PokeNotification,String> {
    Optional<PokeNotification> findFirstByAppointmentIdAndSenderIdAndRecipientIdOrderByCreatedAtDesc(String appointmentId,String senderId,String recipientId);
    List<PokeNotification> findTop100ByRecipientIdOrderByCreatedAtDesc(String recipientId);
}
