package com.nfcwallet.qr;

import com.nfcwallet.common.Errors;
import com.nfcwallet.keys.KeyVault;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.Locale;
import java.util.regex.Pattern;

/**
 * Printable QR tokens.
 *
 * A printed QR is static: it cannot carry a counter, a balance or an offline
 * window, and anyone can photograph it. So the only thing worth printing is an
 * opaque identifier that is useless without the server and the customer PIN:
 *
 *     NWQ1.<qrId: 26 base32 chars (128 random bits)>.<MAC: 26 base32 chars>
 *
 * Properties that matter:
 *  - No wallet code, name, balance or phone number on the printed surface, so a
 *    photographed card leaks nothing.
 *  - The MAC (HMAC-SHA256 over the master key, truncated to 128 bits) lets the
 *    server reject forged or enumerated tokens before any database lookup, and
 *    lets a future offline POS verify the token shape locally.
 *  - The version prefix reserves a compatible slot for an offline format later:
 *    "NWQ2" would carry an epoch / voucher counter in front of the MAC.
 *  - Crockford base32 keeps the token inside QR "alphanumeric" mode, so a
 *    58-character payload fits a version-4 QR at error-correction level Q -
 *    ~24 mm printed, which survives a 58 mm thermal roll and cheap scanners.
 */
@Service
public class QrTokenService {

    private static final char VERSION = '1';
    private static final String PREFIX = "NWQ" + VERSION;
    private static final int QR_ID_CHARS = 26;   // 128 bits of entropy
    private static final int MAC_CHARS = 26;     // 128-bit truncated HMAC

    /** digits + uppercase only: QR alphanumeric mode, no lowercase/URL ambiguity. */
    private static final char[] ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ".toCharArray();

    private static final Pattern TOKEN = Pattern.compile(
            "^NWQ1\\.[0-9A-Z]{" + QR_ID_CHARS + "}\\.[0-9A-Z]{" + MAC_CHARS + "}$");

    private static final SecureRandom RANDOM = new SecureRandom();

    private final byte[] macKey;

    public QrTokenService(@Value("${app.master-key}") String masterKeyB64) {
        byte[] mk = Base64.getDecoder().decode(masterKeyB64);
        if (mk.length < 32) {
            throw new IllegalStateException("app.master-key must decode to at least 32 bytes");
        }
        // Domain-separated subkey: QR tokens can never be confused with wallet
        // keys or key-wrap material derived from the same master key.
        this.macKey = KeyVault.hkdfSha256(mk,
                "nfcwallet-qr-token".getBytes(StandardCharsets.US_ASCII), new byte[0], 32);
    }

    /** Fresh 128-bit id, 26 base32 characters. */
    public String newQrId() {
        byte[] raw = new byte[16];
        RANDOM.nextBytes(raw);
        return base32(raw);
    }

    /** Render the printable token for an existing id. */
    public String tokenFor(String qrId) {
        return PREFIX + "." + qrId + "." + mac(qrId);
    }

    /**
     * Validate a scanned token and return its qrId.
     * Throws QR_INVALID_TOKEN for anything that is not a genuine, untampered token.
     */
    public String requireQrId(String token) {
        String t = token == null ? "" : token.replaceAll("\\s", "").toUpperCase(Locale.ROOT);
        if (!TOKEN.matcher(t).matches()) {
            throw Errors.badRequest("QR_INVALID_TOKEN",
                    "This is not a wallet QR card. Scan the QR printed on the customer's card.");
        }
        String[] parts = t.split("\\.");
        String qrId = parts[1];
        byte[] expected = mac(qrId).getBytes(StandardCharsets.US_ASCII);
        byte[] actual = parts[2].getBytes(StandardCharsets.US_ASCII);
        // Constant-time compare: a timing oracle here would leak the MAC.
        if (!MessageDigest.isEqual(expected, actual)) {
            throw Errors.badRequest("QR_INVALID_TOKEN",
                    "This QR could not be verified. It was tampered with or copied from another scheme.");
        }
        return qrId;
    }

    /** Cheap shape check, used by logs/telemetry to classify a scanned payload. */
    public static boolean looksLikeWalletQr(String value) {
        return value != null && TOKEN.matcher(value.trim().toUpperCase(Locale.ROOT)).matches();
    }

    private String mac(String qrId) {
        try {
            Mac hmac = Mac.getInstance("HmacSHA256");
            hmac.init(new SecretKeySpec(macKey, "HmacSHA256"));
            byte[] full = hmac.doFinal(("qr|" + VERSION + "|" + qrId).getBytes(StandardCharsets.US_ASCII));
            byte[] truncated = new byte[16];
            System.arraycopy(full, 0, truncated, 0, 16);
            return base32(truncated);
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException("HMAC failure", e);
        }
    }

    /** RFC 4648-style base32 with the Crockford alphabet (26 chars per 16 bytes). */
    static String base32(byte[] data) {
        StringBuilder sb = new StringBuilder((data.length * 8 + 4) / 5);
        int buffer = 0;
        int bits = 0;
        for (byte b : data) {
            buffer = (buffer << 8) | (b & 0xFF);
            bits += 8;
            while (bits >= 5) {
                sb.append(ALPHABET[(buffer >>> (bits - 5)) & 31]);
                bits -= 5;
            }
        }
        if (bits > 0) {
            sb.append(ALPHABET[(buffer << (5 - bits)) & 31]);
        }
        return sb.toString();
    }
}
