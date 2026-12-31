package com.gamgam.backend.poke.vo;

import com.fasterxml.jackson.annotation.JsonIgnore;
import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.DecimalMax;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.NotNull;

// dx, dy는 카드 크기에 대한 중심 좌표의 비율이고 rotation은 라디안이다.
public record PlacedSticker(
        @NotNull NoteSticker type,
        @NotNull @DecimalMin("0") @DecimalMax("1") Double dx,
        @NotNull @DecimalMin("0") @DecimalMax("1") Double dy,
        @NotNull @DecimalMin("0.3") @DecimalMax("2") Double scale,
        @NotNull Double rotation) {

    @JsonIgnore
    @AssertTrue(message = "rotation must be finite")
    public boolean isRotationFinite() {
        return rotation == null || Double.isFinite(rotation);
    }
}
