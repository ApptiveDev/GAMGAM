package com.gamgam.backend.poke.dto;

import com.gamgam.backend.poke.vo.PokeReply;
import jakarta.validation.constraints.NotNull;

public record PokeReplyRequest(@NotNull PokeReply reply) {}
