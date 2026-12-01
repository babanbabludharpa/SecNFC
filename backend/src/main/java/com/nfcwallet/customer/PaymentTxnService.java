package com.nfcwallet.customer;

import com.nfcwallet.ledger.PaymentTxn;
import com.nfcwallet.ledger.PaymentTxnRepository;
import lombok.RequiredArgsConstructor;
import org.springframework.data.domain.PageRequest;
import org.springframework.stereotype.Service;

import java.util.List;

@Service
@RequiredArgsConstructor
public class PaymentTxnService {

    private final PaymentTxnRepository txns;

    public List<PaymentTxn> recent(Long walletId, int limit) {
        return txns.findByWalletIdOrderByCreatedAtDescIdDesc(walletId, PageRequest.of(0, limit));
    }
}
