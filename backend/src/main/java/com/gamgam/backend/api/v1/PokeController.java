package com.gamgam.backend.api.v1;

import com.gamgam.backend.auth.security.AuthInterceptor;
import com.gamgam.backend.global.response.ApiResponse;
import com.gamgam.backend.poke.dto.PokeNotificationResponse;
import com.gamgam.backend.poke.dto.PokeReplyRequest;
import com.gamgam.backend.poke.dto.PokeRequest;
import com.gamgam.backend.poke.service.PokeService;
import jakarta.validation.Valid;
import java.util.List;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.*;

@RestController
@RequiredArgsConstructor
@RequestMapping("/api/v1")
public class PokeController {
    private final PokeService service;

    @PostMapping("/appointments/{id}/members/{memberId}/poke")
    public ApiResponse<PokeNotificationResponse> poke(@PathVariable String id, @PathVariable String memberId,
            @RequestAttribute(AuthInterceptor.USER_ID_ATTRIBUTE) String userId,
            @Valid @RequestBody(required = false) PokeRequest request) {
        return ApiResponse.ok(service.poke(id, userId, memberId, request));
    }

    @GetMapping("/notifications")
    public ApiResponse<List<PokeNotificationResponse>> inbox(
            @RequestAttribute(AuthInterceptor.USER_ID_ATTRIBUTE) String userId) {
        return ApiResponse.ok(service.inbox(userId));
    }

    @PutMapping("/notifications/{id}/read")
    public ApiResponse<PokeNotificationResponse> read(@PathVariable String id,
            @RequestAttribute(AuthInterceptor.USER_ID_ATTRIBUTE) String userId) {
        return ApiResponse.ok(service.read(userId, id));
    }

    @PutMapping("/notifications/{id}/reply")
    public ApiResponse<PokeNotificationResponse> reply(@PathVariable String id,
            @RequestAttribute(AuthInterceptor.USER_ID_ATTRIBUTE) String userId,
            @Valid @RequestBody PokeReplyRequest request) {
        return ApiResponse.ok(service.reply(userId, id, request.reply()));
    }
}
