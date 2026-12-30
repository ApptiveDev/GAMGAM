package com.gamgam.backend.poke.service;

import com.gamgam.backend.appointment.repository.AppointmentMemberRepository;
import com.gamgam.backend.appointment.repository.AppointmentRepository;
import com.gamgam.backend.global.exception.BusinessException;
import com.gamgam.backend.global.exception.ErrorCode;
import com.gamgam.backend.poke.dto.PokeNotificationResponse;
import com.gamgam.backend.poke.dto.PokeRequest;
import com.gamgam.backend.poke.entity.PokeNotification;
import com.gamgam.backend.poke.repository.PokeNotificationRepository;
import com.gamgam.backend.poke.vo.PokeReply;
import com.gamgam.backend.poke.vo.PokeType;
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

    private void requireCanSend(String appointmentId, String senderId, String recipientId) {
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
    }

    @Transactional
    public PokeNotificationResponse poke(String appointmentId, String senderId, String recipientId, PokeRequest request) {
        requireCanSend(appointmentId, senderId, recipientId);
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
        return pokes.findLastPokeAt(appointmentId, senderId, recipientId)
                .map(createdAt -> createdAt.plus(COOLDOWN));
    }

    public List<PokeNotificationResponse> inbox(String userId) {
        return pokes.findTop100ByRecipientIdOrderByCreatedAtDesc(userId).stream()
                .map(PokeNotificationResponse::from).toList();
    }

    @Transactional
    public PokeNotificationResponse read(String userId, String id) {
        var notification = receivedForUpdate(userId, id);
        notification.markRead();
        return PokeNotificationResponse.from(notification);
    }

    @Transactional
    public PokeNotificationResponse reply(String userId, String id, PokeReply choice) {
        // 같은 원본에 동시에 답장해도 알림을 한 번만 생성한다.
        var original = receivedForUpdate(userId, id);
        if (original.getType() != PokeType.POKE) {
            throw new BusinessException(ErrorCode.BAD_REQUEST);
        }
        var existing = pokes.findByReplyToId(id);
        if (existing.isPresent()) {
            if (existing.get().getReply() != choice) {
                throw new BusinessException(ErrorCode.POKE_ALREADY_REPLIED);
            }
            return PokeNotificationResponse.from(existing.get());
        }

        requireCanSend(original.getAppointmentId(), userId, original.getSenderId());
        original.markRead();
        return PokeNotificationResponse.from(pokes.save(original.createReply(choice)));
    }

    private PokeNotification receivedForUpdate(String userId, String id) {
        return pokes.findByIdAndRecipientId(id, userId)
                .orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND));
    }
}
