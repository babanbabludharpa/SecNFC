import { useMemo, useState } from 'react';
import {
  ArrowRightLeft,
  Ban,
  BatteryMedium,
  CalendarClock,
  ChevronRight,
  CircleAlert,
  KeyRound,
  Lock,
  PlusCircle,
  QrCode,
  Search,
  ShieldCheck,
  Smartphone,
  Undo2,
  UserRound,
  Wifi,
} from 'lucide-react';
import { Card, DataRow, Drawer, EmptyState, Field, Modal, Pill, StatusPill } from '../components/ui';
import { dateTime, inr, relativeTime, titleCase } from '../lib/format';
import type { DeviceStatus, PosDevice, Session } from '../types';

export type DeviceActionKind = 'revoke' | 'lost' | 'stolen' | 'restore' | 'reassign';

export interface DeviceActionPayload {
  reason?: string;
  branch?: string;
  operator?: string;
  operatorRole?: 'ADMIN' | 'CASHIER';
}

interface DevicesProps {
  devices: PosDevice[];
  session: Session;
  onAction: (id: string, action: DeviceActionKind, payload?: DeviceActionPayload) => void;
  onNavigate: (page: 'enroll') => void;
}

const STATUS_OPTIONS: Array<'ALL' | DeviceStatus> = ['ALL', 'ACTIVE', 'PENDING', 'LOST', 'STOLEN', 'REVOKED'];

