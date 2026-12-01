import { useCallback, useEffect, useRef, useState } from 'react';
import { Layout } from './components/Layout';
import { Login } from './pages/Login';
import { Overview } from './pages/Overview';
import { Devices, type DeviceActionKind, type DeviceActionPayload } from './pages/Devices';
import { Enroll } from './pages/Enroll';
import { Customers } from './pages/Customers';
import { Transactions } from './pages/Transactions';
import { Access } from './pages/Access';
import { Settings } from './pages/Settings';
import {
  defaultState,
  demoCustomers,
  issueLoginPassword,
  loginUsernameFor,
  nextDeviceId,
} from './data/seed';
import { loadBackend } from './lib/api';
import { inr } from './lib/format';
import {
  clearSession,
  loadSession,
  loadState,
  resetStateStorage,
  saveSession,
  saveState,
} from './lib/store';
import type {
  BackendConfig,
  DataConnection,
  MenuId,
  NewDeviceDraft,
  Permission,
  PortalCustomer,
  PortalState,
  PortalUser,
  PosDevice,
  RoleId,
  Session,
} from './types';

const initialConnection: DataConnection = {
  status: 'demo',
  note: 'Not connected yet · open Settings to check the backend connection.',
  baseUrl: null,
  viaProxy: false,
  customerCount: 0,
  txnCount: 0,
  latencyMs: null,
  checkedAt: null,
  error: null,
};

