package com.nfcwallet.wallet;

import org.springframework.security.crypto.password.PasswordEncoder;

/** PIN verification for QR-based deduction. Kept separate so the hashing policy is explicit. */
public final class CustomerPinVerifier {

    private static final PasswordEncoder ENCODER = new org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder();

    private CustomerPinVerifier() {}

    public static String hash(String pin) {
        return ENCODER.encode(pin);
    }

    public static boolean matches(String rawPin, String hash) {
        return ENCODER.matches(rawPin, hash);
    }
}
