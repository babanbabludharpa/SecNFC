import { useMemo, useState } from 'react';
import {
  AlertTriangle,
  ArrowDownLeft,
  ArrowUpRight,
  QrCode,
  ReceiptText,
  Search,
  Tag,
  Wallet,
} from 'lucide-react';
import { Card, Drawer, EmptyState, Pill, Stat } from '../components/ui';
import { customerTotals, ledgerTotals } from '../lib/analytics';
import { inr, phone, relativeTime, titleCase } from '../lib/format';
import type { DataStatus, PortalCustomer, PortalTxn } from '../types';

interface CustomersProps {
  customers: PortalCustomer[];
  dataStatus: DataStatus;
  dataNote: string;
  onRefresh: () => void;
  onNotify: (message: string) => void;
  onOpenSettings: () => void;
}

export function Customers({
  customers,
  dataStatus,
  dataNote,
  onRefresh,
  onNotify,
  onOpenSettings,
}: CustomersProps) {
  const [query, setQuery] = useState('');
  const [selectedId, setSelectedId] = useState<number | null>(null);
  const totals = ledgerTotals(customers);
  const selected = customers.find((customer) => customer.id === selectedId) ?? null;

  const filtered = useMemo(() => {
    const term = query.trim().toLowerCase();
    if (!term) return customers;
    return customers.filter((customer) =>
      [customer.name, customer.phone, customer.walletCode ?? ''].join(' ').toLowerCase().includes(term),
    );
  }, [customers, query]);

  return (
    <div className="page">
      <div className="page-head">
        <div>
          <h2>Customers pulled from the backend</h2>
          <p>{dataNote}</p>
        </div>
        <button className="btn secondary" onClick={onRefresh}>
          Re-pull customers
        </button>
      </div>

      {dataStatus === 'offline' && (
        <div className="alert warn">
          <AlertTriangle size={16} />
          <span>
            {dataNote}{' '}
            <button className="link-btn" onClick={onOpenSettings}>
              Open settings
            </button>
          </span>
        </div>
      )}

      <div className="stat-grid four">
        <Stat label="Customers" value={`${totals.customers}`} note={`${totals.wallets} wallets issued`} />
        <Stat label="Wallet float" value={inr(totals.floatPaise)} note="Sum of current balances" tone="brand" />
        <Stat label="Money in" value={inr(totals.creditPaise)} note="Recharges (credits)" tone="good" />
        <Stat label="Money out" value={inr(totals.debitPaise)} note="Payments (debits)" tone="danger" />
      </div>

      <Card>
        <div className="toolbar">
          <div className="search">
            <Search size={16} />
            <input
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder="Search name, phone or wallet code"
            />
          </div>
          <Pill tone={dataStatus === 'live' ? 'ok' : dataStatus === 'offline' ? 'warn' : 'muted'}>
            {dataStatus === 'live' ? 'Live backend' : dataStatus === 'loading' ? 'Syncing' : 'Demo data'}
          </Pill>
        </div>

        {filtered.length === 0 ? (
          <EmptyState
            title="No customers yet"
            body="Onboard a customer in the merchant app, then re-pull the list from the backend."
          />
        ) : (
          <div className="table-wrap">
            <table className="table">
              <thead>
                <tr>
                  <th>Customer</th>
                  <th>Wallet</th>
                  <th className="right">Balance</th>
                  <th>Credentials</th>
                  <th>Status</th>
                  <th className="right">Movements</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {filtered.map((customer) => (
                  <tr key={customer.id} className="clickable" onClick={() => setSelectedId(customer.id)}>
                    <td>
                      <div className="cell-stack">
                        <strong>{customer.name}</strong>
                        <span>{phone(customer.phone)}</span>
                      </div>
                    </td>
                    <td className="mono">{customer.walletCode ?? '—'}</td>
                    <td className="right mono">{inr(customer.balancePaise)}</td>
                    <td>
                      <div className="credential-chips">
                        <span className={`mini-chip ${customer.hasTag ? 'on' : ''}`}>
                          <Tag size={12} /> NFC
                        </span>
                        <span className={`mini-chip ${customer.hasQr ? 'on' : ''}`}>
                          <QrCode size={12} /> QR
                        </span>
                      </div>
                    </td>
                    <td>
                      <Pill tone={customer.status === 'ACTIVE' ? 'ok' : 'warn'}>{titleCase(customer.status)}</Pill>
                    </td>
                    <td className="right">{customer.txns.length}</td>
                    <td className="right muted">View</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>

      {selected && (
        <Drawer
          title={selected.name}
          subtitle={`${phone(selected.phone)} · ${selected.walletCode ?? 'no wallet yet'}`}
          onClose={() => setSelectedId(null)}
          footer={
            <button className="btn secondary block" onClick={() => onNotify('Statement download is demo-only')}>
              Download statement (mock)
            </button>
          }
        >
          <div className="customer-hero">
            <span className="avatar lg">{selected.name.slice(0, 2).toUpperCase()}</span>
            <div>
              <strong>{inr(selected.balancePaise)}</strong>
              <span>Wallet balance · {selected.walletStatus ?? 'no wallet'}</span>
            </div>
            <div className="credential-chips">
              <span className={`mini-chip ${selected.hasTag ? 'on' : ''}`}>
                <Tag size={12} /> NFC tag
              </span>
              <span className={`mini-chip ${selected.hasQr ? 'on' : ''}`}>
                <QrCode size={12} /> QR
              </span>
            </div>
          </div>

          <div className="split-stats">
            <div className="mini-stat good">
              <span>Money in</span>
              <strong>{inr(customerTotals(selected).inPaise)}</strong>
            </div>
            <div className="mini-stat danger">
              <span>Money out</span>
              <strong>{inr(customerTotals(selected).outPaise)}</strong>
            </div>
          </div>

          <section className="drawer-section">
            <h4>
              <ReceiptText size={15} /> Last 10 transactions
            </h4>
            {selected.txns.length === 0 ? (
              <p className="muted small">No wallet movements recorded yet.</p>
            ) : (
              <ul className="txn-list">
                {selected.txns.slice(0, 10).map((txn) => (
                  <TxnRow key={txn.id} txn={txn} />
                ))}
              </ul>
            )}
          </section>

          <section className="drawer-section">
            <h4>
              <Wallet size={15} /> Wallet
            </h4>
            <div className="data-grid">
              <div className="data-row">
                <span>Wallet code</span>
                <strong className="mono">{selected.walletCode ?? '—'}</strong>
              </div>
              <div className="data-row">
                <span>Status</span>
                <strong>{selected.walletStatus ?? 'not issued'}</strong>
              </div>
              <div className="data-row">
                <span>Movements shown</span>
                <strong>{selected.txns.length}</strong>
              </div>
              <div className="data-row">
                <span>Latest movement</span>
                <strong>{selected.txns[0] ? relativeTime(selected.txns[0].createdAt) : '—'}</strong>
              </div>
            </div>
          </section>
        </Drawer>
      )}
    </div>
  );
}

function TxnRow({ txn }: { txn: PortalTxn }) {
  const credit = txn.direction === 'CREDIT';
  return (
    <li className="txn-row">
      <span className={`txn-icon ${credit ? 'credit' : 'debit'}`}>
        {credit ? <ArrowDownLeft size={16} /> : <ArrowUpRight size={16} />}
      </span>
      <div className="txn-main">
        <strong>{txn.narration}</strong>
        <span>
          {titleCase(txn.type)} · {txn.channel}
          {txn.offline ? ' · offline sync' : ''} · {relativeTime(txn.createdAt)}
        </span>
      </div>
      <div className={`txn-amount ${credit ? 'credit' : 'debit'}`}>
        {credit ? '+' : '−'}
        {inr(txn.amountPaise)}
      </div>
    </li>
  );
}
