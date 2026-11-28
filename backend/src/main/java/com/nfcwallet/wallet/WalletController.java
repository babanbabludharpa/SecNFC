package com.nfcwallet.wallet;

import com.nfcwallet.config.JwtAuthFilter;
import com.nfcwallet.ledger.Journal;
import com.nfcwallet.ledger.PaymentTxn;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import jakarta.validation.constraints.Size;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/api/wallets")
@RequiredArgsConstructor
public class WalletController {

    private final WalletService walletService;

    public record RechargeRequest(@NotNull @Positive Long amountPaise,
                                  @NotBlank String method, // CASH | MOCK_UPI
                                  @NotNull Long deviceId,
                                  @NotBlank @Size(max = 64) String idempotencyKey,
                                  Integer tagCounter) {}

    public record DeductRequest(@NotNull @Positive Long amountPaise,
                                 @Size(max = 140) String narration,
                                 @NotBlank String channel, // NFC | QR
                                 @Size(max = 6) String pin,
                                 Integer tagCounter,
                                 @NotNull Long deviceId,
                                 @NotBlank @Size(max = 64) String idempotencyKey) {}

    @PostMapping("/{code}/recharge")
    public WalletService.WalletOpResponse recharge(@PathVariable String code, @Valid @RequestBody RechargeRequest req) {
        Journal.Channel method = parseMethod(req.method());
        JwtAuthFilter.Principal principal = JwtAuthFilter.current();
        return walletService.recharge(code, new WalletService.RechargeCommand(
                req.amountPaise(), method, req.deviceId(), req.idempotencyKey(), principal.userId(),
                req.tagCounter(), null));
    }

    @PostMapping("/{code}/deduct")
    public WalletService.WalletOpResponse deduct(@PathVariable String code, @Valid @RequestBody DeductRequest req) {
        PaymentTxn.Channel channel = switch (req.channel().toUpperCase()) {
            case "NFC" -> PaymentTxn.Channel.NFC;
            case "QR" -> PaymentTxn.Channel.QR;
            default -> throw com.nfcwallet.common.Errors.badRequest("INVALID_CHANNEL", "channel must be NFC or QR");
        };
        JwtAuthFilter.Principal principal = JwtAuthFilter.current();
        return walletService.deduct(code, new WalletService.DeductCommand(
                req.amountPaise(), req.narration(), channel, req.pin(), req.tagCounter(),
                req.deviceId(), req.idempotencyKey(), principal.userId()));
    }

    @GetMapping("/{code}/snapshot")
    public WalletService.SnapshotDto snapshot(@PathVariable String code, @RequestParam long deviceId) {
        return walletService.snapshot(code, deviceId);
    }

    private Journal.Channel parseMethod(String method) {
        return switch (method.toUpperCase()) {
            case "CASH" -> Journal.Channel.CASH;
            case "MOCK_UPI" -> Journal.Channel.MOCK_UPI;
            default -> throw com.nfcwallet.common.Errors.badRequest("INVALID_METHOD", "method must be CASH or MOCK_UPI");
        };
    }
}
