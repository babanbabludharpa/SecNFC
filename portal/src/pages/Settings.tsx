import { useEffect, useState } from 'react';
import {
  AlertTriangle,
  Database,
  KeyRound,
  Link2,
  RotateCcw,
  Save,
  Server,
  ShieldCheck,
  Smartphone,
  Users,
} from 'lucide-react';
import { Card, Field, Modal, Pill } from '../components/ui';
import type { BackendConfig, DataStatus, PortalUser, PosDevice, Session } from '../types';

interface SettingsProps {
  backend: BackendConfig;
  dataStatus: DataStatus;
  dataNote: string;
  session: Session;
  devices: PosDevice[];
  users: PortalUser[];
  onSaveBackend: (config: BackendConfig) => void;
  onRefresh: () => void;
  onReset: () => void;
  onNotify: (message: string) => void;
}

export function Settings({
  backend,
  dataStatus,
  dataNote,
  session,
  devices,
  users,
  onSaveBackend,
  onRefresh,
  onReset,
}: SettingsProps) {
  const [baseUrl, setBaseUrl] = useState(backend.baseUrl);
  const [username, setUsername] = useState(backend.username);
  const [password, setPassword] = useState(backend.password);
  const [enabled, setEnabled] = useState(backend.enabled);
  const [resetOpen, setResetOpen] = useState(false);

  useEffect(() => {
    setBaseUrl(backend.baseUrl);
    setUsername(backend.username);
    setPassword(backend.password);
    setEnabled(backend.enabled);
  }, [backend]);

  const save = () => {
    onSaveBackend({ baseUrl: baseUrl.trim(), username: username.trim(), password, enabled });
  };

  return (
    <div className="page">
      <div className="page-head">
        <div>
          <h2>Portal settings</h2>
          <p>Point the console at the running Spring backend, or stay on demo data.</p>
        </div>
        <Pill tone={dataStatus === 'live' ? 'ok' : dataStatus === 'offline' ? 'warn' : 'muted'}>
          {dataStatus === 'live'
            ? 'Connected'
            : dataStatus === 'loading'
              ? 'Connecting…'
              : dataStatus === 'offline'
                ? 'Backend offline'
                : 'Demo mode'}
        </Pill>
      </div>

      <div className="settings-grid">
        <Card
          title="Backend connection"
          subtitle="Customers, wallets, balances and movements are read from these endpoints."
          action={<Server size={17} />}
        >
          <div className="form-grid">
            <Field label="Backend URL" hint="Base URL of the Spring Boot app, no trailing slash needed.">
              <input
                value={baseUrl}
                onChange={(event) => setBaseUrl(event.target.value)}
                placeholder="http://localhost:8080"
              />
            </Field>
            <div className="form-row">
              <Field label="API username" hint="Seeded merchant admin.">
                <input value={username} onChange={(event) => setUsername(event.target.value)} />
              </Field>
              <Field label="API password">
                <input
                  type="password"
                  value={password}
                  onChange={(event) => setPassword(event.target.value)}
                />
              </Field>
            </div>
            <label className="toggle-row">
              <input
                type="checkbox"
                checked={enabled}
                onChange={(event) => setEnabled(event.target.checked)}
              />
              <span>
                <strong>Pull live data</strong>
                <em>Off keeps the portal on seeded demo customers.</em>
              </span>
            </label>
            <div className="form-actions">
              <button className="btn primary" onClick={save}>
                <Save size={16} /> Save &amp; pull data
              </button>
              <button className="btn secondary" onClick={onRefresh}>
                <RotateCcw size={16} /> Re-pull now
              </button>
            </div>
          </div>

          <div className={`connection-note ${dataStatus}`}>
            <Link2 size={16} />
            <span>{dataNote}</span>
          </div>

          <div className="endpoint-list">
            <div>
              <code>POST /api/auth/login</code>
              <span>Token for the data calls</span>
            </div>
            <div>
              <code>GET /api/customers?limit=50</code>
              <span>Customer, wallet and balance rows</span>
            </div>
            <div>
              <code>GET /api/customers/&#123;id&#125;</code>
              <span>Last 10 ledger movements per customer</span>
            </div>
            <div>
              <code>GET /api/admin/reconcile</code>
              <span>Ledger drift check (not displayed)</span>
            </div>
          </div>
        </Card>

        <div className="settings-side">
          <Card title="Portal account" action={<ShieldCheck size={17} />}>
            <div className="account-panel">
              <span className="avatar lg">PS</span>
              <div>
                <strong>{session.name}</strong>
                <span>{session.username}</span>
              </div>
              <Pill tone="brand">Super admin</Pill>
            </div>
            <div className="data-grid">
              <div className="data-row">
                <span>Signed in</span>
                <strong>{new Date(session.signedInAt).toLocaleString('en-IN')}</strong>
              </div>
              <div className="data-row">
                <span>Credentials</span>
                <strong className="mono">superadmin / superpassword123</strong>
              </div>
              <div className="data-row">
                <span>Scope</span>
                <strong>Every menu, every device</strong>
              </div>
            </div>
            <p className="muted small">
              The portal login is a fixed demo account. Device issuing and RBAC are demo flows; the
              mobile app still authenticates with admin / cashier against the backend.
            </p>
          </Card>

          <Card title="What is demo vs live" action={<Database size={17} />}>
            <ul className="source-list">
              <li>
                <Smartphone size={15} />
                <div>
                  <strong>POS fleet, deposits, lifecycle</strong>
                  <span>Demo state in this browser · {devices.length} devices</span>
                </div>
              </li>
              <li>
                <ShieldCheck size={15} />
                <div>
                  <strong>Roles, users and menus</strong>
                  <span>Demo RBAC · {users.length} accounts</span>
                </div>
              </li>
              <li>
                <Database size={15} />
                <div>
                  <strong>Customers and transactions</strong>
                  <span>Live from the backend when connected, otherwise seeded</span>
                </div>
              </li>
            </ul>
          </Card>

          <Card title="Demo reset" action={<AlertTriangle size={17} />}>
            <p className="muted small">
              Restores POS-1001 and POS-1002, the seeded roles and users, and the default backend URL.
            </p>
            <button className="btn danger-soft block" onClick={() => setResetOpen(true)}>
              <RotateCcw size={16} /> Reset demo data
            </button>
          </Card>
        </div>
      </div>

      <Card title="Demo checklist" subtitle="Fastest way to review the whole flow">
        <ol className="demo-steps">
          <li>
            <span>1</span>
            <div>
              <strong>Start the Spring backend</strong>
              <span>
                <code>mvn spring-boot:run</code> then confirm{' '}
                <code>{backend.baseUrl}/api/customers</code> answers with a token.
              </span>
            </div>
          </li>
          <li>
            <span>2</span>
            <div>
              <strong>Sign in as superadmin</strong>
              <span>Fixed demo credentials, no backend call needed for the login itself.</span>
            </div>
          </li>
          <li>
            <span>3</span>
            <div>
              <strong>Show the two enrolled terminals</strong>
              <span>POS-1001 (admin) and POS-1002 (cashier) are ready — no enrollment required.</span>
            </div>
          </li>
          <li>
            <span>4</span>
            <div>
              <strong>Walk a new enrollment</strong>
              <span>Details → scan simulation → assignment and deposit → activation.</span>
            </div>
          </li>
          <li>
            <span>5</span>
            <div>
              <strong>Show lifecycle and RBAC</strong>
              <span>Revoke, report lost or stolen, reassign, then edit cashier menu access.</span>
            </div>
          </li>
        </ol>
        <div className="inline-note">
          <KeyRound size={16} /> Backend credentials live only in this browser's localStorage — the
          demo build ships no secrets.
        </div>
        <div className="inline-note">
          <Users size={16} /> Customer names and phone numbers shown here come from the backend or
          the demo seed; nothing is written back.
        </div>
      </Card>

      {resetOpen && (
        <Modal
          title="Reset demo data?"
          subtitle="The portal returns to the seeded fleet, roles and backend defaults."
          onClose={() => setResetOpen(false)}
          footer={
            <>
              <button className="btn ghost" onClick={() => setResetOpen(false)}>
                Keep my changes
              </button>
              <button
                className="btn danger"
                onClick={() => {
                  onReset();
                  setResetOpen(false);
                }}
              >
                Reset everything
              </button>
            </>
          }
        >
          <p className="modal-copy">
            Newly enrolled terminals, revoked flags, permission edits and added users are discarded.
            Customers are re-pulled from the backend on the next refresh.
          </p>
        </Modal>
      )}
    </div>
  );
}