export function Devices({ devices, session, onAction, onNavigate }: DevicesProps) {
  const [query, setQuery] = useState('');
  const [status, setStatus] = useState<'ALL' | DeviceStatus>('ALL');
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [dialog, setDialog] = useState<{ kind: DeviceActionKind; device: PosDevice } | null>(null);
  const [reason, setReason] = useState('');
  const [branch, setBranch] = useState('');
  const [operator, setOperator] = useState<'admin' | 'cashier'>('admin');
  const [dialogError, setDialogError] = useState('');

  const filtered = useMemo(() => {
    const term = query.trim().toLowerCase();
    return devices.filter((device) => {
      const matchesStatus = status === 'ALL' || device.status === status;
      const matchesTerm =
        !term ||
        [device.id, device.serial, device.model, device.operator, device.branch, device.imei]
          .join(' ')
          .toLowerCase()
          .includes(term);
      return matchesStatus && matchesTerm;
    });
  }, [devices, query, status]);

  const selected = devices.find((device) => device.id === selectedId) ?? null;
  const activeCount = devices.filter((device) => device.status === 'ACTIVE').length;

  const openDialog = (kind: DeviceActionKind, device: PosDevice) => {
    setDialog({ kind, device });
    setReason('');
    setBranch(device.branch);
    setOperator(device.operatorRole === 'CASHIER' ? 'cashier' : 'admin');
    setDialogError('');
  };

  const submitDialog = () => {
    if (!dialog) return;
    if (dialog.kind === 'reassign') {
      if (!branch.trim()) {
        setDialogError('Enter the counter or branch this terminal moves to.');
        return;
      }
    } else if (dialog.kind !== 'restore' && !reason.trim()) {
      setDialogError('Add a short reason — it is written to the device audit trail.');
      return;
    }
    onAction(dialog.device.id, dialog.kind, {
      reason: reason.trim(),
      branch: branch.trim(),
      operator,
      operatorRole: operator === 'admin' ? 'ADMIN' : 'CASHIER',
    });
    setDialog(null);
  };

  return (
    <div className="page">
      <div className="page-head">
        <div>
          <h2>Fleet of {devices.length} terminals</h2>
          <p>
            {activeCount} live · {devices.length - activeCount} flagged. Use the actions for
            revocation, loss, theft and reassignment.
          </p>
        </div>
        <button className="btn primary" onClick={() => onNavigate('enroll')}>
          <PlusCircle size={16} /> Enroll new POS
        </button>
      </div>

      <Card>
        <div className="toolbar">
          <div className="search">
            <Search size={16} />
            <input
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder="Search serial, IMEI, operator or branch"
            />
          </div>
          <div className="filter-chips">
            {STATUS_OPTIONS.map((option) => (
              <button
                key={option}
                className={`chip ${status === option ? 'active' : ''}`}
                onClick={() => setStatus(option)}
              >
                {option === 'ALL' ? 'All devices' : titleCase(option)}
              </button>
            ))}
          </div>
        </div>

        {filtered.length === 0 ? (
          <EmptyState
            title="No devices match this filter"
            body="Clear the search or pick another status to see the enrolled terminals."
          />
        ) : (
          <div className="table-wrap">
            <table className="table">
              <thead>
                <tr>
                  <th>Device</th>
                  <th>Serial / IMEI</th>
                  <th>Operator</th>
                  <th>Assignment</th>
                  <th>Status</th>
                  <th className="right">Deposit</th>
                  <th>Last seen</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {filtered.map((device) => (
                  <tr key={device.id} className="clickable" onClick={() => setSelectedId(device.id)}>
                    <td>
                      <div className="cell-identity">
                        <span className="device-chip">
                          <Smartphone size={16} />
                        </span>
                        <div className="cell-stack">
                          <strong>{device.id}</strong>
                          <span>{device.model}</span>
                        </div>
                      </div>
                    </td>
                    <td>
                      <div className="cell-stack">
                        <strong className="mono">{device.serial}</strong>
                        <span className="mono">{device.imei}</span>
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
                    <td className="muted">{relativeTime(device.lastHeartbeat)}</td>
                    <td className="right">
                      <button
                        className="btn ghost sm"
                        onClick={(event) => {
                          event.stopPropagation();
                          setSelectedId(device.id);
                        }}
                      >
                        Manage <ChevronRight size={15} />
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>

      {selected && (
        <Drawer
          title={selected.id}
          subtitle={`${selected.model} · ${selected.branch}`}
          onClose={() => setSelectedId(null)}
          footer={
            <div className="drawer-actions">
              {selected.status === 'REVOKED' ? (
                <button className="btn primary" onClick={() => onNavigate('enroll')}>
                  <PlusCircle size={16} /> Re-enroll this terminal
                </button>
              ) : (
                <>
                  <button className="btn secondary" onClick={() => openDialog('reassign', selected)}>
                    <ArrowRightLeft size={16} /> Reassign
                  </button>
                  {selected.status !== 'ACTIVE' && (
                    <button className="btn secondary" onClick={() => openDialog('restore', selected)}>
                      <Undo2 size={16} /> Restore
                    </button>
                  )}
                  <button className="btn danger-soft" onClick={() => openDialog('revoke', selected)}>
                    <Ban size={16} /> Revoke
                  </button>
                </>
              )}
            </div>
          }
        >
          <div className="drawer-banner">
            <StatusPill status={selected.status} />
            <span>
              {selected.status === 'ACTIVE'
                ? 'Terminal is live, keyed and syncing payments.'
                : selected.status === 'REVOKED'
                  ? 'Payments blocked. The terminal must be re-enrolled with a fresh activation code.'
                  : 'This terminal is flagged. Block it or restore it from the actions below.'}
            </span>
          </div>

          <section className="drawer-section">
            <h4>
              <Smartphone size={15} /> Device identity
            </h4>
            <div className="data-grid">
              <DataRow label="Device ID" value={<span className="mono">{selected.id}</span>} />
              <DataRow label="Model" value={selected.model} />
              <DataRow label="Serial" value={<span className="mono">{selected.serial}</span>} />
              <DataRow label="IMEI" value={<span className="mono">{selected.imei}</span>} />
              <DataRow label="Firmware" value={selected.firmware} />
              <DataRow label="Merchant app" value={selected.appVersion} />
            </div>
          </section>

          <section className="drawer-section">
            <h4>
              <UserRound size={15} /> Assignment
            </h4>
            <div className="data-grid">
              <DataRow label="Operator" value={`${selected.operator} · ${selected.operatorRole}`} />
              <DataRow label="Branch" value={selected.branch} />
              <DataRow label="Enrolled by" value={selected.enrolledBy} />
              <DataRow label="Method" value={selected.enrollmentMethod} />
              <DataRow label="Enrolled on" value={dateTime(selected.enrolledAt)} />
              <DataRow label="Last heartbeat" value={relativeTime(selected.lastHeartbeat)} />
            </div>
          </section>

          <section className="drawer-section">
            <h4>
              <KeyRound size={15} /> Customer login
            </h4>
            <div className="data-grid">
              <DataRow label="Username" value={<span className="mono">{selected.loginUsername}</span>} />
              <DataRow label="Password" value={<span className="mono">{selected.loginPassword}</span>} />
              <DataRow label="Issued" value={dateTime(selected.loginIssuedAt)} />
            </div>
            <p className="muted small">
              Handed to the customer at enrollment. Display only — the portal does not sign in with it.
            </p>
          </section>

          <section className="drawer-section">
            <h4>
              <ShieldCheck size={15} /> Readiness
            </h4>
            <ul className="readiness-list">
              <li className={selected.nfcReady ? 'ok' : 'bad'}>
                <ShieldCheck size={16} /> NFC reader {selected.nfcReady ? 'verified' : 'not verified'}
              </li>
              <li className={selected.qrReady ? 'ok' : 'bad'}>
                <QrCode size={16} /> Dynamic QR {selected.qrReady ? 'issued' : 'not issued'}
              </li>
              <li className="ok">
                <KeyRound size={16} /> Secure element: {selected.secureElement}
              </li>
              <li className="ok">
                <Wifi size={16} /> {selected.connectivity}
              </li>
              <li className={selected.battery !== null && selected.battery < 20 ? 'bad' : 'ok'}>
                <BatteryMedium size={16} /> Battery {selected.battery === null ? 'unknown' : `${selected.battery}%`}
              </li>
            </ul>
          </section>

          <section className="drawer-section">
            <h4>
              <Lock size={15} /> Security deposit
            </h4>
            <div className="deposit-box">
              <div>
                <span>Held against this terminal</span>
                <strong>{inr(selected.depositPaise)}</strong>
              </div>
              <Pill tone="ok">Collected</Pill>
            </div>
            <p className="muted small">Deposit record only; no money moves in this demo.</p>
          </section>

          <section className="drawer-section">
            <h4>
              <CalendarClock size={15} /> Activity trail
            </h4>
            <ul className="timeline tight">
              {selected.events.map((event, index) => (
                <li key={`${event.at}-${index}`}>
                  <span className={`timeline-dot kind-${event.kind.toLowerCase()}`} />
                  <div>
                    <strong>{titleCase(event.kind)}</strong>
                    <span>{event.note}</span>
                    <em>
                      {event.actor} · {dateTime(event.at)}
                    </em>
                  </div>
                </li>
              ))}
            </ul>
            <p className="muted small">Actions here are attributed to {session.username}.</p>
          </section>

          {selected.status === 'ACTIVE' && (
            <div className="drawer-risk">
              <button className="btn subtle-danger" onClick={() => openDialog('lost', selected)}>
                Report lost
              </button>
              <button className="btn subtle-danger" onClick={() => openDialog('stolen', selected)}>
                Report stolen
              </button>
            </div>
          )}
        </Drawer>
      )}

      {dialog && (
        <Modal
          title={
            dialog.kind === 'revoke'
              ? `Revoke ${dialog.device.id}?`
              : dialog.kind === 'lost'
                ? `Report ${dialog.device.id} lost`
                : dialog.kind === 'stolen'
                  ? `Report ${dialog.device.id} stolen`
                  : dialog.kind === 'restore'
                    ? `Restore ${dialog.device.id}`
                    : `Reassign ${dialog.device.id}`
          }
          subtitle={
            dialog.kind === 'revoke'
              ? 'The terminal stops taking payments until it is enrolled again.'
              : dialog.kind === 'reassign'
                ? 'Move the terminal to another counter and operator.'
                : 'This is recorded on the device timeline for the audit trail.'
          }
          onClose={() => setDialog(null)}
          footer={
            <>
              <button className="btn ghost" onClick={() => setDialog(null)}>
                Cancel
              </button>
              <button
                className={`btn ${dialog.kind === 'revoke' || dialog.kind === 'lost' || dialog.kind === 'stolen' ? 'danger' : 'primary'}`}
                onClick={submitDialog}
              >
                {dialog.kind === 'restore' ? 'Restore terminal' : dialog.kind === 'reassign' ? 'Move terminal' : 'Confirm'}
              </button>
            </>
          }
        >
          {dialog.kind === 'reassign' ? (
            <div className="form-grid">
              <Field label="Branch / counter">
                <input value={branch} onChange={(event) => setBranch(event.target.value)} placeholder="Counter 3" />
              </Field>
              <Field label="Operator" hint="The role decides the mobile app scope on this device.">
                <select
                  value={operator}
                  onChange={(event) => setOperator(event.target.value as 'admin' | 'cashier')}
                >
                  <option value="admin">admin — merchant admin</option>
                  <option value="cashier">cashier — counter operator</option>
                </select>
              </Field>
              <Field label="Note (optional)">
                <textarea
                  rows={2}
                  value={reason}
                  onChange={(event) => setReason(event.target.value)}
                  placeholder="Shift change, new counter opening…"
                />
              </Field>
            </div>
          ) : dialog.kind === 'restore' ? (
            <p className="modal-copy">
              {dialog.device.id} returns to service and starts syncing again. The security deposit of{' '}
              <strong>{inr(dialog.device.depositPaise)}</strong> stays attached to the terminal.
            </p>
          ) : (
            <div className="form-grid">
              <div className="alert warn">
                <CircleAlert size={16} />
                {dialog.kind === 'revoke'
                  ? 'Revoking blocks this device from taking payments and from syncing its offline queue.'
                  : 'Flagging the device blocks payments and marks the deposit as at risk.'}
              </div>
              <Field
                label="Reason"
                hint="Written to the audit trail with your username."
                error={dialogError || undefined}
              >
                <textarea
                  rows={3}
                  value={reason}
                  onChange={(event) => {
                    setReason(event.target.value);
                    setDialogError('');
                  }}
                  placeholder={
                    dialog.kind === 'revoke'
                      ? 'Terminal returned to the depot'
                      : dialog.kind === 'lost'
                        ? 'Not seen since the evening shift'
                        : 'Taken from the counter overnight'
                  }
                />
              </Field>
            </div>
          )}
          {dialog.kind === 'reassign' && dialogError && <div className="field-error">{dialogError}</div>}
        </Modal>
      )}
    </div>
  );
}
