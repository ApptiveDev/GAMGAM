package com.gamgam.backend.api.v1;

import com.fasterxml.jackson.databind.JsonNode;
import com.gamgam.backend.poke.repository.PokeNotificationRepository;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import org.springframework.test.util.ReflectionTestUtils;
import org.springframework.transaction.support.TransactionTemplate;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

class PokeApiIntegrationTests extends AppointmentApiTestSupport {
    private static final String INBOX = "/api/v1/notifications";
    @Autowired PokeNotificationRepository pokes;
    private String target;

    @BeforeEach
    void preparePoke() throws Exception {
        confirmNow();
        target = path("/members/" + otherId + "/poke");
    }

    @Test void pokePreservesCardTextAndStickerOrderThroughInboxAndRead() throws Exception {
        String body = """
                {"card":"HEART","text":"도착하면\\n연락 줘!","stickers":[
                    {"type":"RIBBON","dx":0.3,"dy":0.6,"scale":1.2,"rotation":0.5},
                    {"type":"HEART_ON_FIRE","dx":0.0,"dy":1.0,"scale":0.3,"rotation":-7.2}
                ]}
                """;
        var sent = data(call(post(target), owner, body, 200));
        call(post(target), owner, null, 429);
        var received = data(call(get(INBOX), other, null, 200)).get(0);
        var read = data(call(put(INBOX + "/" + sent.path("id").asText() + "/read"), other, null, 200));
        var expected = json.readTree(body);
        for (var response : List.of(sent, received, read)) {
            assertThat(response.path("id")).isEqualTo(sent.path("id"));
            assertThat(response.path("card")).isEqualTo(expected.path("card"));
            assertThat(response.path("text")).isEqualTo(expected.path("text"));
            assertThat(response.path("stickers")).isEqualTo(expected.path("stickers"));
        }
        assertThat(read.path("readAt").isTextual()).isTrue();
    }

    @Test void pokeAcceptsTextOrStickersAndRejectsInvalidContentBeforeSaving() throws Exception {
        String stickerOnly = """
                {"card":"FLOWER","stickers":[{"type":"CLOVER","dx":0.5,"dy":0.7,"scale":2.0,"rotation":0.0}]}
                """;
        for (String invalid : List.of(
                "{\"card\":\"GRID\",\"text\":\"  \",\"stickers\":[]}",
                "{\"text\":\"Hi\"}",
                "{\"card\":\"GRID\",\"stickers\":[null]}",
                stickerOnly.replace("FLOWER", "UNKNOWN"),
                stickerOnly.replace("CLOVER", "UNKNOWN"),
                stickerOnly.replace("0.5", "-0.1"),
                stickerOnly.replace("0.7", "1.1"),
                stickerOnly.replace("2.0", "2.1"),
                stickerOnly.replace("0.0", "null"))) {
            call(post(target), owner, invalid, 400);
        }
        call(post(target), owner, stickerOnly, 200)
                .andExpect(jsonPath("$.data.stickers[0].type").value("CLOVER"));
        call(post(path("/members/" + ownerId + "/poke")), other, "{\"card\":\"MUSIC\",\"text\":\"Hi\"}", 200)
                .andExpect(jsonPath("$.data.text").value("Hi"))
                .andExpect(jsonPath("$.data.stickers").isEmpty());
    }

