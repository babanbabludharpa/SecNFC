package com.nfcwallet.device;

import com.nfcwallet.common.ApiException;
import com.nfcwallet.common.Errors;
import com.nfcwallet.config.JwtAuthFilter;
import com.nfcwallet.keys.KeyVault;
import com.nfcwallet.ledger.LedgerService;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.security.PublicKey;
import java.time.LocalDateTime;
import java.util.Base64;

@Service
@RequiredArgsConstructor
public class DeviceService {

    private final PosDeviceRepository devices;
    private final KeyVault keyVault;
    private final LedgerService ledger;

    /**
     * Enroll a POS device with its EC P-256 public key (X509 base64).
     * The private half lives only in the device keystore and signs offline transactions.
     */
    @Transactional
    public PosDevice enroll(String name, String publicKeyBase64) {
        JwtAuthFilter.Principal principal = JwtAuthFilter.current();
        try {
            PublicKey parsed = keyVault.parsePublic(normalize(publicKeyBase64));
            if (!"EC".equals(parsed.getAlgorithm())) {
                throw Errors.badRequest("INVALID_KEY", "Public key must be an EC key");
            }
        } catch (ApiException e) {
            throw e;
        } catch (Exception e) {
            throw Errors.badRequest("INVALID_KEY", "Public key is not a valid X509 EC key: " + e.getMessage());
        }

        PosDevice device = devices.save(PosDevice.builder()
                .merchantId(principal.merchantId())
                .name(name)
                .publicKey(normalize(publicKeyBase64))
                .status(PosDevice.Status.ACTIVE)
                .enrolledAt(LocalDateTime.now())
                .build());

        ledger.audit("USER", String.valueOf(principal.userId()), "DEVICE_ENROLL",
                "deviceId=" + device.getId() + " name=" + name);
        return device;
    }

    @Transactional
    public PosDevice revoke(long id) {
        PosDevice d = devices.findById(id)
                .orElseThrow(() -> Errors.notFound("Device not found"));
        d.setStatus(PosDevice.Status.REVOKED);
        devices.save(d);
        ledger.audit("USER", String.valueOf(JwtAuthFilter.current().userId()), "DEVICE_REVOKE", "deviceId=" + id);
        return d;
    }

    public PosDevice requireActive(long deviceId) {
        PosDevice d = devices.findById(deviceId)
                .orElseThrow(() -> Errors.notFound("POS device not found (enroll this device first)"));
        if (d.getStatus() != PosDevice.Status.ACTIVE) {
            throw Errors.forbidden("DEVICE_REVOKED", "POS device has been revoked");
        }
        return d;
    }

    private static String normalize(String base64) {
        return base64 == null ? "" : base64.replaceAll("\\s", "");
    }
}
