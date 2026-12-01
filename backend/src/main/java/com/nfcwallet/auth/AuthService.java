package com.nfcwallet.auth;

import com.nfcwallet.common.Errors;
import com.nfcwallet.config.JwtService;
import com.nfcwallet.ledger.LedgerService;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.LocalDateTime;
import java.util.Base64;
import java.util.HexFormat;

@Service
@RequiredArgsConstructor
public class AuthService {

    public record TokenPair(String accessToken, String refreshToken, long expiresInSeconds,
                            Long userId, String username, String role, Long merchantId) {}

    private final MerchantUserRepository users;
    private final RefreshTokenRepository refreshTokens;
    private final JwtService jwtService;
    private final PasswordEncoder passwordEncoder;
    private final LedgerService ledger;
    private final SecureRandom random = new SecureRandom();

    @Value("${app.refresh-token-hours:12}")
    private long refreshHours;

    @Transactional
    public TokenPair login(String username, String password) {
        MerchantUser user = users.findByUsername(username)
                .orElseThrow(() -> Errors.unauthorized("Invalid username or password"));

        if (user.getStatus() != MerchantUser.Status.ACTIVE) {
            throw Errors.forbidden("ACCOUNT_DISABLED", "Account is disabled");
        }
        if (!passwordEncoder.matches(password, user.getPasswordHash())) {
            throw Errors.unauthorized("Invalid username or password");
        }
        TokenPair pair = issue(user);
        ledger.audit("USER", String.valueOf(user.getId()), "LOGIN", username);
        return pair;
    }

    /** Rotate: old refresh token is revoked, a new pair is issued. Reuse of a revoked token revokes nothing extra but is rejected. */
    @Transactional
    public TokenPair refresh(String refreshToken) {
        String hash = sha256Hex(refreshToken);
        RefreshToken stored = refreshTokens.findByTokenHash(hash)
                .orElseThrow(() -> Errors.unauthorized("Refresh token not recognized"));

        if (stored.getRevoked() || stored.getExpiresAt().isBefore(LocalDateTime.now())) {
            throw Errors.unauthorized("Refresh token expired or revoked");
        }
        MerchantUser user = users.findById(stored.getUserId())
                .orElseThrow(() -> Errors.unauthorized("User no longer exists"));
        if (user.getStatus() != MerchantUser.Status.ACTIVE) {
            throw Errors.forbidden("ACCOUNT_DISABLED", "Account is disabled");
        }
        stored.setRevoked(true);
        refreshTokens.save(stored);
        return issue(user);
    }

    @Transactional
    public void logout(String refreshToken) {
        refreshTokens.findByTokenHash(sha256Hex(refreshToken)).ifPresent(t -> {
            t.setRevoked(true);
            refreshTokens.save(t);
        });
    }

    private TokenPair issue(MerchantUser user) {
        String access = jwtService.issueAccessToken(user.getUsername(), user.getId(), user.getMerchantId(), user.getRole().name());

        byte[] raw = new byte[48];
        random.nextBytes(raw);
        String refresh = Base64.getUrlEncoder().withoutPadding().encodeToString(raw);

        refreshTokens.save(RefreshToken.builder()
                .userId(user.getId())
                .tokenHash(sha256Hex(refresh))
                .expiresAt(LocalDateTime.now().plusHours(refreshHours))
                .revoked(false)
                .createdAt(LocalDateTime.now())
                .build());

        return new TokenPair(access, refresh, jwtService.getAccessMinutes() * 60,
                user.getId(), user.getUsername(), user.getRole().name(), user.getMerchantId());
    }

    private static String sha256Hex(String value) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            return HexFormat.of().formatHex(md.digest(value.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }
}