    @Test void quickReplyReachesTheOriginalSenderAndDoesNotStartAPokeCooldown() throws Exception {
        var original = data(call(post(target), owner,
                "{\"card\":\"HEART\",\"text\":\"어디쯤이야?\"}", 200));
        assertThat(original.path("type").asText()).isEqualTo("POKE");
        String originalId = original.path("id").asText();
        String url = INBOX + "/" + originalId + "/reply";
        String body = "{\"reply\":\"FIVE_MINUTES\"}";
        var sent = data(call(put(url), other, body, 200));
        String replyId = sent.path("id").asText();
        assertThat(replyId).isNotBlank().isNotEqualTo(originalId);
        call(put(url), other, body, 200).andExpect(jsonPath("$.data.id").value(replyId));
        call(put(url), other, "{\"reply\":\"TEN_MINUTES\"}", 409)
                .andExpect(jsonPath("$.code").value("POKE_ALREADY_REPLIED"));

        var inbox = data(call(get(INBOX), owner, null, 200));
        assertThat(inbox.size()).isOne();
        var read = data(call(put(INBOX + "/" + replyId + "/read"), owner, null, 200));
        for (var notification : List.of(sent, inbox.get(0), read)) {
            assertThat(notification.path("id").asText()).isEqualTo(replyId);
            assertThat(notification.path("appointmentId").asText()).isEqualTo(id);
            assertThat(notification.path("senderId").asText()).isEqualTo(otherId);
            assertThat(notification.path("recipientId").asText()).isEqualTo(ownerId);
            assertThat(notification.path("type").asText()).isEqualTo("REPLY");
            assertThat(notification.path("replyToId").asText()).isEqualTo(originalId);
            assertThat(notification.path("reply").asText()).isEqualTo("FIVE_MINUTES");
        }
        assertThat(inbox.get(0).path("readAt").isNull()).isTrue();
        assertThat(read.path("readAt").isTextual()).isTrue();
        call(get(INBOX), other, null, 200)
                .andExpect(jsonPath("$.data[0].readAt").isNotEmpty());
        call(put(INBOX + "/" + replyId + "/reply"), owner, body, 400);

        var roster = data(call(get(path("/attendance")), other, null, 200));
        for (var person : roster.path("participants")) {
            assertThat(person.path("nextPokeAt").isNull()).isTrue();
        }
        call(post(path("/members/" + ownerId + "/poke")), other, null, 200);
        call(post(target), owner, null, 429);
    }

    @Test void onlyRecipientCanReplyAndExistingPokeCooldownDoesNotBlockReplies() throws Exception {
        call(post(path("/members/" + ownerId + "/poke")), other, null, 200);
        var original = data(call(post(target), owner, null, 200));
        String notification = INBOX + "/" + original.path("id").asText();
        String url = notification + "/reply";
        String body = "{\"reply\":\"LEAVING_NOW\"}";
        call(put(url), owner, body, 404);
        call(put(url), outsider, body, 404);
        call(put("/api/v1/notifications/missing/reply"), other, body, 404);
        call(put(url), other, "{}", 400);
        call(put(url), other, "{\"reply\":\"UNKNOWN\"}", 400);
        call(put(notification + "/read"), other, null, 200);
        call(put(url), other, body, 200).andExpect(jsonPath("$.data.reply").value("LEAVING_NOW"));
        call(post(path("/members/" + ownerId + "/poke")), other, null, 429);
    }

    @Test void removedMemberCannotReplyToAnOldPoke() throws Exception {
        var original = data(call(post(target), owner, null, 200));
        call(delete(path("/members/" + otherId)), owner, null, 200);
        call(put(INBOX + "/" + original.path("id").asText() + "/reply"), other,
                "{\"reply\":\"TEN_MINUTES\"}", 403);
        call(get(INBOX), owner, null, 200).andExpect(jsonPath("$.data").isEmpty());
    }

    @Test void simultaneousQuickReplyRetriesCreateOneNotification() throws Exception {
        var original = data(call(post(target), owner, null, 200));
        String url = INBOX + "/" + original.path("id").asText() + "/reply";
        Callable<String> retry = () -> data(call(put(url), other, "{\"reply\":\"TEN_MINUTES\"}", 200))
                .path("id").asText();
        var ids = concurrently(retry, retry);
        assertThat(ids.get(0)).isNotBlank().isEqualTo(ids.get(1));
        call(get(INBOX), owner, null, 200)
                .andExpect(jsonPath("$.data.length()").value(1))
                .andExpect(jsonPath("$.data[0].reply").value("TEN_MINUTES"));
    }

    @Test void duplicatePokesAreSerializedAcrossConcurrentRequests() throws Exception {
        Callable<Integer> send = () -> mvc.perform(post(target).header("Authorization", "Bearer " + owner))
                .andReturn().getResponse().getStatus();
        assertThat(concurrently(send, send)).containsExactlyInAnyOrder(200, 429);
        call(get(INBOX), other, null, 200).andExpect(jsonPath("$.data.length()").value(1));
    }

