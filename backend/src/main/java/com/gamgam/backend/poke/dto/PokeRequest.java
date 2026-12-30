package com.gamgam.backend.poke.dto;

import com.fasterxml.jackson.annotation.JsonIgnore;
import com.gamgam.backend.poke.vo.NoteCard;
import com.gamgam.backend.poke.vo.PlacedSticker;
import jakarta.validation.Valid;
import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.List;

public record PokeRequest(
        @NotNull NoteCard card,
        @Size(max = 200) String text,
        @Size(max = 50) List<@NotNull @Valid PlacedSticker> stickers) {

    public PokeRequest {
        if (text != null && text.isBlank()) text = null;
        if (stickers == null) stickers = List.of();
    }

    @JsonIgnore
    @AssertTrue(message = "text or at least one sticker is required")
    public boolean isContentPresent() {
        return text != null || !stickers.isEmpty();
    }
}
