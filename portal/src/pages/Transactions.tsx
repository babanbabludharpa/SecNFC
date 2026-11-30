import { useMemo, useState } from 'react';
import { ArrowDownLeft, ArrowUpRight, ReceiptText, Search, WifiOff } from 'lucide-react';
import { Card, EmptyState, Pill, Stat } from '../components/ui';
import { ledgerTotals } from '../lib/analytics';
import { dateTime, inr, titleCase } from '../lib/format';
import type { DataStatus, PortalCustomer, PortalTxn } from '../types';

interface TransactionsProps {
  customers: PortalCustomer[];
  dataStatus: DataStatus;
  onNotify: (message: string) => void;
}

type DirectionFilter = 'ALL' | 'CREDIT' | 'DEBIT';

export function Transactions({ customers, dataStatus }: TransactionsProps) {
  const [direction, setDirection] = useState<DirectionFilter>('ALL');
  const [query, setQuery] = useState('');
  const totals = ledgerTotals(customers);

  const rows = useMemo(() => {
    const all: PortalTxn[] = customers
      .flatMap((customer) => customer.txns)
      .sort((a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime());
    const term = query.trim().toLowerCase();
    return all.filter((txn) => {
      const matchesDirection = direction === 'ALL' || txn.direction === direction;
      const matchesTerm =
        !term ||
        [txn.customerName, txn.narration, txn.channel, txn.type].join(' ').toLowerCase().includes(term);
      return matchesDirection && matchesTerm;
    });
  }, [customers, direction, query]);

  return (
    <div className="page">
      <div className="page-head">
        <div>
          <h2>Wallet movements</h2>
          <p>
            Every credit and debit the backend returns for the pulled customers — newest first.
          </p>
        </div>
        <Pill tone={dataStatus === 'live' ? 'ok' : dataStatus === 'offline' ? 'warn' : 'muted'}>
          {dataStatus === 'live' ? 'Live backend' : dataStatus === 'offline' ? 'Backend offline' : 'Demo data'}
        </Pill>
      </div>

      <div className="stat-grid four">
        <Stat label="Transactions" value={`${totals.txnCount}`} note="across pulled wallets" />
        <Stat label="Money in" value={inr(totals.creditPaise)} note="Recharges" tone="good" />
        <Stat label="Money out" value={inr(totals.debitPaise)} note="Payments" tone="danger" />
        <Stat
          label="Net movement"
          value={`${totals.netPaise >= 0 ? '+' : '−'}${inr(Math.abs(totals.netPaise))}`}
          note="in minus out"
          tone="brand"
        />
      </div>

      <Card>
        <div className="toolbar">
          <div className="search">
            <Search size={16} />
            <input
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder="Search customer, narration or channel"
            />
          </div>
          <div className="filter-chips">
            {(['ALL', 'CREDIT', 'DEBIT'] as DirectionFilter[]).map((option) => (
              <button
                key={option}
                className={`chip ${direction === option ? 'active' : ''}`}
                onClick={() => setDirection(option)}
              >
                {option === 'ALL' ? 'All' : option === 'CREDIT' ? 'Money in' : 'Money out'}
              </button>
            ))}
          </div>
        </div>

        {rows.length === 0 ? (
          <EmptyState
            title="No movements in this view"
            body="Change the filter, or recharge a wallet from the merchant app and re-pull the backend data."
          />
        ) : (
          <div className="table-wrap">
            <table className="table">
              <thead>
                <tr>
                  <th>When</th>
                  <th>Customer</th>
                  <th>Movement</th>
                  <th>Channel</th>
                  <th>Narration</th>
                  <th className="right">Amount</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((txn) => {
                  const credit = txn.direction === 'CREDIT';
                  return (
                    <tr key={txn.id}>
                      <td className="muted">{dateTime(txn.createdAt)}</td>
                      <td>
                        <div className="cell-stack">
                          <strong>{txn.customerName}</strong>
                          <span>#{txn.customerId}</span>
                        </div>
                      </td>
                      <td>
                        <span className={`pill ${credit ? 'pill-ok' : 'pill-danger'}`}>
                          {credit ? <ArrowDownLeft size={13} /> : <ArrowUpRight size={13} />}
                          {credit ? 'Money in' : 'Money out'}
                        </span>
                      </td>
                      <td>
                        <div className="cell-stack">
                          <strong>{txn.channel}</strong>
                          <span>{titleCase(txn.type)}</span>
                        </div>
                      </td>
                      <td>
                        <div className="cell-stack">
                          <strong>{txn.narration}</strong>
                          {txn.offline && (
                            <span className="offline-note">
                              <WifiOff size={12} /> Synced from offline queue
                            </span>
                          )}
                        </div>
                      </td>
                      <td className={`right mono ${credit ? 'pos' : 'neg'}`}>
                        {credit ? '+' : '−'}
                        {inr(txn.amountPaise)}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}

        <div className="inline-note">
          <ReceiptText size={16} /> Showing {rows.length} of {totals.txnCount} movements. Each wallet
          returns its last 10 so the ledger stays responsive.
        </div>
      </Card>
    </div>
  );
}
