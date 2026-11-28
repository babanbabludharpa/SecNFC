package com.nfcwallet.qr;

import com.nfcwallet.config.JwtAuthFilter;
import com.nfcwallet.wallet.WalletService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import jakarta.validation.constraints.Size;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.Optional;

/**
 * Printed QR cards.
 *
 * A customer is onboarded with EITHER an NFC tag ({@code /api/tags/issue}) OR a
 * printed QR ({@code /api/qr/assign}) - the two endpoints refuse each other's
 * live credentials, so a wallet can never be reachable two ways at once.
 */
@RestController
@RequestMapping("/api/qr")
@RequiredArgsConstructor
public class QrController {

    private final QrCredentialService qrService;

    public record AssignRequest(@NotNull Long customerId, @NotNull Long deviceId) {}

    /** Assign (or return) the customer's printed QR. Idempotent. */
    @PostMapping("/assign")
    public QrCredentialService.QrCardDto assign(@Valid @RequestBody AssignRequest req) {
        return qrService.assign(req.customerId(), req.deviceId());
    }

    public record CardRequest(@NotBlank String qrId, @NotNull Long deviceId) {}

    /** Re-render the token for another print of the same physical QR. */
    @PostMapping("/reprint")
    public QrCredentialService.QrCardDto reprint(@Valid @RequestBody CardRequest req) {
        return qrService.reprint(req.qrId(), req.deviceId());
    }

    public record RevokeRequest(@NotBlank String qrId, String reason) {}

    /** Revoke or report lost: freezes the wallet, the printed qrId stops resolving. */
    @PostMapping("/revoke")
    public QrCredentialService.StatusDto revoke(@Valid @RequestBody RevokeRequest req) {
        return qrService.revoke(req.qrId(), req.reason());
    }

    /** The customer's current QR credential (404-free: empty body fields when none). */
    @GetMapping("/customer/{customerId}")
    public ResponseEntity<QrCredentialService.QrCardDto> forCustomer(@PathVariable long customerId) {
        Optional<QrCredentialService.QrCardDto> card = qrService.forCustomer(customerId);
        return card.map(ResponseEntity::ok).orElseGet(() -> ResponseEntity.noContent().build());
    }

    public record RedeemRequest(@NotBlank String token,
                                @NotNull @Positive Long amountPaise,
                                @Size(max = 140) String narration,
                                @NotBlank @Size(min = 4, max = 6) String pin,
                                @NotNull Long deviceId,
                                @NotBlank @Size(max = 64) String idempotencyKey) {}

    /**
     * Pay with a scanned printed QR. Online only by design: the token is a
     * pointer, the authorization is the live balance + the customer PIN.
     */
    @PostMapping("/redeem")
    public QrCredentialService.RedeemDto redeem(@Valid @RequestBody RedeemRequest req) {
        JwtAuthFilter.Principal principal = JwtAuthFilter.current();
        return qrService.redeem(req.token(), req.amountPaise(), req.narration(), req.pin(),
                req.deviceId(), req.idempotencyKey(), principal.userId());
    }

    public record RechargeRequest(@NotBlank String token,
                                  @NotNull @Positive Long amountPaise,
                                  @NotBlank String method, // CASH | MOCK_UPI
                                  @NotBlank @Size(min = 4, max = 6) String pin,
                                  @NotNull Long deviceId,
                                  @NotBlank @Size(max = 64) String idempotencyKey) {}

    /**
     * Credit the wallet found by a scanned printed QR. PIN-authorized, exactly
     * like a QR payment: the paper is a pointer, never a bearer credit token.
     */
    @PostMapping("/recharge")
    public WalletService.WalletOpResponse recharge(@Valid @RequestBody RechargeRequest req) {
        JwtAuthFilter.Principal principal = JwtAuthFilter.current();
        return qrService.recharge(req.token(), req.amountPaise(), req.method(), req.pin(),
                req.deviceId(), req.idempotencyKey(), principal.userId());
    }
}
