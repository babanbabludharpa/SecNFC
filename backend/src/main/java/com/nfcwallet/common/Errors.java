package com.nfcwallet.common;

public final class Errors {
    private Errors() {}

    public static ApiException notFound(String message) { return new ApiException(404, "NOT_FOUND", message); }
    public static ApiException badRequest(String code, String message) { return new ApiException(400, code, message); }
    public static ApiException unauthorized(String message) { return new ApiException(401, "UNAUTHORIZED", message); }
    public static ApiException forbidden(String code, String message) { return new ApiException(403, code, message); }
    public static ApiException conflict(String code, String message) { return new ApiException(409, code, message); }
    public static ApiException unprocessable(String code, String message) { return new ApiException(422, code, message); }
}