    @Test void competingReplyChoicesPersistOnlyTheSuccessfulChoice() throws Exception {
        String originalId = data(call(post(target), owner, null, 200)).path("id").asText();
        String url = INBOX + "/" + originalId + "/reply";
        var results = concurrently(
                () -> replyStatus(url, "FIVE_MINUTES"),
                () -> replyStatus(url, "LEAVING_NOW"));
        assertThat(results).containsExactlyInAnyOrder(200, 409);
        String winner = results.get(0) == 200 ? "FIVE_MINUTES" : "LEAVING_NOW";
        call(get(INBOX), owner, null, 200)
                .andExpect(jsonPath("$.data.length()").value(1))
                .andExpect(jsonPath("$.data[0].replyToId").value(originalId))
                .andExpect(jsonPath("$.data[0].reply").value(winner));
    }

    private int replyStatus(String url, String choice) throws Exception {
        return mvc.perform(put(url).header("Authorization", "Bearer " + other)
                        .contentType(MediaType.APPLICATION_JSON).content(json.writeValueAsString(Map.of("reply", choice))))
                .andReturn().getResponse().getStatus();
    }

    private static <T> List<T> concurrently(Callable<T> first, Callable<T> second) throws Exception {
        var gate = new CyclicBarrier(2);
        try (var pool = Executors.newFixedThreadPool(2)) {
            var a = pool.submit(() -> {
                gate.await(5, TimeUnit.SECONDS);
                return first.call();
            });
            var b = pool.submit(() -> {
                gate.await(5, TimeUnit.SECONDS);
                return second.call();
            });
            return List.of(a.get(15, TimeUnit.SECONDS), b.get(15, TimeUnit.SECONDS));
        }
    }

    @Test void unauthenticatedRequestsAndInvalidParticipantsCannotSendOrReadNotes() throws Exception {
        mvc.perform(post(target)).andExpect(status().isUnauthorized());
        call(post(target), outsider, null, 403).andExpect(jsonPath("$.code").value("APPOINTMENT_ACCESS_DENIED"));
        call(post(path("/members/" + ownerId + "/poke")), owner, null, 400);
        call(post(path("/members/" + outsiderId + "/poke")), owner, null, 404)
                .andExpect(jsonPath("$.code").value("MEMBER_NOT_FOUND"));

        var sent = data(call(post(target), owner, null, 200));
        String url = INBOX + "/" + sent.path("id").asText();
        mvc.perform(put(url + "/read")).andExpect(status().isUnauthorized());
        mvc.perform(put(url + "/reply").contentType(MediaType.APPLICATION_JSON)
                .content("{\"reply\":\"FIVE_MINUTES\"}")).andExpect(status().isUnauthorized());
        call(put(url + "/read"), outsider, null, 404);
        call(get(INBOX), outsider, null, 200).andExpect(jsonPath("$.data").isEmpty());
        call(get(INBOX), owner, null, 200).andExpect(jsonPath("$.data").isEmpty());
        var inbox = data(call(get(INBOX), other, null, 200));
        assertThat(inbox.size()).isOne();
        assertThat(inbox.get(0).path("readAt").isNull()).isTrue();
    }

    @Test void textAndStickerLimitsAreInclusiveAndRejectedRequestsLeaveNoNotifications() throws Exception {
        var sticker = Map.of("type", "SMILING_HEARTS", "dx", 1.0, "dy", 0.0, "scale", 2.0, "rotation", -0.5);
        String text = "가".repeat(200);
        var stickers = Collections.nCopies(50, sticker);
        for (var invalid : List.of(
                Map.of("card", "AIRMAIL", "text", text + "나"),
                Map.of("card", "AIRMAIL", "stickers", Collections.nCopies(51, sticker)))) {
            call(post(target), owner, json.writeValueAsString(invalid), 400)
                    .andExpect(jsonPath("$.code").value("VALIDATION_ERROR"));
        }
        call(get(INBOX), other, null, 200).andExpect(jsonPath("$.data").isEmpty());
        var body = Map.of("card", "AIRMAIL", "text", text, "stickers", stickers);
        call(post(target), owner, json.writeValueAsString(body), 200);
        var saved = data(call(get(INBOX), other, null, 200)).get(0);
        assertThat(saved.path("text").asText()).isEqualTo(text);
        assertThat(saved.path("stickers")).isEqualTo(json.valueToTree(stickers));
    }

