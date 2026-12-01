package com.nfcwallet.ledger;

import jakarta.persistence.*;
import lombok.*;

import java.time.LocalDateTime;

@Entity
@Table(name = "ledger_entries")
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class LedgerEntry {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "journal_id", nullable = false)
    private Long journalId;

    @Enumerated(EnumType.STRING)
    @Column(name = "account_type", nullable = false, length = 10)
    private AccountType accountType;

    @Column(name = "account_ref", nullable = false, length = 40)
    private String accountRef;

    @Column(name = "debit_paise", nullable = false)
    private Long debitPaise;

    @Column(name = "credit_paise", nullable = false)
    private Long creditPaise;

    @Column(name = "created_at", nullable = false)
    private LocalDateTime createdAt;

    public enum AccountType { CUSTOMER, MERCHANT, FLOAT }
}
