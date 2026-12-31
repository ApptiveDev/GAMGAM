package com.gamgam.backend.appointment.entity;

import com.gamgam.backend.appointment.vo.AppointmentStatus;
import com.gamgam.backend.appointment.vo.AppointmentTemplate;
import com.gamgam.backend.appointment.vo.LocationSharingPolicy;
import com.gamgam.backend.appointment.vo.PenaltyRule;
import com.gamgam.backend.appointment.vo.Place;
import com.gamgam.backend.appointment.vo.RewardRule;
import com.gamgam.backend.global.exception.BusinessException;
import com.gamgam.backend.global.exception.ErrorCode;
import jakarta.persistence.*;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.List;
import lombok.AccessLevel;
import lombok.Builder;
import lombok.Getter;
import lombok.NoArgsConstructor;
import org.springframework.data.annotation.CreatedDate;
import org.springframework.data.jpa.domain.support.AuditingEntityListener;

@Entity
@Getter
@NoArgsConstructor(access = AccessLevel.PROTECTED)
@EntityListeners(AuditingEntityListener.class)
@Table(name = "appointments")
public class Appointment {
    @Id @Column(length = 36)
    private String id;
    @Column(nullable = false, length = 50)
    private String name;
    @Column(name = "room_id", nullable = false, length = 64)
    private String roomId;
    @Column(name = "host_id", nullable = false, length = 36)
    private String hostId;
    @Column(name = "invite_code", nullable = false, unique = true, length = 12)
    private String inviteCode;
    @Enumerated(EnumType.STRING) @Column(nullable = false, length = 20)
    private AppointmentTemplate template;
    @OneToMany(mappedBy = "appointment", cascade = CascadeType.ALL, orphanRemoval = true)
    @OrderColumn(name = "candidate_order")
    private List<AppointmentTimeCandidate> candidatesTime = new ArrayList<>();
    @Column(name = "confirmed_time")
    private OffsetDateTime confirmedTime;
    @OneToMany(mappedBy = "appointment", cascade = CascadeType.ALL, orphanRemoval = true)
    @OrderColumn(name = "candidate_order")
    private List<AppointmentPlaceCandidate> candidatesPlace = new ArrayList<>();
    @Embedded private Place confirmedPlace;
    @Embedded private PenaltyRule penalty;
    @Embedded private RewardRule reward;
    @Embedded private LocationSharingPolicy locationSharing;
    @Enumerated(EnumType.STRING) @Column(nullable = false, length = 20)
    private AppointmentStatus status;
    @CreatedDate @Column(nullable = false, updatable = false)
    private Instant createdAt;

    @ElementCollection
    @CollectionTable(name = "appointment_poll_settings", joinColumns = @JoinColumn(name = "appointment_id"))
    @MapKeyEnumerated(EnumType.STRING)
    @MapKeyColumn(name = "vote_type")
    private java.util.Map<com.gamgam.backend.appointment.vo.VoteType, com.gamgam.backend.appointment.vo.PollSettings> polls = new java.util.EnumMap<>(com.gamgam.backend.appointment.vo.VoteType.class);
    @Column(length = 2048) private String coverImageUrl;
    @Column(length = 1000) private String cardText;
    @Column(length = 30) private String cardStyle;
    public com.gamgam.backend.appointment.vo.PollSettings poll(com.gamgam.backend.appointment.vo.VoteType type) {
        return polls.getOrDefault(type, new com.gamgam.backend.appointment.vo.PollSettings());
    }
    public com.gamgam.backend.appointment.vo.PollSettings mutablePoll(com.gamgam.backend.appointment.vo.VoteType type) {
        return polls.computeIfAbsent(type, ignored -> new com.gamgam.backend.appointment.vo.PollSettings());
    }
    public void decorate(String image, String text, String style) { coverImageUrl = image; cardText = text; cardStyle = style; }

    @Builder
    public Appointment(String id, String name, String roomId, String hostId, String inviteCode,
                       AppointmentTemplate template, List<OffsetDateTime> candidatesTime,
                       OffsetDateTime confirmedTime, List<Place> candidatesPlace, Place confirmedPlace,
                       PenaltyRule penalty, RewardRule reward, LocationSharingPolicy locationSharing,
                       AppointmentStatus status) {
        if (roomId == null || roomId.isBlank()) throw new IllegalArgumentException("roomId is required");
        this.id = id;
        this.name = name;
        this.roomId = roomId;
        this.hostId = hostId;
        this.inviteCode = inviteCode;
        this.template = template;
        if (candidatesTime != null) candidatesTime.forEach(this::addCandidateTime);
        this.confirmedTime = confirmedTime;
        if (candidatesPlace != null) candidatesPlace.forEach(this::addCandidatePlace);
        this.confirmedPlace = confirmedPlace;
        this.penalty = penalty;
        this.reward = reward;
        this.locationSharing = locationSharing;
        this.status = status;
    }

    public void rename(String name) { this.name = name; }

    public boolean isWithinSharingWindow(Instant now) {
        if (status != AppointmentStatus.CONFIRMED || confirmedTime == null) return false;
        var policy = locationSharing == null ? LocationSharingPolicy.defaults() : locationSharing;
        Instant time = confirmedTime.toInstant();
        return !now.isBefore(time.minusSeconds(policy.startMinutesBefore() * 60L))
                && !now.isAfter(time.plusSeconds(policy.maxMinutesAfter() * 60L));
    }

    public void confirmTime(String candidateId) {
        confirmedTime = candidatesTime.stream().filter(candidate -> candidate.getCandidateId().equals(candidateId))
                .findFirst().orElseThrow(() -> new BusinessException(ErrorCode.INVALID_VOTE_OPTION)).getTime();
        settle();
    }

    public void confirmPlace(String candidateId) {
        confirmedPlace = candidatesPlace.stream().filter(candidate -> candidate.getCandidateId().equals(candidateId))
                .findFirst().orElseThrow(() -> new BusinessException(ErrorCode.INVALID_VOTE_OPTION)).getPlace();
        settle();
    }

    private void settle() {
        if (confirmedTime != null && confirmedPlace != null) status = AppointmentStatus.CONFIRMED;
    }

    public void addCandidateTime(OffsetDateTime time) { candidatesTime.add(new AppointmentTimeCandidate(this, time)); }
    public void addCandidatePlace(Place place) { candidatesPlace.add(new AppointmentPlaceCandidate(this, place)); }
    public void updatePenalty(PenaltyRule penalty) { this.penalty = penalty; }
    public void complete() { status = AppointmentStatus.COMPLETED; }
}