export default function App() {
  const [state, setState] = useState<PortalState>(() => loadState());
  const [session, setSession] = useState<Session | null>(() => loadSession());
  const [page, setPage] = useState<MenuId>('overview');
  const [customers, setCustomers] = useState<PortalCustomer[]>(() => demoCustomers());
  const [connection, setConnection] = useState<DataConnection>(initialConnection);
  const liveCustomers = useRef<PortalCustomer[]>([]);
  const refreshToken = useRef(0);
  const dataStatus = connection.status;
  const dataNote = connection.note;
  const [loginError, setLoginError] = useState('');
  const [toast, setToast] = useState('');

  useEffect(() => {
    saveState(state);
  }, [state]);

  useEffect(() => {
    if (!toast) return;
    const timer = window.setTimeout(() => setToast(''), 3800);
    return () => window.clearTimeout(timer);
  }, [toast]);

  const refresh = useCallback(async (config: BackendConfig) => {
    const token = ++refreshToken.current;
    if (!config.enabled) {
      setCustomers(demoCustomers());
      liveCustomers.current = [];
      setConnection({
        ...initialConnection,
        status: 'demo',
        note: 'Live pull is switched off in Settings · showing seeded demo customers.',
        checkedAt: new Date().toISOString(),
      });
      return;
    }

    setConnection((prev) => ({
      ...prev,
      status: 'loading',
      note: 'Signing in to the backend and pulling customers…',
    }));

    try {
      const snapshot = await loadBackend(config);
      if (token !== refreshToken.current) return;
      liveCustomers.current = snapshot.customers;
      setCustomers(snapshot.customers);
      setConnection({
        status: 'live',
        note: `Live · ${snapshot.customerCount} customers and ${snapshot.txnCount} ledger movements from ${snapshot.baseUrl}${snapshot.viaProxy ? ' (portal proxy)' : ''} in ${snapshot.latencyMs} ms`,
        baseUrl: snapshot.baseUrl,
        viaProxy: snapshot.viaProxy,
        customerCount: snapshot.customerCount,
        txnCount: snapshot.txnCount,
        latencyMs: snapshot.latencyMs,
        checkedAt: new Date().toISOString(),
        error: null,
      });
    } catch (error) {
      if (token !== refreshToken.current) return;
      const message = error instanceof Error ? error.message : 'Backend unreachable.';
      const keepLive = liveCustomers.current.length > 0;
      setCustomers(keepLive ? liveCustomers.current : demoCustomers());
      setConnection((prev) => ({
        status: 'offline',
        note: keepLive
          ? `${message} · keeping the last data pulled from the backend.`
          : `${message} · showing demo customers until the backend answers.`,
        baseUrl: prev.baseUrl,
        viaProxy: prev.viaProxy,
        customerCount: liveCustomers.current.length,
        txnCount: liveCustomers.current.reduce((total, item) => total + item.txns.length, 0),
        latencyMs: null,
        checkedAt: new Date().toISOString(),
        error: message,
      }));
    }
  }, []);

  useEffect(() => {
    if (!session) return;
    void refresh(state.backend);
    // The backend config is read once per sign-in; Settings re-pulls explicitly.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [session, refresh]);

  const handleSignIn = (username: string, password: string) => {
    if (username.trim().toLowerCase() !== 'superadmin' || password !== 'superpassword123') {
      setLoginError('Invalid credentials. Use superadmin / superpassword123.');
      return;
    }
    const next: Session = {
      username: 'superadmin',
      name: 'Platform Superadmin',
      role: 'SUPER_ADMIN',
      signedInAt: new Date().toISOString(),
    };
    saveSession(next);
    setSession(next);
    setLoginError('');
    setPage('overview');
  };

  const handleSignOut = () => {
    clearSession();
    setSession(null);
    setLoginError('');
  };

  const rolePermission = state.roles.find((item) => item.id === session?.role)?.permissions[page];

  useEffect(() => {
    if (rolePermission === 'none' && page !== 'overview') setPage('overview');
  }, [rolePermission, page]);

  const applyDeviceAction = (
    id: string,
    action: DeviceActionKind,
    payload?: DeviceActionPayload,
  ) => {
    const actor = session?.username ?? 'superadmin';
    const now = new Date().toISOString();
    setState((prev) => ({
      ...prev,
      devices: prev.devices.map((device) => {
        if (device.id !== id) return device;
        const withEvent = (
          kind: PosDevice['events'][number]['kind'],
          note: string,
          patch: Partial<PosDevice> = {},
        ): PosDevice => ({
          ...device,
          ...patch,
          events: [{ at: now, kind, note, actor }, ...device.events],
        });
        switch (action) {
          case 'revoke':
            return withEvent(
              'REVOKED',
              `Revoked — ${payload?.reason || 'no reason recorded'}. Payments, sync and offline queue blocked.`,
              { status: 'REVOKED' },
            );
          case 'lost':
            return withEvent('LOST', `Reported lost — ${payload?.reason || 'no reason recorded'}.`, {
              status: 'LOST',
            });
          case 'stolen':
            return withEvent('STOLEN', `Reported stolen — ${payload?.reason || 'no reason recorded'}.`, {
              status: 'STOLEN',
            });
          case 'restore':
            return withEvent('RESTORED', 'Returned to service by the super admin.', {
              status: 'ACTIVE',
              lastHeartbeat: now,
            });
          case 'reassign':
            return withEvent(
              'ASSIGNED',
              `Reassigned to ${payload?.operator} (${payload?.operatorRole}) at ${payload?.branch}`,
              {
                branch: payload?.branch || device.branch,
                operator: payload?.operator || device.operator,
                operatorRole: payload?.operatorRole ?? device.operatorRole,
              },
            );
          default:
            return device;
        }
      }),
    }));
    setToast(`${id} updated — recorded on the device timeline`);
  };

  const enrollDevice = (draft: NewDeviceDraft): PosDevice => {
    const now = new Date().toISOString();
    const actor = session?.username ?? 'superadmin';
    const id = nextDeviceId(state.devices);
    // The wizard issues these with the activation code so they can be handed
    // over together; fall back to fresh ones for any older draft.
    const loginUsername = draft.loginUsername || loginUsernameFor(id);
    const device: PosDevice = {
      id,
      serial: draft.serial,
      model: draft.model,
      imei: draft.imei,
      firmware: draft.firmware,
      appVersion: '3.2.0',
      branch: draft.branch,
      operator: draft.operator,
      operatorRole: draft.operatorRole,
      status: 'ACTIVE',
      depositPaise: draft.depositPaise,
      enrolledAt: now,
      enrolledBy: actor,
      enrollmentMethod: draft.enrollmentMethod,
      loginUsername,
      loginPassword: draft.loginPassword || issueLoginPassword(),
      loginIssuedAt: now,
      lastHeartbeat: now,
      battery: 100,
      connectivity: 'Wi-Fi · activation handshake ok',
      nfcReady: true,
      qrReady: true,
      secureElement: 'Provisioned · keyed at enroll',
      events: [
        { at: now, kind: 'HEARTBEAT', note: 'Activation handshake completed · device online', actor: 'device' },
        {
          at: now,
          kind: 'ASSIGNED',
          note: `Assigned to ${draft.operator} (${draft.operatorRole}) at ${draft.branch}`,
          actor,
        },
        {
          at: now,
          kind: 'DEPOSIT',
          note: `Security deposit ${inr(draft.depositPaise)} collected via ${draft.depositMethod}`,
          actor,
        },
        {
          at: now,
          kind: 'ENROLLED',
          note: `Activated by ${draft.enrollmentMethod} · code ${draft.activationCode} · login ${loginUsername}${
            draft.notes ? ` · note: ${draft.notes}` : ''
          }`,
          actor,
        },
      ],
    };
    setState((prev) => ({ ...prev, devices: [device, ...prev.devices] }));
    return device;
  };

  const setPermission = (roleId: RoleId, menuId: MenuId, permission: Permission) => {
    setState((prev) => ({
      ...prev,
      roles: prev.roles.map((role) =>
        role.id === roleId ? { ...role, permissions: { ...role.permissions, [menuId]: permission } } : role,
      ),
    }));
  };

  const addUser = (user: { name: string; username: string; role: RoleId }) => {
    const now = new Date().toISOString();
    setState((prev) => ({
      ...prev,
      users: [
        ...prev.users,
        {
          id: `USR-${String(prev.users.length + 1).padStart(2, '0')}-${now.slice(11, 19).replace(/:/g, '')}`,
          name: user.name,
          username: user.username,
          role: user.role,
          status: 'ACTIVE',
          lastActive: now,
        },
      ],
    }));
    setToast(`${user.username} added with the ${user.role} role`);
  };

  const setUserRole = (id: string, role: RoleId) => {
    setState((prev) => ({
      ...prev,
      users: prev.users.map((user) => (user.id === id ? { ...user, role } : user)),
    }));
  };

  const toggleUser = (id: string) => {
    setState((prev) => ({
      ...prev,
      users: prev.users.map((user) =>
        user.id === id
          ? { ...user, status: user.status === 'ACTIVE' ? 'SUSPENDED' : 'ACTIVE' }
          : user,
      ),
    }));
  };

  const saveBackend = (config: BackendConfig) => {
    setState((prev) => ({ ...prev, backend: config }));
    void refresh(config);
    setToast('Backend settings saved');
  };

  const resetDemo = () => {
    resetStateStorage();
    refreshToken.current += 1;
    liveCustomers.current = [];
    const fresh = defaultState();
    setState(fresh);
    setCustomers(demoCustomers());
    setConnection(initialConnection);
    setPage('overview');
    setToast('Demo data reset to the seeded state');
    void refresh(fresh.backend);
  };

  if (!session) {
    return <Login onSignIn={handleSignIn} error={loginError} />;
  }

  const attentionCount = state.devices.filter((device) => device.status !== 'ACTIVE').length;
  const refreshNow = () => void refresh(state.backend);

  return (
    <>
      <Layout
        page={page}
        onNavigate={setPage}
        session={session}
        onSignOut={handleSignOut}
        dataStatus={dataStatus}
        dataNote={dataNote}
        onRefresh={refreshNow}
        deviceCount={state.devices.length}
        attentionCount={attentionCount}
        roles={state.roles}
      >
        {page === 'overview' && (
          <Overview
            devices={state.devices}
            customers={customers}
            roles={state.roles}
            users={state.users}
            session={session}
            onNavigate={setPage}
          />
        )}
        {page === 'devices' && (
          <Devices
            devices={state.devices}
            session={session}
            onAction={applyDeviceAction}
            onNavigate={setPage}
          />
        )}
        {page === 'enroll' && (
          <Enroll
            devices={state.devices}
            session={session}
            onEnroll={enrollDevice}
            onNavigate={setPage}
            onNotify={setToast}
          />
        )}
        {page === 'customers' && (
          <Customers
            customers={customers}
            dataStatus={dataStatus}
            dataNote={dataNote}
            onRefresh={refreshNow}
            onNotify={setToast}
            onOpenSettings={() => setPage('settings')}
          />
        )}
        {page === 'transactions' && (
          <Transactions customers={customers} dataStatus={dataStatus} onNotify={setToast} />
        )}
        {page === 'access' && (
          <Access
            roles={state.roles}
            users={state.users}
            session={session}
            onSetPermission={setPermission}
            onAddUser={addUser}
            onSetUserRole={setUserRole}
            onToggleUser={toggleUser}
            onNotify={setToast}
          />
        )}
        {page === 'settings' && (
          <Settings
            backend={state.backend}
            connection={connection}
            session={session}
            devices={state.devices}
            users={state.users as PortalUser[]}
            onSaveBackend={saveBackend}
            onRefresh={refreshNow}
            onReset={resetDemo}
            onNotify={setToast}
          />
        )}
      </Layout>

      {toast && (
        <div className="toast" role="status">
          {toast}
        </div>
      )}
    </>
  );
}
