package com.nfcwallet.device;

import com.nfcwallet.common.Errors;
import com.nfcwallet.config.JwtAuthFilter;
import com.nfcwallet.keys.KeyVault;
import com.nfcwallet.ledger.LedgerService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/devices")
@RequiredArgsConstructor
public class DeviceController {

    private final DeviceService deviceService;

    public record EnrollRequest(@NotBlank @Size(max = 80) String name,
                                @NotBlank String publicKey) {}

    public record EnrollResponse(long deviceId, String name, String status) {}

    @PostMapping("/enroll")
    public EnrollResponse enroll(@Valid @RequestBody EnrollRequest req) {
        var d = deviceService.enroll(req.name(), req.publicKey());
        return new EnrollResponse(d.getId(), d.getName(), d.getStatus().name());
    }

    public record RevokeResponse(long deviceId, String status) {}

    @PostMapping("/{id}/revoke")
    public RevokeResponse revoke(@PathVariable long id) {
        var d = deviceService.revoke(id);
        return new RevokeResponse(d.getId(), d.getStatus().name());
    }
}
