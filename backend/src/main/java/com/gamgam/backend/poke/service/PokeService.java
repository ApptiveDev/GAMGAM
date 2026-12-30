package com.gamgam.backend.poke.service;

import com.gamgam.backend.appointment.repository.AppointmentMemberRepository;
import com.gamgam.backend.appointment.repository.AppointmentRepository;
import com.gamgam.backend.global.exception.BusinessException;
import com.gamgam.backend.global.exception.ErrorCode;
import com.gamgam.backend.poke.dto.PokeNotificationResponse;
import com.gamgam.backend.poke.dto.PokeRequest;
import com.gamgam.backend.poke.entity.PokeNotification;
import com.gamgam.backend.poke.repository.PokeNotificationRepository;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Optional;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
@RequiredArgsConstructor
@Transactional(readOnly = true)
public class PokeService {
    private static final Duration COOLDOWN = Duration.ofMinutes(5);

    private final AppointmentRepository appointments;
    private final AppointmentMemberRepository members;
    private final PokeNotificationRepository pokes;

    @Transactional
    public PokeNotificationResponse poke(String appointmentId, String senderId, String recipientId, PokeRequest request) {
        var appointment = appointments.findByIdForUpdate(appointmentId)
                .orElseThrow(() -> new BusinessException(ErrorCode.APPOINTMENT_NOT_FOUND));
        if (!members.existsByAppointmentIdAndUserId(appointmentId, senderId)) {
            throw new BusinessException(ErrorCode.APPOINTMENT_ACCESS_DENIED);
        }
        if (!appointment.isWithinSharingWindow(Instant.now()) || senderId.equals(recipientId)) {
            throw new BusinessException(ErrorCode.BAD_REQUEST);
        }
        if (!members.existsByAppointmentIdAndUserId(appointmentId, recipientId)) {
            throw new BusinessException(ErrorCode.MEMBER_NOT_FOUND);
        }
        var cooldownEnd = cooldownEndsAt(appointmentId, senderId, recipientId);
        if (cooldownEnd.isPresent() && Instant.now().isBefore(cooldownEnd.get())) {
            throw new BusinessException(ErrorCode.POKE_COOLDOWN);
        }
        // 기존 앱은 요청 본문 없이 콕 찌르기를 전송한다.
        var notification = request == null
                ? new PokeNotification(appointmentId, senderId, recipientId)
                : new PokeNotification(appointmentId, senderId, recipientId,
                        request.card(), request.text(), request.stickers());
        return PokeNotificationResponse.from(pokes.save(notification));
    }

    public Instant nextPokeAt(String appointmentId, String senderId, String recipientId, Instant now) {
        return cooldownEndsAt(appointmentId, senderId, recipientId)
                .filter(end -> end.isAfter(now)).orElse(null);
    }

    private Optional<Instant> cooldownEndsAt(String appointmentId, String senderId, String recipientId) {
        return pokes.findFirstByAppointmentIdAndSenderIdAndRecipientIdOrderByCreatedAtDesc(
                        appointmentId, senderId, recipientId)
                .map(notification -> notification.getCreatedAt().plus(COOLDOWN));
    }

    public List<PokeNotificationResponse> inbox(String userId) {
        return pokes.findTop100ByRecipientIdOrderByCreatedAtDesc(userId).stream()
                .map(PokeNotificationResponse::from).toList();
    }

    @Transactional
    public PokeNotificationResponse read(String userId, String id) {
        var notification = pokes.findById(id)
                .filter(poke -> poke.getRecipientId().equals(userId))
                .orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND));
        notification.markRead();
        return PokeNotificationResponse.from(notification);
    }
}
