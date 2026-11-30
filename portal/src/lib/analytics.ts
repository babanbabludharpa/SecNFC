import type { PortalCustomer } from '../types';

export interface LedgerTotals {
  txnCount: number;
  creditPaise: number;
  debitPaise: number;
  netPaise: number;
  floatPaise: number;
  wallets: number;
  customers: number;
  tags: number;
  qr: number;
}

export function ledgerTotals(customers: PortalCustomer[]): LedgerTotals {
  let creditPaise = 0;
  let debitPaise = 0;
  let txnCount = 0;
  let floatPaise = 0;
  let wallets = 0;
  let tags = 0;
  let qr = 0;

  for (const customer of customers) {
    if (customer.walletCode) {
      wallets += 1;
      floatPaise += customer.balancePaise;
    }
    if (customer.hasTag) tags += 1;
    if (customer.hasQr) qr += 1;
    for (const txn of customer.txns) {
      txnCount += 1;
      if (txn.direction === 'CREDIT') creditPaise += txn.amountPaise;
      else debitPaise += txn.amountPaise;
    }
  }

  return {
    txnCount,
    creditPaise,
    debitPaise,
    netPaise: creditPaise - debitPaise,
    floatPaise,
    wallets,
    customers: customers.length,
    tags,
    qr,
  };
}

export function customerTotals(customer: PortalCustomer): { inPaise: number; outPaise: number } {
  let inPaise = 0;
  let outPaise = 0;
  for (const txn of customer.txns) {
    if (txn.direction === 'CREDIT') inPaise += txn.amountPaise;
    else outPaise += txn.amountPaise;
  }
  return { inPaise, outPaise };
}
