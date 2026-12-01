package com.nfcwallet.auth;

import com.fasterxml.jackson.annotation.JsonProperty;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/auth")
@RequiredArgsConstructor
public class AuthController {

    private final AuthService authService;

    public record LoginRequest(@NotBlank String username, @NotBlank String password) {}
    public record RefreshRequest(@NotBlank String refreshToken) {}

    // flat projection for the app
    public record LoginResponse(String accessToken, String refreshToken, long expiresInSeconds,
                                Long userId, String username, String role, Long merchantId) {}

    @PostMapping("/login")
    public LoginResponse login(@Valid @RequestBody LoginRequest req) {
        AuthService.TokenPair p = authService.login(req.username(), req.password());
        return new LoginResponse(p.accessToken(), p.refreshToken(), p.expiresInSeconds(),
                p.userId(), p.username(), p.role(), p.merchantId());
    }

    @PostMapping("/refresh")
    public LoginResponse refresh(@Valid @RequestBody RefreshRequest req) {
        AuthService.TokenPair p = authService.refresh(req.refreshToken());
        return new LoginResponse(p.accessToken(), p.refreshToken(), p.expiresInSeconds(),
                p.userId(), p.username(), p.role(), p.merchantId());
    }

    @PostMapping("/logout")
    public void logout(@Valid @RequestBody RefreshRequest req) {
        authService.logout(req.refreshToken());
    }
}
