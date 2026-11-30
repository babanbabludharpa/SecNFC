package com.nfcwallet.customer;

import com.nfcwallet.config.JwtAuthFilter;
import com.nfcwallet.ledger.LedgerService;
import com.nfcwallet.tag.NfcTag;
import com.nfcwallet.wallet.Wallet;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.*;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;

@RestController
@RequestMapping("/api/customers")
@RequiredArgsConstructor
public class CustomerController {

    private final CustomerService customers;
    private final LedgerService ledger;
    private final com.nfcwallet.qr.QrCredentialRepository qrCredentials;

    /** How many recent movements the customer screen shows. */
    private static final int HISTORY_LIMIT = 10;

    public record CreateCustomerRequest(
            @NotBlank @Size(max = 120) String name,
            @NotBlank @Pattern(regexp = "^[6-9]\\d{9}$", message = "phone must be a 10-digit Indian mobile number") String phone,
            @Pattern(regexp = "^$|\\d{4,6}", message = "PIN must be 4-6 digits") String pin) {}

    public record WalletView(String code, long balancePaise, long maxTxnPaise, long maxTxnOfflinePaise,
                             long offlineCapPaise, int offlineTxnLimit, LocalDateTime validUntil,
                             String status, String tagUid, String tagStatus,
                             String qrId, String qrStatus) {}

    public record TxnView(long id, long amountPaise, String narration, String channel,
                          boolean offline, LocalDateTime createdAt, long merchantId,
                          String direction, String type) {}

    public record CustomerSummary(long id, String name, String phone, String status,
                                  String walletCode, Long balancePaise, boolean hasTag, boolean hasQr) {}

    public record CustomerDetail(long id, String name, String phone, String status, LocalDateTime createdAt,
                                 WalletView wallet, List<TxnView> txns) {}

    @PostMapping
    public CustomerSummary create(@Valid @RequestBody CreateCustomerRequest req) {
        Customer c = customers.create(req.name(), req.phone(), req.pin());
        return summary(c, null, null);
    }

    @GetMapping
    public List<CustomerSummary> search(@RequestParam(required = false, defaultValue = "") String q,
                                        @RequestParam(required = false, defaultValue = "20") int limit) {
        int capped = Math.min(Math.max(limit, 1), 50);
        return customers.search(q, capped).stream()
                .map(c -> {
                    Optional<Wallet> w = customers.walletOf(c);
                    Optional<NfcTag> t = w.flatMap(customers::tagOf);
                    return summary(c, w.orElse(null), t.orElse(null));
                })
                .toList();
    }

    @GetMapping("/{id}")
    public CustomerDetail detail(@PathVariable long id) {
        Customer c = customers.require(id);
        Optional<Wallet> wOpt = customers.walletOf(c);
        if (wOpt.isEmpty()) {
            return new CustomerDetail(c.getId(), c.getName(), c.getPhone(), c.getStatus().name(),
                    c.getCreatedAt(), null, List.of());
        }
        Wallet w = wOpt.get();
        NfcTag t = customers.tagOf(w).orElse(null);
        com.nfcwallet.qr.QrCredential qr = qrCredentials.findByWalletId(w.getId()).orElse(null);
        WalletView view = new WalletView(w.getCode(), w.getBalancePaise(), w.getMaxTxnPaise(),
                w.getMaxTxnOfflinePaise(), w.getOfflineCapPaise(), w.getOfflineTxnLimit(),
                w.getValidUntil(), w.getStatus().name(),
                t == null ? null : t.getUid(), t == null ? null : t.getStatus().name(),
                qr == null ? null : qr.getQrId(), qr == null ? null : qr.getStatus().name());
        List<TxnView> txns = ledger.walletHistory(w.getCode(), HISTORY_LIMIT).stream()
                .map(x -> new TxnView(x.id(), x.amountPaise(), x.narration(), x.channel(),
                        x.offline(), x.createdAt(), x.merchantId() == null ? 0L : x.merchantId(),
                        x.credit() ? "CREDIT" : "DEBIT", x.type()))
                .toList();
        return new CustomerDetail(c.getId(), c.getName(), c.getPhone(), c.getStatus().name(),
                c.getCreatedAt(), view, txns);
    }

    private CustomerSummary summary(Customer c, Wallet w, NfcTag t) {
        boolean hasQr = w != null && qrCredentials.findByWalletId(w.getId())
                .filter(q -> q.getStatus() == com.nfcwallet.qr.QrCredential.Status.ACTIVE)
                .isPresent();
        return new CustomerSummary(c.getId(), c.getName(), c.getPhone(), c.getStatus().name(),
                w == null ? null : w.getCode(), w == null ? null : w.getBalancePaise(),
                t != null, hasQr);
    }
}
