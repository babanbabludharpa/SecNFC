import {
  ArrowDownLeft,
  ArrowUpRight,
  BadgeCheck,
  Banknote,
  Building2,
  Cpu,
  Fingerprint,
  PlusCircle,
  QrCode,
  Radio,
  ReceiptText,
  ShieldCheck,
  Smartphone,
  Users,
  Wallet,
} from 'lucide-react';
import { Card, Pill, Stat, StatusPill } from '../components/ui';
import { customerTotals, ledgerTotals } from '../lib/analytics';
import { dateTime, inr, relativeTime } from '../lib/format';
import type { MenuId, PortalCustomer, PortalUser, PosDevice, RoleDefinition, Session } from '../types';

interface OverviewProps {
  devices: PosDevice[];
  customers: PortalCustomer[];
  roles: RoleDefinition[];
  users: PortalUser[];
  session: Session;
  onNavigate: (page: MenuId) => void;
}

export function Overview({ devices, customers, roles, users, session, onNavigate }: OverviewProps) {
  const totals = ledgerTotals(customers);
  const ready = devices.filter((device) => device.status === 'ACTIVE');
  const attention = devices.filter((device) => device.status !== 'ACTIVE');
  const depositsHeld = devices
    .filter((device) => device.status !== 'REVOKED')
    .reduce((sum, device) => sum + device.depositPaise, 0);
  const topCustomers = [...customers]
    .filter((customer) => customer.walletCode)
    .sort((a, b) => b.balancePaise - a.balancePaise)
    .slice(0, 4);
  const activity = devices
    .flatMap((device) => device.events.map((event) => ({ ...event, device: device.id })))
    .sort((a, b) => new Date(b.at).getTime() - new Date(a.at).getTime())
    .slice(0, 6);

  return (
    <div className="page">
      <div className="page-head">
        <div>
          <h2>Good to see you, {session.username}</h2>
          <p>
            {ready.length} of {devices.length} POS terminals are live and synced. Deposits held:{' '}
            {inr(depositsHeld)}.
          </p>
        </div>
        <button className="btn primary" onClick={() => onNavigate('enroll')}>
          <PlusCircle size={16} /> Enroll new POS
        </button>
      </div>

      <div className="stat-grid">
        <Stat
          label="Enrolled POS"
          value={`${devices.length}`}
          note={`${ready.length} ready · ${attention.length} attention`}
          tone="brand"
          icon={<Smartphone size={18} />}
        />
        <Stat
          label="Deposits held"
          value={inr(depositsHeld)}
          note={`${devices.length} terminals covered`}
          icon={<Banknote size={18} />}
        />
        <Stat
          label="Customers"
          value={`${totals.customers}`}
          note={`${totals.wallets} wallets · ${totals.qr} QR`}
          icon={<Users size={18} />}
        />
        <Stat
          label="Transactions"
          value={`${totals.txnCount}`}
          note="last 10 per wallet"
          icon={<ReceiptText size={18} />}
        />
        <Stat
          label="Money in"
          value={inr(totals.creditPaise)}
          note="Recharges credited to wallets"
          tone="good"
          icon={<ArrowDownLeft size={18} />}
        />
        <Stat
          label="Money out"
          value={inr(totals.debitPaise)}
          note="Payments taken at the counter"
          tone="danger"
          icon={<ArrowUpRight size={18} />}
        />
      </div>

      <div className="grid-2">
        <Card
          title="Enrolled POS devices"
          subtitle="Both seeded terminals are enrolled, ready and assigned"
          action={
            <button className="link-btn" onClick={() => onNavigate('devices')}>
              Manage fleet
            </button>
          }
        >
          <div className="table-wrap">
            <table className="table compact">
              <thead>
                <tr>
                  <th>Device</th>
                  <th>Operator</th>
                  <th>Branch</th>
                  <th>Status</th>
                  <th className="right">Deposit</th>
                </tr>
              </thead>
              <tbody>
                {devices.map((device) => (
                  <tr key={device.id} className="clickable" onClick={() => onNavigate('devices')}>
                    <td>
                      <div className="cell-stack">
                        <strong>{device.id}</strong>
                        <span>{device.model}</span>
                      </div>
                    </td>
                    <td>
                      <div className="cell-stack">
                        <strong>{device.operator}</strong>
                        <span>{device.operatorRole === 'ADMIN' ? 'Merchant admin' : 'Cashier'}</span>
                      </div>
                    </td>
                    <td>{device.branch}</td>
                    <td>
                      <StatusPill status={device.status} />
                    </td>
                    <td className="right mono">{inr(device.depositPaise)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="inline-note">
            <BadgeCheck size={16} /> POS-1001 and POS-1002 were issued earlier — no new enrollment
            needed for either.
          </div>
        </Card>

        <Card title="Fleet readiness" subtitle="Checks completed during onboarding">
          <ul className="check-list">
            <li className="done">
              <ShieldCheck size={17} />
              <div>
                <strong>Secure element keyed</strong>
                <span>{devices.length}/{devices.length} terminals provisioned</span>
              </div>
            </li>
            <li className="done">
              <Radio size={17} />
              <div>
                <strong>NFC reader verified</strong>
                <span>Tag tap tested at enrollment</span>
              </div>
            </li>
            <li className="done">
              <Cpu size={17} />
              <div>
                <strong>App build installed</strong>
                <span>merchant app 3.2.0 · firmware 2.4.1</span>
              </div>
            </li>
            <li className="done">
              <QrCode size={17} />
              <div>
                <strong>Dynamic QR ready</strong>
                <span>Wallet QR issued for scan payments</span>
              </div>
            </li>
            <li className="done">
              <Banknote size={17} />
              <div>
                <strong>Security deposit collected</strong>
                <span>{inr(depositsHeld)} held across the fleet</span>
              </div>
            </li>
          </ul>
          <div className="readiness-foot">
            <Pill tone="ok">2 / 2 ready</Pill>
            <span className="muted">Last heartbeat {relativeTime(ready[0]?.lastHeartbeat ?? null)}</span>
          </div>
        </Card>
      </div>

      <div className="grid-2">
        <Card
          title="Wallet ledger snapshot"
          subtitle="Live balances from the payments backend"
          action={
            <button className="link-btn" onClick={() => onNavigate('customers')}>
              All customers
            </button>
          }
        >
          <div className="wallet-list">
            {topCustomers.map((customer) => {
              const { inPaise, outPaise } = customerTotals(customer);
              return (
                <div className="wallet-row" key={customer.id}>
                  <span className="avatar avatar-sm">
                    {customer.name
                      .split(' ')
                      .map((part) => part[0])
                      .join('')}
                  </span>
                  <div className="wallet-row-main">
                    <strong>{customer.name}</strong>
                    <span>
                      {customer.walletCode} · in {inr(inPaise)} / out {inr(outPaise)}
                    </span>
                  </div>
                  <strong className="mono">{inr(customer.balancePaise)}</strong>
                </div>
              );
            })}
          </div>
          <div className="ledger-split">
            <div>
              <span>Net movement</span>
              <strong className={totals.netPaise >= 0 ? 'pos' : 'neg'}>
                {totals.netPaise >= 0 ? '+' : '−'}
                {inr(Math.abs(totals.netPaise))}
              </strong>
            </div>
            <div>
              <span>Wallet float</span>
              <strong>{inr(totals.floatPaise)}</strong>
            </div>
            <div>
              <span>QR issued</span>
              <strong>{totals.qr}</strong>
            </div>
          </div>
        </Card>

        <Card
          title="Recent device activity"
          subtitle="Enrollment, deposits and heartbeats"
          action={
            <button className="link-btn" onClick={() => onNavigate('devices')}>
              View devices
            </button>
          }
        >
          <ul className="timeline">
            {activity.map((event, index) => (
              <li key={`${event.device}-${event.at}-${index}`}>
                <span className={`timeline-dot kind-${event.kind.toLowerCase()}`} />
                <div>
                  <strong>
                    {event.device} · {event.kind.toLowerCase()}
                  </strong>
                  <span>{event.note}</span>
                  <em>
                    {event.actor} · {dateTime(event.at)}
                  </em>
                </div>
              </li>
            ))}
          </ul>
        </Card>
      </div>

      <div className="grid-2">
        <Card
          title="Access model"
          subtitle="Roles seeded for the demo"
          action={
            <button className="link-btn" onClick={() => onNavigate('access')}>
              Open RBAC
            </button>
          }
        >
          <div className="role-mini-grid">
            {roles.map((role) => (
              <div className="role-mini" key={role.id}>
                <span className="role-mini-icon">
                  {role.id === 'SUPER_ADMIN' ? (
                    <ShieldCheck size={17} />
                  ) : role.id === 'ADMIN' ? (
                    <Building2 size={17} />
                  ) : (
                    <Wallet size={17} />
                  )}
                </span>
                <strong>{role.name}</strong>
                <span>{users.filter((user) => user.role === role.id).length} users</span>
              </div>
            ))}
          </div>
          <p className="muted small">
            Menu permissions below decide what each role sees in this portal. The mobile app keeps
            its own ADMIN / CASHIER scope for payments and sync.
          </p>
        </Card>

        <Card title="Onboarding pipeline" subtitle="What the scan-to-enroll flow collects">
          <ol className="pipeline">
            <li>
              <span>1</span> Device identity — serial, model, IMEI, firmware
            </li>
            <li>
              <span>2</span> Activation code — scanned from the device QR
            </li>
            <li>
              <span>3</span> Operator assignment — admin or cashier, branch
            </li>
            <li>
              <span>4</span> Security deposit — collected and receipted
            </li>
            <li className="pipeline-done">
              <span>5</span> Device live — keyed, QR issued, first heartbeat
            </li>
          </ol>
          <button className="btn secondary block" onClick={() => onNavigate('enroll')}>
            <Fingerprint size={16} /> Start an enrollment
          </button>
        </Card>
      </div>
    </div>
  );
}

