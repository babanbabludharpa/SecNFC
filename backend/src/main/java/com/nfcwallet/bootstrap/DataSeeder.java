package com.nfcwallet.bootstrap;

import com.nfcwallet.auth.MerchantUser;
import com.nfcwallet.auth.MerchantUserRepository;
import com.nfcwallet.ledger.AuditLog;
import com.nfcwallet.ledger.AuditLogRepository;
import com.nfcwallet.customer.Customer;
import com.nfcwallet.customer.CustomerRepository;
import com.nfcwallet.ledger.Journal;
import com.nfcwallet.ledger.JournalRepository;
import com.nfcwallet.ledger.LedgerEntry;
import com.nfcwallet.ledger.LedgerEntryRepository;
import com.nfcwallet.wallet.CustomerPinVerifier;
import com.nfcwallet.wallet.Wallet;
import com.nfcwallet.wallet.WalletRepository;
import com.nfcwallet.wallet.WalletService;
import jakarta.persistence.EntityManager;
import lombok.RequiredArgsConstructor;
import org.springframework.boot.CommandLineRunner;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.Map;

/**
 * Dev seed data (POC). Runs only when the merchant_users table is empty.
 *   admin / Admin@123   (ADMIN)
 *   cashier / Cash@123  (CASHIER)
 *   customer: Rahul Kumar 9876543210, PIN 1234, wallet with Rs 500 (mock UPI)
 *   customer: Priya Sharma 9812345678, no wallet yet (onboard via app)
 */
@Component
@RequiredArgsConstructor
// Demo accounts only. Set APP_SEED_DEMO=false on a production database so the
// known admin/Admin@123 and cashier/Cash@123 logins are never created.
@ConditionalOnProperty(name = "app.seed-demo", havingValue = "true", matchIfMissing = true)
public class DataSeeder implements CommandLineRunner {

    private final MerchantRepository merchants;
    private final MerchantUserRepository users;
    private final CustomerRepository customers;
    private final WalletRepository wallets;
    private final JournalRepository journals;
    private final LedgerEntryRepository entries;
    private final WalletService walletService;

    @Override
    @Transactional
    public void run(String... args) {
        if (users.count() > 0) {
            return;
        }

        Merchant merchant = merchants.save(Merchant.builder()
                .name("Demo Mart").code("DEMO01")
                .createdAt(LocalDateTime.now()).build());
        Long merchantId = merchant.getId();

        users.save(MerchantUser.builder()
                .merchantId(merchantId).username("admin")
                .passwordHash(new org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder().encode("Admin@123"))
                .role(MerchantUser.Role.ADMIN).status(MerchantUser.Status.ACTIVE)
                .createdAt(LocalDateTime.now()).build());
        users.save(MerchantUser.builder()
                .merchantId(merchantId).username("cashier")
                .passwordHash(new org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder().encode("Cash@123"))
                .role(MerchantUser.Role.CASHIER).status(MerchantUser.Status.ACTIVE)
                .createdAt(LocalDateTime.now()).build());

        Customer rahul = customers.save(Customer.builder()
                .merchantId(merchantId).name("Rahul Kumar").phone("9876543210")
                .pinHash(CustomerPinVerifier.hash("1234"))
                .pinFailures(0).status(Customer.Status.ACTIVE)
                .createdAt(LocalDateTime.now()).build());

        customers.save(Customer.builder()
                .merchantId(merchantId).name("Priya Sharma").phone("9812345678")
                .pinHash(CustomerPinVerifier.hash("4321"))
                .pinFailures(0).status(Customer.Status.ACTIVE)
                .createdAt(LocalDateTime.now()).build());

        // Rahul's wallet with Rs 500 seeded through the ledger so reconciliation stays clean.
        String code = walletService.generateWalletCode();
        Wallet wallet = wallets.save(Wallet.builder()
                .customerId(rahul.getId()).code(code)
                .balancePaise(50000L).maxTxnPaise(50000L).maxTxnOfflinePaise(50000L)
                .offlineCapPaise(200000L).offlineSpentPaise(0L)
                .offlineTxnLimit(5).offlineTxnCount(0)
                .status(Wallet.Status.ACTIVE).counter(0)
                .createdAt(LocalDateTime.now()).build());

        Journal j = journals.save(Journal.builder()
                .idempotencyKey("seed-recharge-" + code)
                .type(Journal.Type.RECHARGE).channel(Journal.Channel.MOCK_UPI)
                .merchantId(merchantId).deviceId(null).createdBy(null)
                .createdAt(LocalDateTime.now()).build());

        entries.save(LedgerEntry.builder().journalId(j.getId())
                .accountType(LedgerEntry.AccountType.FLOAT).accountRef("MOCK_UPI")
                .debitPaise(50000L).creditPaise(0L).createdAt(LocalDateTime.now()).build());
        entries.save(LedgerEntry.builder().journalId(j.getId())
                .accountType(LedgerEntry.AccountType.CUSTOMER).accountRef(code)
                .debitPaise(0L).creditPaise(50000L).createdAt(LocalDateTime.now()).build());
    }
}