    @Test void closingSharingWindowRejectsNewPokesAndRepliesWithoutMarkingTheOriginalRead() throws Exception {
        var original = data(call(post(target), owner, null, 200));
        String url = INBOX + "/" + original.path("id").asText();
        new TransactionTemplate(transactions).executeWithoutResult(tx -> {
            var appointment = appointments.findByIdForUpdate(id).orElseThrow();
            ReflectionTestUtils.setField(appointment, "confirmedTime", OffsetDateTime.now().minusDays(1));
        });
        call(post(path("/members/" + ownerId + "/poke")), other, null, 400);
        call(put(url + "/reply"), other, "{\"reply\":\"LEAVING_NOW\"}", 400);
        call(get(INBOX), owner, null, 200).andExpect(jsonPath("$.data").isEmpty());
        var inbox = data(call(get(INBOX), other, null, 200));
        assertThat(inbox.get(0).path("readAt").isNull()).isTrue();
        call(put(url + "/read"), other, null, 200).andExpect(jsonPath("$.data.readAt").isNotEmpty());
    }

    @Test void cooldownExpiresAndEachOriginalKeepsItsOwnReplyAndFirstReadTime() throws Exception {
        call(post(target), owner, null, 200);
        var original = data(call(get(INBOX), other, null, 200)).get(0);
        String firstId = original.path("id").asText();
        var created = Instant.parse(original.path("createdAt").asText());
        assertThat(Instant.parse(nextPokeAt().asText())).isEqualTo(created.plusSeconds(300));
        call(post(target), owner, null, 429).andExpect(jsonPath("$.code").value("POKE_COOLDOWN"));

        new TransactionTemplate(transactions).executeWithoutResult(tx -> {
            var first = pokes.findById(firstId).orElseThrow();
            ReflectionTestUtils.setField(first, "createdAt", created.minusSeconds(301));
        });
        assertThat(nextPokeAt().isNull()).isTrue();
        var second = data(call(post(target), owner, "{\"card\":\"CHECK\",\"text\":\"두 번째\"}", 200));
        String secondId = second.path("id").asText();
        var inbox = data(call(get(INBOX), other, null, 200));
        assertThat(inbox.size()).isEqualTo(2);
        assertThat(inbox.get(0).path("id").asText()).isEqualTo(secondId);
        assertThat(inbox.get(1).path("id").asText()).isEqualTo(firstId);

        String firstUrl = INBOX + "/" + firstId;
        call(put(firstUrl + "/read"), other, null, 200);
        var readAt = data(call(get(INBOX), other, null, 200)).get(1).path("readAt");
        assertThat(readAt.isTextual()).isTrue();
        call(put(firstUrl + "/reply"), other, "{\"reply\":\"FIVE_MINUTES\"}", 200);
        call(put(INBOX + "/" + secondId + "/reply"), other, "{\"reply\":\"TEN_MINUTES\"}", 200);
        call(put(firstUrl + "/read"), other, null, 200).andExpect(jsonPath("$.data.readAt").value(readAt.asText()));
        var replies = data(call(get(INBOX), owner, null, 200));
        assertThat(replies.size()).isEqualTo(2);
        assertThat(replies.findValuesAsText("replyToId")).containsExactlyInAnyOrder(firstId, secondId);
    }

    private JsonNode nextPokeAt() throws Exception {
        var roster = data(call(get(path("/attendance")), owner, null, 200));
        for (var person : roster.path("participants")) {
            if (otherId.equals(person.path("id").asText())) return person.path("nextPokeAt");
        }
        throw new AssertionError("Recipient missing from attendance");
    }
}
