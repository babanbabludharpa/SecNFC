package com.nfcwallet.sync;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/api/sync")
@RequiredArgsConstructor
public class SyncController {

    private final SyncService syncService;

    public record ItemDto(@NotBlank String idempotencyKey,
                          @NotBlank String walletCode,
                          @NotNull Long amountPaise,
                          @NotNull Integer counter,
                          @NotNull Long timestampMs,
                          String narration,
                          @NotBlank String signatureBase64) {}

    public record RequestDto(@NotNull Long deviceId, @NotNull List<ItemDto> items) {}

    @PostMapping
    public SyncService.SyncResponse sync(@Valid @RequestBody RequestDto req) {
        List<SyncService.Item> items = req.items() == null ? List.of() : req.items().stream()
                .map(i -> new SyncService.Item(i.idempotencyKey(), i.walletCode(), i.amountPaise(),
                        i.counter(), i.timestampMs(), i.narration(), i.signatureBase64()))
                .toList();
        return syncService.sync(new SyncService.SyncRequest(req.deviceId(), items));
    }
}
