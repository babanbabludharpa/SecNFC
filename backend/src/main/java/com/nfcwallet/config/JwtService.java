package com.nfcwallet.config;

import io.jsonwebtoken.Claims;
import io.jsonwebtoken.JwtException;
import io.jsonwebtoken.Jwts;
import io.jsonwebtoken.security.Keys;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import javax.crypto.SecretKey;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.Base64;
import java.util.Date;

@Service
public class JwtService {

    private final SecretKey key;
    private final long accessMinutes;

    public JwtService(@Value("${app.jwt-secret}") String secretB64,
                      @Value("${app.access-token-minutes:15}") long accessMinutes) {
        byte[] decoded = Base64.getDecoder().decode(secretB64);
        if (decoded.length < 32) {
            throw new IllegalStateException("app.jwt-secret must decode to at least 32 bytes");
        }
        this.key = Keys.hmacShaKeyFor(decoded);
        this.accessMinutes = accessMinutes;
    }

    public record TokenClaims(String subject, Long userId, Long merchantId, String role) {}

    public String issueAccessToken(String subject, Long userId, Long merchantId, String role) {
        Instant now = Instant.now();
        return Jwts.builder()
                .subject(subject)
                .claim("uid", userId)
                .claim("mid", merchantId)
                .claim("role", role)
                .issuedAt(Date.from(now))
                .expiration(Date.from(now.plusSeconds(accessMinutes * 60)))
                .signWith(key)
                .compact();
    }

    /** @return claims, or null when the token is invalid or expired. */
    public TokenClaims parse(String token) {
        try {
            Claims c = Jwts.parser().verifyWith(key).build().parseSignedClaims(token).getPayload();
            return new TokenClaims(
                    c.getSubject(),
                    c.get("uid", Long.class),
                    c.get("mid", Long.class),
                    c.get("role", String.class));
        } catch (JwtException | IllegalArgumentException e) {
            return null;
        }
    }

    public long getAccessMinutes() { return accessMinutes; }
}
