package com.nfcwallet.keys;

import com.nfcwallet.common.Errors;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import javax.crypto.Cipher;
import javax.crypto.KeyAgreement;
import javax.crypto.Mac;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.X509EncodedKeySpec;
import java.util.Base64;

/**
 * POC key vault.
 *
 * - Master key (MK) comes from config/env; production must move it to KMS/HSM.
 * - Per-wallet AES key: K_w = HKDF-SHA256(MK, salt="nfcwallet-wallet", info=walletCode) - never stored, derived on demand.
 * - Key delivery to POS: ECIES - server generates an ephemeral EC key, ECDH with the device public key,
 *   derives an AES-GCM wrapping key, encrypts K_w. Only the enrolled device (private key in its keystore)
 *   can unwrap. The app keeps K_w in RAM only.
 * - Device signatures (offline txns): ECDSA P-256 / SHA-256 over the canonical transaction string.
 */
@Service
public class KeyVault {

    private static final String EC_ALGO = "EC";
    private static final String CURVE = "secp256r1";

    private final byte[] masterKey;

    public KeyVault(@Value("${app.master-key}") String masterKeyB64) {
        byte[] mk = Base64.getDecoder().decode(masterKeyB64);
        if (mk.length < 32) {
            throw new IllegalStateException("app.master-key must decode to at least 32 bytes");
        }
        this.masterKey = mk;
    }

    /** Derive the per-wallet AES-256 key. */
    public SecretKey walletKey(String walletCode) {
        byte[] info = walletCode.getBytes(StandardCharsets.US_ASCII);
        byte[] key = hkdfSha256(masterKey, "nfcwallet-wallet".getBytes(StandardCharsets.US_ASCII), info, 32);
        return new SecretKeySpec(key, "AES");
    }

    public record WrappedKey(String ephPublicKeyBase64, String ivBase64, String cipherTextBase64) {}

    /** Wrap a secret to a device public key (X509 base64) using ECIES + AES-GCM. */
    public WrappedKey wrapToDevice(SecretKey secret, String devicePublicKeyBase64) {
        try {
            PublicKey devicePub = parsePublic(devicePublicKeyBase64);
            KeyPair eph = generateEphemeralEc();

            byte[] shared = ecdh(eph.getPrivate(), devicePub);
            byte[] kek = hkdfSha256(shared, "nfcwallet-wrap".getBytes(StandardCharsets.US_ASCII), new byte[0], 32);

            byte[] iv = randomBytes(12);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(kek, "AES"), new GCMParameterSpec(128, iv));
            byte[] ct = cipher.doFinal(secret.getEncoded());

            return new WrappedKey(
                    Base64.getEncoder().encodeToString(eph.getPublic().getEncoded()),
                    Base64.getEncoder().encodeToString(iv),
                    Base64.getEncoder().encodeToString(ct));
        } catch (GeneralSecurityException e) {
            throw Errors.conflict("KEY_WRAP_FAILED", "Failed to wrap key for device: " + e.getMessage());
        }
    }

    /** Verify a device's ECDSA/SHA-256 signature over the canonical message (DER-encoded signature). */
    public boolean verifyDeviceSignature(String devicePublicKeyBase64, String canonicalMessage, byte[] derSignature) {
        try {
            PublicKey pub = parsePublic(devicePublicKeyBase64);
            Signature sig = Signature.getInstance("SHA256withECDSA");
            sig.initVerify(pub);
            sig.update(canonicalMessage.getBytes(StandardCharsets.UTF_8));
            return sig.verify(derSignature);
        } catch (GeneralSecurityException e) {
            return false;
        }
    }

    public PublicKey parsePublic(String x509Base64) throws GeneralSecurityException {
        byte[] der = Base64.getDecoder().decode(x509Base64);
        return KeyFactory.getInstance(EC_ALGO).generatePublic(new X509EncodedKeySpec(der));
    }

    private static KeyPair generateEphemeralEc() throws GeneralSecurityException {
        KeyPairGenerator kpg = KeyPairGenerator.getInstance(EC_ALGO);
        kpg.initialize(new ECGenParameterSpec(CURVE));
        return kpg.generateKeyPair();
    }

    private static byte[] ecdh(PrivateKey priv, PublicKey pub) throws GeneralSecurityException {
        KeyAgreement ka = KeyAgreement.getInstance("ECDH");
        ka.init(priv);
        ka.doPhase(pub, true);
        byte[] secret = ka.generateSecret();
        // Normalize to exactly 32 bytes, big-endian, leading-zero padded.
        // JCA may strip leading zeros; the Dart side (pointycastle) pads to 32 bytes,
        // so both sides must agree byte-for-byte before HKDF.
        byte[] normalized = new byte[32];
        if (secret.length >= 32) {
            System.arraycopy(secret, secret.length - 32, normalized, 0, 32);
        } else {
            System.arraycopy(secret, 0, normalized, 32 - secret.length, secret.length);
        }
        return normalized;
    }

    /**
     * Reference implementation of the Dart-side unwrap (tests + documentation):
     * ECDH(devicePriv, ephPub) -> HKDF -> AES-GCM decrypt -> the wrapped secret.
     */
    public byte[] unwrapForKeyAgreement(PrivateKey devicePriv, WrappedKey wrapped) throws GeneralSecurityException {
        PublicKey ephPub = parsePublic(wrapped.ephPublicKeyBase64());
        byte[] shared = ecdh(devicePriv, ephPub);
        byte[] kek = hkdfSha256(shared, "nfcwallet-wrap".getBytes(StandardCharsets.US_ASCII), new byte[0], 32);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(kek, "AES"),
                new GCMParameterSpec(128, Base64.getDecoder().decode(wrapped.ivBase64())));
        return cipher.doFinal(Base64.getDecoder().decode(wrapped.cipherTextBase64()));
    }

    public static byte[] randomBytes(int n) {
        byte[] b = new byte[n];
        new SecureRandom().nextBytes(b);
        return b;
    }

    /** RFC 5869 HKDF with HMAC-SHA256 (extract-then-expand). */
    public static byte[] hkdfSha256(byte[] ikm, byte[] salt, byte[] info, int length) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(salt, "HmacSHA256"));
            byte[] prk = mac.doFinal(ikm);

            mac.init(new SecretKeySpec(prk, "HmacSHA256"));
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] t = new byte[0];
            int counter = 1;
            while (out.size() < length) {
                mac.update(t);
                mac.update(info);
                mac.update((byte) counter++);
                t = mac.doFinal();
                out.write(t, 0, t.length);
            }
            byte[] result = new byte[length];
            System.arraycopy(out.toByteArray(), 0, result, 0, length);
            return result;
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException("HKDF failure", e);
        }
    }
}
