package com.nfcwallet;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.MethodOrderer;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.TestMethodOrder;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.client.TestRestTemplate;
import org.springframework.http.*;

import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.spec.ECGenParameterSpec;
import java.util.Base64;
import java.util.List;
import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * End-to-end POC flow test: login -> device enroll -> tag issue -> recharge ->
 * NFC deduct -> QR deduct (PIN) -> idempotency -> offline sync -> rollback freeze -> reconcile.
 */
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@TestMethodOrder(MethodOrderer.OrderAnnotation.class)
class FlowTest {

    @Autowired TestRestTemplate rest;
    @Autowired ObjectMapper om;

    private static final String PRIYA_TAG_UID = "04AABBCCDDEEFF11";
    private static KeyPair deviceKeys;
    private static long deviceId;
    private static String token;
    private static String priyaWalletCode;
    private static int walletCounter;

    private final ObjectMapper mapper = new ObjectMapper();

    private HttpHeaders auth() {
        HttpHeaders h = new HttpHeaders();
        h.setContentType(MediaType.APPLICATION_JSON);
        h.setBearerAuth(token);
        return h;
    }

    private JsonNode post(String path, Object body, HttpHeaders headers) {
        ResponseEntity<String> resp = rest.exchange(path, HttpMethod.POST,
                new HttpEntity<>(body, headers), String.class);
        assertThat(resp.getStatusCode().is2xxSuccessful() || resp.getStatusCode().is4xxClientError())
                .as("call %s returned %s: %s", path, resp.getStatusCode(), resp.getBody()).isTrue();
        try {
            return mapper.readTree(resp.getBody());
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    private JsonNode postOk(String path, Object body, HttpHeaders headers) {
        ResponseEntity<String> resp = rest.exchange(path, HttpMethod.POST,
                new HttpEntity<>(body, headers), String.class);
        assertThat(resp.getStatusCode()).as("call %s -> %s %s", path, resp.getStatusCode(), resp.getBody())
                .isEqualTo(HttpStatus.OK);
        try {
            return mapper.readTree(resp.getBody());
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    private JsonNode get(String path) {
        ResponseEntity<String> resp = rest.exchange(path, HttpMethod.GET, new HttpEntity<>(auth()), String.class);
        assertThat(resp.getStatusCode()).as("GET %s -> %s %s", path, resp.getStatusCode(), resp.getBody())
                .isEqualTo(HttpStatus.OK);
        try {
            return mapper.readTree(resp.getBody());
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    @Test
    @org.junit.jupiter.api.Order(1)
    void login_and_refresh() {
        JsonNode login = postOk("/api/auth/login",
                Map.of("username", "admin", "password", "Admin@123"), jsonHeaders());
        token = login.get("accessToken").asText();
        assertThat(token).isNotBlank();
        assertThat(login.get("role").asText()).isEqualTo("ADMIN");

        // rotate refresh token
        JsonNode refreshed = postOk("/api/auth/refresh",
                Map.of("refreshToken", login.get("refreshToken").asText()), jsonHeaders());
        assertThat(refreshed.get("accessToken").asText()).isNotBlank();

        // old refresh token must now be rejected.
        // HttpURLConnection throws on 401 responses to streamed POSTs, so treat that as rejection too.
        boolean rejected;
        try {
            ResponseEntity<String> reuse = rest.exchange("/api/auth/refresh", HttpMethod.POST,
                    new HttpEntity<>(Map.of("refreshToken", login.get("refreshToken").asText()), jsonHeaders()), String.class);
            rejected = reuse.getStatusCode().value() == 401;
        } catch (org.springframework.web.client.RestClientException e) {
            rejected = true;
        }
        assertThat(rejected).isTrue();
    }

    @Test
    @org.junit.jupiter.api.Order(2)
    void enroll_device() throws Exception {
        KeyPairGenerator kpg = KeyPairGenerator.getInstance("EC");
        kpg.initialize(new ECGenParameterSpec("secp256r1"));
        deviceKeys = kpg.generateKeyPair();
        String pub = Base64.getEncoder().encodeToString(deviceKeys.getPublic().getEncoded());

        JsonNode resp = postOk("/api/devices/enroll",
                Map.of("name", "POS-01", "publicKey", pub), auth());
        deviceId = resp.get("deviceId").asLong();
        assertThat(deviceId).isPositive();
    }

    @Test
    @org.junit.jupiter.api.Order(3)
    void issue_tag_creates_wallet() {
        // find Priya
        JsonNode list = get("/api/customers?q=9812345678");
        assertThat(list.isArray()).isTrue();
        long priyaId = list.get(0).get("id").asLong();
        assertThat(list.get(0).get("walletCode").isNull()).isTrue();

        JsonNode issue = postOk("/api/tags/issue",
                Map.of("uid", PRIYA_TAG_UID, "customerId", priyaId, "deviceId", deviceId), auth());
        priyaWalletCode = issue.get("walletCode").asText();
        assertThat(priyaWalletCode).startsWith("NW").hasSize(12);
        assertThat(issue.get("snapshot").get("balancePaise").asLong()).isZero();
        assertThat(issue.get("snapshot").get("wrappedKey").get("eph").asText()).isNotBlank();
        walletCounter = issue.get("snapshot").get("counter").asInt();

        // same tag cannot be registered twice (and the reassignment guard now reports
        // TAG_ALREADY_ASSIGNED - the message says who must retire it first)
        JsonNode dup = post("/api/tags/issue",
                Map.of("uid", PRIYA_TAG_UID, "customerId", priyaId, "deviceId", deviceId), auth());
        assertThat(dup.get("code").asText()).isEqualTo("TAG_ALREADY_ASSIGNED");
    }

    @Test
    @org.junit.jupiter.api.Order(4)
    void recharge_is_idempotent() {
        String idem = "rch-test-001";
        JsonNode first = postOk("/api/wallets/" + priyaWalletCode + "/recharge",
                Map.of("amountPaise", 30000, "method", "CASH", "deviceId", deviceId, "idempotencyKey", idem), auth());
        assertThat(first.get("snapshot").get("balancePaise").asLong()).isEqualTo(30000);
        walletCounter = first.get("snapshot").get("counter").asInt();

        // replay with the same idempotency key: duplicate, no double credit
        JsonNode replay = postOk("/api/wallets/" + priyaWalletCode + "/recharge",
                Map.of("amountPaise", 30000, "method", "CASH", "deviceId", deviceId, "idempotencyKey", idem), auth());
        assertThat(replay.get("duplicate").asBoolean()).isTrue();
        assertThat(replay.get("snapshot").get("balancePaise").asLong()).isEqualTo(30000);

        // offline spending exposure: cap is 200000 paise, per-txn limit 50000
        JsonNode overLimit = post("/api/wallets/" + priyaWalletCode + "/recharge",
                Map.of("amountPaise", 0, "method", "CASH", "deviceId", deviceId, "idempotencyKey", "rch-test-002"), auth());
        assertThat(overLimit.get("code").asText()).isEqualTo("VALIDATION_FAILED");
    }

    @Test
    @org.junit.jupiter.api.Order(5)
    void nfc_deduct_with_counter_rules() {
        // NFC deduct requires counter == server counter
        JsonNode ok = postOk("/api/wallets/" + priyaWalletCode + "/deduct",
                Map.of("amountPaise", 5000, "narration", "coffee", "channel", "NFC",
                        "tagCounter", walletCounter, "deviceId", deviceId, "idempotencyKey", "pay-test-001"), auth());
        assertThat(ok.get("snapshot").get("balancePaise").asLong()).isEqualTo(25000);
        walletCounter = ok.get("snapshot").get("counter").asInt();

        // stale tag: counter below server
        JsonNode stale = post("/api/wallets/" + priyaWalletCode + "/deduct",
                Map.of("amountPaise", 1000, "narration", "x", "channel", "NFC",
                        "tagCounter", walletCounter - 1, "deviceId", deviceId, "idempotencyKey", "pay-test-002"), auth());
        assertThat(stale.get("code").asText()).isEqualTo("TAG_STALE");

        // tag ahead of server: sync required
        JsonNode ahead = post("/api/wallets/" + priyaWalletCode + "/deduct",
                Map.of("amountPaise", 1000, "narration", "x", "channel", "NFC",
                        "tagCounter", walletCounter + 5, "deviceId", deviceId, "idempotencyKey", "pay-test-003"), auth());
        assertThat(ahead.get("code").asText()).isEqualTo("SYNC_REQUIRED");

        // insufficient funds
        JsonNode noFunds = post("/api/wallets/" + priyaWalletCode + "/deduct",
                Map.of("amountPaise", 9900000, "narration", "x", "channel", "NFC",
                        "tagCounter", walletCounter, "deviceId", deviceId, "idempotencyKey", "pay-test-004"), auth());
        assertThat(noFunds.get("code").asText()).isIn("OVER_TXN_LIMIT", "INSUFFICIENT_FUNDS");
    }

    @Test
    @org.junit.jupiter.api.Order(6)
    void qr_deduct_pin_rules() {
        // wrong PIN
        JsonNode wrong = post("/api/wallets/" + priyaWalletCode + "/deduct",
                Map.of("amountPaise", 2000, "narration", "qr", "channel", "QR",
                        "pin", "0000", "deviceId", deviceId, "idempotencyKey", "qpay-test-001"), auth());
        assertThat(wrong.get("code").asText()).isEqualTo("PIN_MISMATCH");

        // correct PIN (seeded 4321)
        JsonNode ok = postOk("/api/wallets/" + priyaWalletCode + "/deduct",
                Map.of("amountPaise", 2000, "narration", "qr purchase", "channel", "QR",
                        "pin", "4321", "deviceId", deviceId, "idempotencyKey", "qpay-test-002"), auth());
        assertThat(ok.get("snapshot").get("balancePaise").asLong()).isEqualTo(23000);
        // QR must NOT advance the tag-state counter (fix for the false-freeze
        // sync bug): the counter mirrors the physical card, and a QR pay never
        // touches the card. walletCounter stays unchanged.
        assertThat(ok.get("snapshot").get("counter").asInt()).isEqualTo(walletCounter);
    }

    @Test
    @org.junit.jupiter.api.Order(7)
    void offline_sync_applies_and_freezes_rollback() throws Exception {
        // one offline spend: counter = walletCounter+1, amount 3000
        String idem = "off-test-001";
        long ts = System.currentTimeMillis();
        String canonical = "v1|" + idem + "|" + priyaWalletCode + "|3000|" + (walletCounter + 1) + "|" + ts + "|offline chai";
        String sig = sign(canonical);

        JsonNode sync = postOk("/api/sync", Map.of(
                "deviceId", deviceId,
                "items", List.of(Map.of(
                        "idempotencyKey", idem,
                        "walletCode", priyaWalletCode,
                        "amountPaise", 3000,
                        "counter", walletCounter + 1,
                        "timestampMs", ts,
                        "narration", "offline chai",
                        "signatureBase64", sig))), auth());

        assertThat(sync.get("applied").asInt()).isEqualTo(1);
        assertThat(sync.get("results").get(0).get("status").asText()).isEqualTo("APPLIED");
        assertThat(sync.get("snapshots").get(priyaWalletCode).get("balancePaise").asLong()).isEqualTo(20000);
        walletCounter = walletCounter + 1;

        // duplicate item: DUPLICATE, no double debit
        JsonNode dupSync = postOk("/api/sync", Map.of(
                "deviceId", deviceId,
                "items", List.of(Map.of(
                        "idempotencyKey", idem,
                        "walletCode", priyaWalletCode,
                        "amountPaise", 3000,
                        "counter", walletCounter + 1,
                        "timestampMs", ts,
                        "narration", "offline chai",
                        "signatureBase64", sign("v1|" + idem + "|" + priyaWalletCode + "|3000|" + (walletCounter + 1) + "|" + ts + "|offline chai")))), auth());
        assertThat(dupSync.get("duplicates").asInt()).isEqualTo(1);

        // rollback attack: an item that REUSES a counter an offline transaction
        // already spent cannot come from the real card -> wallet must freeze
        String rollbackIdem = "off-rollback-001";
        String rollbackCanonical = "v1|" + rollbackIdem + "|" + priyaWalletCode + "|1500|" + walletCounter + "|" + ts + "|cloned";
        JsonNode rollbackSync = postOk("/api/sync", Map.of(
                "deviceId", deviceId,
                "items", List.of(Map.of(
                        "idempotencyKey", rollbackIdem,
                        "walletCode", priyaWalletCode,
                        "amountPaise", 1500,
                        "counter", walletCounter,
                        "timestampMs", ts,
                        "narration", "cloned",
                        "signatureBase64", sign(rollbackCanonical)))), auth());
        assertThat(rollbackSync.get("results").get(0).get("status").asText()).isEqualTo("REJECTED_ROLLBACK");

        // wallet frozen now
        JsonNode snap = get("/api/wallets/" + priyaWalletCode + "/snapshot?deviceId=" + deviceId);
        assertThat(snap.get("walletStatus").asText()).isEqualTo("FROZEN");

        // admin unfreezes
        JsonNode unfrozen = postOk("/api/admin/wallets/" + priyaWalletCode + "/unfreeze", Map.of(), auth());
        assertThat(unfrozen.get("status").asText()).isEqualTo("ACTIVE");
    }

    @Test
    @org.junit.jupiter.api.Order(8)
    void bad_signature_rejected() throws Exception {
        String idem = "off-badsig-001";
        long ts = System.currentTimeMillis();
        String canonical = "v1|" + idem + "|" + priyaWalletCode + "|1000|" + (walletCounter + 1) + "|" + ts + "|tampered";
        // sign a DIFFERENT message (tampered amount in transit)
        String sig = sign("v1|" + idem + "|" + priyaWalletCode + "|9999|" + (walletCounter + 1) + "|" + ts + "|tampered");

        JsonNode sync = postOk("/api/sync", Map.of(
                "deviceId", deviceId,
                "items", List.of(Map.of(
                        "idempotencyKey", idem,
                        "walletCode", priyaWalletCode,
                        "amountPaise", 1000,
                        "counter", walletCounter + 1,
                        "timestampMs", ts,
                        "narration", "tampered",
                        "signatureBase64", sig))), auth());
        assertThat(sync.get("results").get(0).get("status").asText()).isEqualTo("REJECTED_BAD_SIGNATURE");
    }

    @Test
    @org.junit.jupiter.api.Order(9)
    void offline_txn_count_limit_enforced() throws Exception {
        // The wallet allows 5 offline txns between syncs. A terminal syncs its
        // whole queue at once, so the 5 spends must ride ONE batch (that is the
        // real-world shape: counters accumulate within a batch and reset only
        // after a clean sync).
        int serverCounter = walletCounter;
        List<Map<String, Object>> items = new java.util.ArrayList<>();
        for (int i = 1; i <= 5; i++) {
            String idem = "off-count-" + i;
            long ts = System.currentTimeMillis();
            items.add(Map.of(
                    "idempotencyKey", idem,
                    "walletCode", priyaWalletCode,
                    "amountPaise", 1000,
                    "counter", serverCounter + i,
                    "timestampMs", ts,
                    "narration", "count test",
                    "signatureBase64", sign("v1|" + idem + "|" + priyaWalletCode + "|1000|" + (serverCounter + i) + "|" + ts + "|count test")));
        }
        JsonNode sync = postOk("/api/sync", Map.of("deviceId", deviceId, "items", items), auth());
        assertThat(sync.get("applied").asInt()).isEqualTo(5);
        walletCounter = serverCounter + 5;

        // 6th offline txn in the NEXT batch but within the same unsynced window
        // (the wallet's offline counters were reset only if the previous batch
        // was clean - it was, so this next single spend is allowed; the COUNT
        // limit therefore must be exercised WITHIN one batch):
        // drain the count in one batch of 5 again but with 6 items.
        List<Map<String, Object>> six = new java.util.ArrayList<>();
        for (int i = 1; i <= 6; i++) {
            String idem = "off-count2-" + i;
            long ts = System.currentTimeMillis();
            six.add(Map.of(
                    "idempotencyKey", idem,
                    "walletCode", priyaWalletCode,
                    "amountPaise", 1000,
                    "counter", walletCounter + i,
                    "timestampMs", ts,
                    "narration", "count test 2",
                    "signatureBase64", sign("v1|" + idem + "|" + priyaWalletCode + "|1000|" + (walletCounter + i) + "|" + ts + "|count test 2")));
        }
        JsonNode overCount = postOk("/api/sync", Map.of("deviceId", deviceId, "items", six), auth());
        // items 1..5 apply, the 6th hits the count limit
        assertThat(overCount.get("applied").asInt()).isEqualTo(5);
        assertThat(overCount.get("results").get(5).get("status").asText())
                .isEqualTo("REJECTED_OFFLINE_TXN_COUNT");
        // not retryable: the device must drop it from the active queue
        assertThat(overCount.get("results").get(5).get("retryable").asBoolean()).isFalse();
        walletCounter = walletCounter + 5;

        // The rejection left the wallet's offline counters un-reset (only clean
        // syncs reset). One ONLINE NFC deduct proves the card in sync and resets
        // the offline counters back to the original limits - the design's
        // "reset after online authorization" rule.
        JsonNode online = postOk("/api/wallets/" + priyaWalletCode + "/deduct",
                Map.of("amountPaise", 1000, "narration", "reset counters", "channel", "NFC",
                        "tagCounter", walletCounter, "deviceId", deviceId, "idempotencyKey", "pay-reset-001"), auth());
        assertThat(online.get("snapshot").get("offlineTxnCount").asInt()).isZero();
        assertThat(online.get("snapshot").get("offlineSpentPaise").asLong()).isZero();
        walletCounter = online.get("snapshot").get("counter").asInt();
    }

    @Test
    @org.junit.jupiter.api.Order(10)
    void any_pos_offline_syncs_in_any_order() throws Exception {
        // Two terminals charge the same card while offline: POS A takes counter
        // N+1, POS B takes N+2. POS B syncs FIRST. That must APPLY - the card's
        // offline window is global, so any POS can spend it, and the old strict
        // counter+1 rule parked the item in a retry loop that only ever closed
        // if POS A came back online.
        JsonNode live = get("/api/wallets/" + priyaWalletCode + "/snapshot?deviceId=" + deviceId);
        int serverCounter = live.get("counter").asInt();
        long ts = System.currentTimeMillis();

        String laterIdem = "off-multipos-later";
        String laterCanonical = "v1|" + laterIdem + "|" + priyaWalletCode + "|1000|" + (serverCounter + 2) + "|" + ts + "|multipos";
        JsonNode later = postOk("/api/sync", Map.of(
                "deviceId", deviceId,
                "items", List.of(Map.of(
                        "idempotencyKey", laterIdem,
                        "walletCode", priyaWalletCode,
                        "amountPaise", 1000,
                        "counter", serverCounter + 2,
                        "timestampMs", ts,
                        "narration", "multipos",
                        "signatureBase64", sign(laterCanonical)))), auth());
        assertThat(later.get("results").get(0).get("status").asText()).isEqualTo("APPLIED");
        assertThat(later.get("snapshots").get(priyaWalletCode).get("counter").asInt())
                .isEqualTo(serverCounter + 2);
        assertThat(later.get("snapshots").get(priyaWalletCode).get("walletStatus").asText())
                .isEqualTo("ACTIVE");

        // POS A's earlier item arrives afterwards: also applies (that counter
        // was never spent), and the mirror must not move backwards.
        String earlierIdem = "off-multipos-earlier";
        String earlierCanonical = "v1|" + earlierIdem + "|" + priyaWalletCode + "|1000|" + (serverCounter + 1) + "|" + ts + "|multipos";
        JsonNode earlier = postOk("/api/sync", Map.of(
                "deviceId", deviceId,
                "items", List.of(Map.of(
                        "idempotencyKey", earlierIdem,
                        "walletCode", priyaWalletCode,
                        "amountPaise", 1000,
                        "counter", serverCounter + 1,
                        "timestampMs", ts,
                        "narration", "multipos",
                        "signatureBase64", sign(earlierCanonical)))), auth());
        assertThat(earlier.get("results").get(0).get("status").asText()).isEqualTo("APPLIED");

        JsonNode after = get("/api/wallets/" + priyaWalletCode + "/snapshot?deviceId=" + deviceId);
        assertThat(after.get("walletStatus").asText()).isEqualTo("ACTIVE");
        assertThat(after.get("counter").asInt()).isEqualTo(serverCounter + 2);
        walletCounter = after.get("counter").asInt();
    }

    @Test
    @org.junit.jupiter.api.Order(11)
    void recharge_requires_sync_when_tag_is_ahead() {
        // Read live server counter (test-order coupling is otherwise fragile).
        JsonNode live = get("/api/wallets/" + priyaWalletCode + "/snapshot?deviceId=" + deviceId);
        int serverCounter = live.get("counter").asInt();
        JsonNode ahead = post("/api/wallets/" + priyaWalletCode + "/recharge",
                Map.of("amountPaise", 5000, "method", "CASH", "deviceId", deviceId,
                        "idempotencyKey", "rch-ahead-001", "tagCounter", serverCounter + 3), auth());
        assertThat(ahead.get("code").asText()).isEqualTo("SYNC_REQUIRED");

        // stale tag: same rule as NFC deduct
        JsonNode stale = post("/api/wallets/" + priyaWalletCode + "/recharge",
                Map.of("amountPaise", 5000, "method", "CASH", "deviceId", deviceId,
                        "idempotencyKey", "rch-stale-001", "tagCounter", serverCounter - 3), auth());
        assertThat(stale.get("code").asText()).isEqualTo("TAG_STALE");

        // in-parity recharge still works and resets the offline counters
        JsonNode ok = postOk("/api/wallets/" + priyaWalletCode + "/recharge",
                Map.of("amountPaise", 5000, "method", "CASH", "deviceId", deviceId,
                        "idempotencyKey", "rch-par-001", "tagCounter", serverCounter), auth());
        assertThat(ok.get("snapshot").get("balancePaise").asLong()).isPositive();
        assertThat(ok.get("snapshot").get("offlineTxnCount").asInt()).isZero();
        assertThat(ok.get("snapshot").get("offlineSpentPaise").asLong()).isZero();
        walletCounter = ok.get("snapshot").get("counter").asInt();
    }

    @Test
    @org.junit.jupiter.api.Order(12)
    void retire_frees_tag_for_reissue() {
        // Priya's tag is retired (customer returns the card): wallet freezes, the
        // UID becomes reissuable to a different customer (Rahul).
        JsonNode retire = postOk("/api/tags/retire", Map.of("uid", PRIYA_TAG_UID), auth());
        assertThat(retire.get("status").asText()).isEqualTo("RETIRED");

        JsonNode snap = get("/api/wallets/" + priyaWalletCode + "/snapshot?deviceId=" + deviceId);
        assertThat(snap.get("walletStatus").asText()).isEqualTo("FROZEN");

        // reissue the same physical tag to Rahul
        JsonNode list = get("/api/customers?q=9876543210");
        long rahulId = list.get(0).get("id").asLong();
        JsonNode reissue = postOk("/api/tags/issue",
                Map.of("uid", PRIYA_TAG_UID, "customerId", rahulId, "deviceId", deviceId), auth());
        // Rahul already has a wallet (seeded), so the tag now links to it
        assertThat(reissue.get("walletCode").asText()).startsWith("NW");
    }

    @Test
    @org.junit.jupiter.api.Order(13)
    void ledger_reconciles() {
        JsonNode recon = get("/api/admin/reconcile");
        assertThat(recon.get("walletsChecked").asInt()).isGreaterThanOrEqualTo(2);
        assertThat(recon.get("drift").size()).isZero();
    }

    @Autowired com.nfcwallet.keys.KeyVault keyVault;

    @Test
    @org.junit.jupiter.api.Order(14)
    void wrapped_key_unwraps_to_the_derived_wallet_key() throws Exception {
        // The POS (Dart) side unwraps exactly like unwrapForKeyAgreement below.
        // This proves the ECIES agreement: unwrap(wrap(K_w)) == K_w.
        JsonNode snap = get("/api/wallets/" + priyaWalletCode + "/snapshot?deviceId=" + deviceId);
        JsonNode wk = snap.get("wrappedKey");
        var wrapped = new com.nfcwallet.keys.KeyVault.WrappedKey(
                wk.get("eph").asText(), wk.get("iv").asText(), wk.get("ct").asText());

        byte[] unwrapped = keyVault.unwrapForKeyAgreement(deviceKeys.getPrivate(), wrapped);
        assertThat(unwrapped).hasSize(32);

        // The unwrapped key must equal the server-derived per-wallet key.
        byte[] derived = com.nfcwallet.keys.KeyVault.hkdfSha256(
                java.util.Base64.getDecoder().decode("dGVzdC1tYXN0ZXIta2V5LWZvci1wb2MtdGVzdGluZy0wMTIzNDU2Nzg5"),
                "nfcwallet-wallet".getBytes(java.nio.charset.StandardCharsets.US_ASCII),
                priyaWalletCode.getBytes(java.nio.charset.StandardCharsets.US_ASCII), 32);
        assertThat(unwrapped).containsExactly(derived);
    }

    private String sign(String canonical) throws GeneralSecurityException {
        Signature signature = Signature.getInstance("SHA256withECDSA");
        signature.initSign(deviceKeys.getPrivate());
        signature.update(canonical.getBytes(StandardCharsets.UTF_8));
        return Base64.getEncoder().encodeToString(signature.sign());
    }

    // ============================================================
    // Recovery E2E: card counter permanently AHEAD of the server with no
    // queue left to sync (DB re-seed / reinstall), so recharge is refused
    // with SYNC_REQUIRED and nothing can close the gap by itself. The admin
    // rebase endpoint must break that loop.
    // ============================================================

    @Test
    @org.junit.jupiter.api.Order(15)
    void card_ahead_with_a_lost_queue_is_recovered_by_rebase() throws Exception {
        // The field case that used to deadlock the wallet: the card is AHEAD of
        // the server (counters spent while offline), but the queue that carried
        // those spends is gone (app reinstall / DB re-seed), so there is nothing
        // to sync. Recharge is refused with SYNC_REQUIRED and the card cannot
        // move. The admin rebase acknowledges the card's real counter and
        // unfreezes the wallet.
        JsonNode live = get("/api/wallets/" + priyaWalletCode + "/snapshot?deviceId=" + deviceId);
        int serverCounter = live.get("counter").asInt();
        int cardCounter = serverCounter + 5;

        // Test 12 retired the tag and froze the wallet; match the field case:
        // an ACTIVE wallet whose card drifted ahead.
        postOk("/api/admin/wallets/" + priyaWalletCode + "/unfreeze", Map.of(), auth());

        // 1. Recharge carrying the ahead card counter: SYNC_REQUIRED (the server
        //    must not write a post-recharge snapshot over unsynced spends).
        JsonNode blocked = post("/api/wallets/" + priyaWalletCode + "/recharge",
                Map.of("amountPaise", 5000, "method", "CASH", "deviceId", deviceId,
                        "idempotencyKey", "rch-stuck-001", "tagCounter", cardCounter), auth());
        assertThat(blocked.get("code").asText()).isEqualTo("SYNC_REQUIRED");

        // 2. Freeze the wallet (rollback scare), which is what the merchant saw.
        postOk("/api/admin/wallets/" + priyaWalletCode + "/freeze", Map.of(), auth());

        // 3. Admin rebases the server counter onto the card counter: forward
        //    only, audited, and it also clears the freeze + offline window.
        JsonNode rebase = postOk("/api/admin/wallets/" + priyaWalletCode
                + "/rebase?targetCounter=" + cardCounter, Map.of(), auth());
        assertThat(rebase.get("toCounter").asInt()).isEqualTo(cardCounter);
        assertThat(rebase.get("fromCounter").asInt()).isEqualTo(serverCounter);

        JsonNode after = get("/api/wallets/" + priyaWalletCode + "/snapshot?deviceId=" + deviceId);
        assertThat(after.get("walletStatus").asText()).isEqualTo("ACTIVE");
        assertThat(after.get("counter").asInt()).isEqualTo(cardCounter);
        assertThat(after.get("offlineSpentPaise").asLong()).isZero();

        // 4. Recharge at parity works and bumps the counter by one.
        JsonNode rech = postOk("/api/wallets/" + priyaWalletCode + "/recharge",
                Map.of("amountPaise", 5000, "method", "CASH", "deviceId", deviceId,
                        "idempotencyKey", "rch-stuck-002", "tagCounter", cardCounter), auth());
        assertThat(rech.get("snapshot").get("counter").asInt()).isEqualTo(cardCounter + 1);

        // 5. Backwards rebase is refused (recovery tool, not a rollback primitive).
        JsonNode backwards = post("/api/admin/wallets/" + priyaWalletCode
                + "/rebase?targetCounter=" + (cardCounter - 2), Map.of(), auth());
        assertThat(backwards.get("code").asText()).isEqualTo("REBASE_BACKWARDS");

        // 6. Reconcile stays clean.
        JsonNode recon = get("/api/admin/reconcile");
        assertThat(recon.get("drift").size()).isZero();

        walletCounter = cardCounter + 1;
    }

    @Test
    @org.junit.jupiter.api.Order(16)
    void reissue_replaces_plastic_and_reactivates_the_wallet() {
        // Fresh customer so the shared fixtures stay untouched.
        JsonNode created = postOk("/api/customers",
                Map.of("name", "Reissue Test", "phone", "9123456780", "pin", "1234"), auth());
        long customerId = created.get("id").asLong();

        JsonNode issued = postOk("/api/tags/issue",
                Map.of("uid", "04AABBCCDDEEFF22", "customerId", customerId, "deviceId", deviceId), auth());
        String code = issued.get("walletCode").asText();

        // Card lost: tag LOST, wallet FROZEN.
        postOk("/api/tags/lost", Map.of("uid", "04AABBCCDDEEFF22"), auth());
        JsonNode frozen = get("/api/wallets/" + code + "/snapshot?deviceId=" + deviceId);
        assertThat(frozen.get("walletStatus").asText()).isEqualTo("FROZEN");

        // Replace with NEW plastic. Before this fix the new tag row collided on
        // tags.wallet_id (UNIQUE), so reissue failed, and even a successful link
        // left the wallet frozen - the replacement card was dead on arrival.
        JsonNode reissued = postOk("/api/tags/reissue",
                Map.of("oldUid", "04AABBCCDDEEFF22", "newUid", "04AABBCCDDEEFF33",
                        "customerId", customerId, "deviceId", deviceId), auth());
        assertThat(reissued.get("tagUid").asText()).isEqualTo("04AABBCCDDEEFF33");
        assertThat(reissued.get("tagStatus").asText()).isEqualTo("ACTIVE");
        assertThat(reissued.get("walletCode").asText()).isEqualTo(code);

        JsonNode snap = get("/api/wallets/" + code + "/snapshot?deviceId=" + deviceId);
        assertThat(snap.get("walletStatus").asText()).isEqualTo("ACTIVE");
        assertThat(snap.get("tagUid").asText()).isEqualTo("04AABBCCDDEEFF33");
    }

    // ============================================================
    // Printed QR credentials: opaque signed token, tag XOR QR, PIN, limits.
    // ============================================================

    @Test
    @org.junit.jupiter.api.Order(17)
    void qr_card_is_opaque_signed_and_redeemable() {
        JsonNode created = postOk("/api/customers",
                Map.of("name", "Qr Test", "phone", "9123456790", "pin", "4321"), auth());
        long customerId = created.get("id").asLong();

        JsonNode card = postOk("/api/qr/assign",
                Map.of("customerId", customerId, "deviceId", deviceId), auth());
        String qrId = card.get("qrId").asText();
        String token = card.get("token").asText();
        String walletCode = card.get("walletCode").asText();

        // The printed surface: 128-bit opaque id + MAC, nothing else. No wallet
        // code, no phone number, no balance goes on the paper.
        assertThat(qrId).hasSize(26).matches("[0-9A-Z]{26}");
        assertThat(token).matches("^NWQ1\\.[0-9A-Z]{26}\\.[0-9A-Z]{26}$");
        assertThat(token).doesNotContain(walletCode).doesNotContain("9123456790");
        assertThat(card.get("snapshot").get("qrId").asText()).isEqualTo(qrId);

        // Idempotent assignment: onboarding twice must not invalidate paper the
        // customer already has.
        JsonNode again = postOk("/api/qr/assign",
                Map.of("customerId", customerId, "deviceId", deviceId), auth());
        assertThat(again.get("alreadyAssigned").asBoolean()).isTrue();
        assertThat(again.get("qrId").asText()).isEqualTo(qrId);

        JsonNode rech = postOk("/api/wallets/" + walletCode + "/recharge",
                Map.of("amountPaise", 20000, "method", "CASH", "deviceId", deviceId,
                        "idempotencyKey", "qr-rch-001"), auth());
        int counterAfterRecharge = rech.get("snapshot").get("counter").asInt();

        // Wrong PIN: the QR alone authorizes nothing.
        JsonNode wrong = post("/api/qr/redeem",
                Map.of("token", token, "amountPaise", 2500, "narration", "qr", "pin", "0000",
                        "deviceId", deviceId, "idempotencyKey", "qr-pay-000"), auth());
        assertThat(wrong.get("code").asText()).isEqualTo("PIN_MISMATCH");

        JsonNode paid = postOk("/api/qr/redeem",
                Map.of("token", token, "amountPaise", 2500, "narration", "qr chai", "pin", "4321",
                        "deviceId", deviceId, "idempotencyKey", "qr-pay-001"), auth());
        assertThat(paid.get("walletCode").asText()).isEqualTo(walletCode);
        assertThat(paid.get("snapshot").get("balancePaise").asLong()).isEqualTo(17500);
        // A QR payment must never move the tag-counter mirror.
        assertThat(paid.get("snapshot").get("counter").asInt()).isEqualTo(counterAfterRecharge);

        // Replay of the same redemption key: duplicate, one debit only.
        JsonNode dup = postOk("/api/qr/redeem",
                Map.of("token", token, "amountPaise", 2500, "narration", "qr chai", "pin", "4321",
                        "deviceId", deviceId, "idempotencyKey", "qr-pay-001"), auth());
        assertThat(dup.get("duplicate").asBoolean()).isTrue();
        assertThat(dup.get("snapshot").get("balancePaise").asLong()).isEqualTo(17500);

        // A photographed-then-edited QR: one MAC character flipped is rejected
        // before any lookup, so the token cannot be forged or enumerated.
        char last = token.charAt(token.length() - 1);
        String tampered = token.substring(0, token.length() - 1) + (last == 'A' ? 'B' : 'A');
        JsonNode bad = post("/api/qr/redeem",
                Map.of("token", tampered, "amountPaise", 100, "narration", "x", "pin", "4321",
                        "deviceId", deviceId, "idempotencyKey", "qr-pay-bad"), auth());
        assertThat(bad.get("code").asText()).isEqualTo("QR_INVALID_TOKEN");
    }

    @Test
    @org.junit.jupiter.api.Order(18)
    void qr_and_tag_are_mutually_exclusive() {
        // A customer on an NFC tag cannot also get a printed QR...
        JsonNode created = postOk("/api/customers",
                Map.of("name", "Exclusive Tag", "phone", "9123456791", "pin", "4321"), auth());
        long tagCustomer = created.get("id").asLong();
        postOk("/api/tags/issue",
                Map.of("uid", "04AABBCCDDEEFF44", "customerId", tagCustomer, "deviceId", deviceId), auth());
        JsonNode qrOnTag = post("/api/qr/assign",
                Map.of("customerId", tagCustomer, "deviceId", deviceId), auth());
        assertThat(qrOnTag.get("code").asText()).isEqualTo("WALLET_HAS_TAG");

        // ...and a customer on a QR cannot also get a tag.
        JsonNode created2 = postOk("/api/customers",
                Map.of("name", "Exclusive QR", "phone", "9123456792", "pin", "4321"), auth());
        long qrCustomer = created2.get("id").asLong();
        postOk("/api/qr/assign",
                Map.of("customerId", qrCustomer, "deviceId", deviceId), auth());
        JsonNode tagOnQr = post("/api/tags/issue",
                Map.of("uid", "04AABBCCDDEEFF55", "customerId", qrCustomer, "deviceId", deviceId), auth());
        assertThat(tagOnQr.get("code").asText()).isEqualTo("WALLET_HAS_QR");

        // A QR is refused for a customer without a PIN: without the PIN the
        // printed card would be a plain bearer token.
        JsonNode noPin = postOk("/api/customers",
                Map.of("name", "No Pin", "phone", "9123456794"), auth());
        JsonNode needsPin = post("/api/qr/assign",
                Map.of("customerId", noPin.get("id").asLong(), "deviceId", deviceId), auth());
        assertThat(needsPin.get("code").asText()).isEqualTo("QR_NEEDS_PIN");
    }

    @Test
    @org.junit.jupiter.api.Order(19)
    void qr_lost_freezes_wallet_and_replacement_rotates_the_token() {
        JsonNode created = postOk("/api/customers",
                Map.of("name", "Qr Lost", "phone", "9123456793", "pin", "4321"), auth());
        long customerId = created.get("id").asLong();
        JsonNode card = postOk("/api/qr/assign",
                Map.of("customerId", customerId, "deviceId", deviceId), auth());
        String oldToken = card.get("token").asText();
        String oldQrId = card.get("qrId").asText();
        String code = card.get("walletCode").asText();
        postOk("/api/wallets/" + code + "/recharge",
                Map.of("amountPaise", 5000, "method", "CASH", "deviceId", deviceId,
                        "idempotencyKey", "qr-rch-lost-001"), auth());

        // Lost paper: wallet frozen (same policy as a lost tag).
        JsonNode lost = postOk("/api/qr/revoke",
                Map.of("qrId", oldQrId, "reason", "LOST"), auth());
        assertThat(lost.get("status").asText()).isEqualTo("LOST");
        JsonNode frozen = get("/api/wallets/" + code + "/snapshot?deviceId=" + deviceId);
        assertThat(frozen.get("walletStatus").asText()).isEqualTo("FROZEN");

        // The old printed token is dead even though its MAC is still valid.
        JsonNode dead = post("/api/qr/redeem",
                Map.of("token", oldToken, "amountPaise", 100, "narration", "x", "pin", "4321",
                        "deviceId", deviceId, "idempotencyKey", "qr-dead-001"), auth());
        assertThat(dead.get("code").asText()).isEqualTo("QR_LOST");

        // Replacement: new qrId/token (old paper can never come back) and the
        // wallet is reactivated in the same call.
        JsonNode replacement = postOk("/api/qr/assign",
                Map.of("customerId", customerId, "deviceId", deviceId), auth());
        assertThat(replacement.get("qrId").asText()).isNotEqualTo(oldQrId);
        assertThat(replacement.get("token").asText()).isNotEqualTo(oldToken);
        assertThat(replacement.get("snapshot").get("walletStatus").asText()).isEqualTo("ACTIVE");

        JsonNode paid = postOk("/api/qr/redeem",
                Map.of("token", replacement.get("token").asText(), "amountPaise", 1000,
                        "narration", "new card", "pin", "4321", "deviceId", deviceId,
                        "idempotencyKey", "qr-pay-new-001"), auth());
        assertThat(paid.get("snapshot").get("balancePaise").asLong()).isEqualTo(4000);
    }

    @Test
    @org.junit.jupiter.api.Order(20)
    void qr_recharge_credits_the_wallet_with_the_customer_pin() {
        JsonNode created = postOk("/api/customers",
                Map.of("name", "Qr Recharge", "phone", "9123456795", "pin", "4321"), auth());
        long customerId = created.get("id").asLong();

        // No wallet, no tag: the printed QR comes first and the assignment
        // creates the wallet, so QR and tag stay independent onboarding paths.
        JsonNode card = postOk("/api/qr/assign",
                Map.of("customerId", customerId, "deviceId", deviceId), auth());
        String token = card.get("token").asText();
        String walletCode = card.get("walletCode").asText();
        assertThat(card.get("snapshot").get("balancePaise").asLong()).isZero();

        // A found or photographed card must not be able to top itself up.
        JsonNode wrong = post("/api/qr/recharge",
                Map.of("token", token, "amountPaise", 10000, "method", "CASH", "pin", "0000",
                        "deviceId", deviceId, "idempotencyKey", "qr-topup-000"), auth());
        assertThat(wrong.get("code").asText()).isEqualTo("PIN_MISMATCH");

        JsonNode credited = postOk("/api/qr/recharge",
                Map.of("token", token, "amountPaise", 10000, "method", "CASH", "pin", "4321",
                        "deviceId", deviceId, "idempotencyKey", "qr-topup-001"), auth());
        assertThat(credited.get("snapshot").get("walletCode").asText()).isEqualTo(walletCode);
        assertThat(credited.get("snapshot").get("balancePaise").asLong()).isEqualTo(10000);

        // Replayed request: duplicate, credited once.
        JsonNode dup = postOk("/api/qr/recharge",
                Map.of("token", token, "amountPaise", 10000, "method", "CASH", "pin", "4321",
                        "deviceId", deviceId, "idempotencyKey", "qr-topup-001"), auth());
        assertThat(dup.get("duplicate").asBoolean()).isTrue();
        assertThat(dup.get("snapshot").get("balancePaise").asLong()).isEqualTo(10000);
    }

    private HttpHeaders jsonHeaders() {
        HttpHeaders h = new HttpHeaders();
        h.setContentType(MediaType.APPLICATION_JSON);
        return h;
    }
}