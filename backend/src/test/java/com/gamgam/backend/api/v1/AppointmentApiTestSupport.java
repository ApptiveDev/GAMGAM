package com.gamgam.backend.api.v1;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.gamgam.backend.appointment.repository.AppointmentRepository;
import com.gamgam.backend.auth.dto.LoginRequest;
import com.gamgam.backend.auth.dto.SignupRequest;
import com.gamgam.backend.auth.service.AuthService;
import java.time.OffsetDateTime;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.web.context.WebApplicationContext;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest
abstract class AppointmentApiTestSupport {
    @Autowired private WebApplicationContext context;
    @Autowired private AuthService auth;
    @Autowired AppointmentRepository appointments;
    @Autowired PlatformTransactionManager transactions;
    MockMvc mvc;
    final ObjectMapper json = new ObjectMapper();
    String owner, other, outsider, ownerId, otherId, outsiderId, room, id, code;

    @BeforeEach
    void setup() throws Exception {
        mvc = MockMvcBuilders.webAppContextSetup(context).build();
        var host = account("Owner");
        var guest = account("Other");
        var outside = account("Outside");
        owner = host.token();
        ownerId = host.id();
        other = guest.token();
        otherId = guest.id();
        outsider = outside.token();
        outsiderId = outside.id();
        room = data(call(post("/api/v1/rooms"), owner, "{\"name\":\"Group\"}", 201)).path("id").asText();
        code = data(call(get("/api/v1/rooms/" + room + "/invite"), owner, null, 200)).path("inviteCode").asText();
        call(post("/api/v1/rooms/join"), other, json.writeValueAsString(Map.of("inviteCode", code)), 200);
        id = data(call(post("/api/v1/rooms/" + room + "/appointments"), owner,
                "{\"name\":\"Hike\"}", 201)).path("id").asText();
    }

    private record Account(String token, String id) {}

    private Account account(String name) {
        String email = UUID.randomUUID() + "@figma.test";
        String uid = auth.signup(new SignupRequest(email, "password123", name)).id();
        return new Account(auth.login(new LoginRequest(email, "password123")).accessToken(), uid);
    }

    ResultActions call(MockHttpServletRequestBuilder req, String token, String body, int statusCode) throws Exception {
        req.header("Authorization", "Bearer " + token);
        if (body != null) req.contentType(MediaType.APPLICATION_JSON).content(body);
        return mvc.perform(req).andExpect(status().is(statusCode));
    }

    JsonNode data(ResultActions result) throws Exception {
        return json.readTree(result.andReturn().getResponse().getContentAsByteArray()).path("data");
    }

    String path(String suffix) {
        return "/api/v1/appointments/" + id + suffix;
    }

    void place() throws Exception {
        call(post(path("/place-candidates")), owner, """
                {"name":"Cafe","latitude":37.5,"longitude":127.0,"address":"Seoul","category":"Cafe"}
                """, 200);
    }

    String ballot(String... ids) throws Exception {
        return json.writeValueAsString(Map.of("candidateIds", ids));
    }

    void confirmNow() throws Exception {
        var time = Map.of("time", OffsetDateTime.now().plusMinutes(5).toString());
        String t = data(call(post(path("/time-candidates")), owner, json.writeValueAsString(time), 200))
                .path("timeOptions").get(0).path("candidateId").asText();
        place();
        String p = data(call(get(path("/votes")), owner, null, 200))
                .path("placeOptions").get(0).path("candidateId").asText();
        call(put(path("/votes/time")), other, ballot(t), 200);
        call(post(path("/confirm/time")), owner, json.writeValueAsString(Map.of("candidateId", t)), 200);
        call(post(path("/confirm/place")), owner, json.writeValueAsString(Map.of("candidateId", p)), 200);
    }
}
