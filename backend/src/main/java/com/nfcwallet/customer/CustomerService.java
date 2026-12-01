package com.nfcwallet.customer;

import com.nfcwallet.common.Errors;
import com.nfcwallet.ledger.LedgerService;
import com.nfcwallet.ledger.PaymentTxn;
import com.nfcwallet.tag.NfcTag;
import com.nfcwallet.tag.NfcTagRepository;
import com.nfcwallet.wallet.Wallet;
import com.nfcwallet.wallet.WalletRepository;
import lombok.RequiredArgsConstructor;
import org.springframework.data.domain.PageRequest;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;

@Service
@RequiredArgsConstructor
public class CustomerService {

    private final CustomerRepository customers;
    private final WalletRepository wallets;
    private final NfcTagRepository tags;
    private final PaymentTxnService txnView;
    private final PasswordEncoder passwordEncoder;

    @Transactional
    public Customer create(String name, String phone, String pin) {
        if (customers.existsByPhone(phone)) {
            throw Errors.conflict("PHONE_TAKEN", "A customer with this phone number already exists");
        }
        return customers.save(Customer.builder()
                .merchantId(1L) // POC: single merchant network
                .name(name.trim())
                .phone(phone)
                .pinHash(pin == null || pin.isBlank() ? null : passwordEncoder.encode(pin))
                .pinFailures(0)
                .status(Customer.Status.ACTIVE)
                .createdAt(LocalDateTime.now())
                .build());
    }

    public List<Customer> search(String query, int limit) {
        String q = query == null ? "" : query.trim();
        return customers.search(Customer.Status.ACTIVE, q, PageRequest.of(0, limit)).getContent();
    }

    public Customer require(long id) {
        return customers.findById(id)
                .orElseThrow(() -> Errors.notFound("Customer not found"));
    }

    public Optional<Wallet> walletOf(Customer customer) {
        return wallets.findByCustomerId(customer.getId());
    }

    public Optional<NfcTag> tagOf(Wallet wallet) {
        return tags.findByWalletId(wallet.getId());
    }

    public List<PaymentTxn> recentTxns(Wallet wallet, int limit) {
        return txnView.recent(wallet.getId(), limit);
    }
}
