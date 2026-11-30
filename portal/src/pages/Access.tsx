import { useState } from 'react';
import {
  Building2,
  CheckCircle2,
  Lock,
  Plus,
  ShieldCheck,
  Smartphone,
  UserRound,
  Users,
  Wallet,
} from 'lucide-react';
import { Card, Field, Modal, Pill, permissionLabel } from '../components/ui';
import { relativeTime } from '../lib/format';
import type { MenuId, Permission, PortalUser, RoleDefinition, RoleId, Session } from '../types';

interface AccessProps {
  roles: RoleDefinition[];
  users: PortalUser[];
  session: Session;
  onSetPermission: (roleId: RoleId, menuId: MenuId, permission: Permission) => void;
  onAddUser: (user: { name: string; username: string; role: RoleId }) => void;
  onSetUserRole: (id: string, role: RoleId) => void;
  onToggleUser: (id: string) => void;
  onNotify: (message: string) => void;
}

const MENUS: Array<{ id: MenuId; label: string; hint: string }> = [
  { id: 'overview', label: 'Overview', hint: 'Fleet health, deposits and ledger snapshot' },
  { id: 'devices', label: 'POS devices', hint: 'Device records and lifecycle actions' },
  { id: 'enroll', label: 'Enroll POS', hint: 'Issue new terminals and take deposits' },
  { id: 'customers', label: 'Customers', hint: 'Wallets, tags, QR and customer movements' },
  { id: 'transactions', label: 'Transactions', hint: 'Money in and money out across wallets' },
  { id: 'access', label: 'Roles & access', hint: 'Roles, users and menu permissions' },
  { id: 'settings', label: 'Settings', hint: 'Backend connection and demo reset' },
];

const ROLE_ICON: Record<RoleId, typeof ShieldCheck> = {
  SUPER_ADMIN: ShieldCheck,
  ADMIN: Building2,
  CASHIER: Wallet,
};

export function Access({
  roles,
  users,
  session,
  onSetPermission,
  onAddUser,
  onSetUserRole,
  onToggleUser,
  onNotify,
}: AccessProps) {
  const [selectedRole, setSelectedRole] = useState<RoleId>('ADMIN');
  const [dialogOpen, setDialogOpen] = useState(false);
  const [name, setName] = useState('');
  const [username, setUsername] = useState('');
  const [role, setRole] = useState<RoleId>('CASHIER');
  const [error, setError] = useState('');

  const active = roles.find((item) => item.id === selectedRole) ?? roles[0];
  const locked = active.id === 'SUPER_ADMIN';

  const submitUser = () => {
    if (name.trim().length < 3) {
      setError('Enter the person’s full name.');
      return;
    }
    if (username.trim().length < 3) {
      setError('Enter a username for the portal login.');
      return;
    }
    if (users.some((user) => user.username.toLowerCase() === username.trim().toLowerCase())) {
      setError('That username is already taken.');
      return;
    }
    onAddUser({ name: name.trim(), username: username.trim(), role });
    setDialogOpen(false);
    setName('');
    setUsername('');
    setRole('CASHIER');
    setError('');
  };

  return (
    <div className="page">
      <div className="page-head">
        <div>
          <h2>Roles, users and menus</h2>
          <p>
            Menu permissions for this portal. The mobile app keeps its own ADMIN / CASHIER scope for
            payments — nothing here changes the backend.
          </p>
        </div>
        <button className="btn primary" onClick={() => setDialogOpen(true)}>
          <Plus size={16} /> Add portal user
        </button>
      </div>

      <div className="role-grid">
        {roles.map((item) => {
          const Icon = ROLE_ICON[item.id];
          const count = users.filter((user) => user.role === item.id).length;
          const allowed = MENUS.filter((menu) => item.permissions[menu.id] !== 'none').length;
          return (
            <button
              key={item.id}
              className={`role-card ${selectedRole === item.id ? 'selected' : ''}`}
              onClick={() => setSelectedRole(item.id)}
            >
              <span className="role-icon">
                <Icon size={19} />
              </span>
              <div className="role-card-head">
                <strong>{item.name}</strong>
                {item.id === 'SUPER_ADMIN' && (
                  <Pill tone="brand">
                    <Lock size={11} /> Locked
                  </Pill>
                )}
              </div>
              <p>{item.description}</p>
              <div className="role-card-foot">
                <span>
                  <Users size={13} /> {count} users
                </span>
                <span>
                  <Smartphone size={13} /> {allowed}/{MENUS.length} menus
                </span>
              </div>
            </button>
          );
        })}
      </div>

      <div className="grid-2 access-grid">
        <Card
          title={`${active.name} · menu permissions`}
          subtitle={locked ? 'The super admin always keeps full access.' : 'Pick the menu scope for this role.'}
        >
          <ul className="perm-list">
            {MENUS.map((menu) => (
              <li key={menu.id}>
                <div className="perm-copy">
                  <strong>{menu.label}</strong>
                  <span>{menu.hint}</span>
                </div>
                <div className={`segmented ${locked ? 'disabled' : ''}`}>
                  {(['full', 'view', 'none'] as Permission[]).map((permission) => (
                    <button
                      key={permission}
                      className={active.permissions[menu.id] === permission ? 'active' : ''}
                      disabled={locked}
                      onClick={() => {
                        onSetPermission(active.id, menu.id, permission);
                        onNotify(`${active.name}: ${menu.label} → ${permissionLabel(permission)}`);
                      }}
                    >
                      {permission === 'full' ? 'Full' : permission === 'view' ? 'View' : 'None'}
                    </button>
                  ))}
                </div>
              </li>
            ))}
          </ul>
          <div className="inline-note">
            <ShieldCheck size={16} /> You are signed in as <strong>{session.username}</strong> with
            full access, so navigation never hides items for you.
          </div>
        </Card>

        <Card title="Portal users" subtitle={`${users.length} accounts across ${roles.length} roles`}>
          <ul className="user-list">
            {users.map((user) => (
              <li key={user.id}>
                <span className="avatar avatar-sm">
                  {user.name
                    .split(' ')
                    .map((part) => part[0])
                    .slice(0, 2)
                    .join('')}
                </span>
                <div className="user-main">
                  <strong>{user.name}</strong>
                  <span>
                    {user.username} · {relativeTime(user.lastActive)}
                  </span>
                </div>
                <select
                  value={user.role}
                  disabled={user.username === 'superadmin'}
                  onChange={(event) => {
                    onSetUserRole(user.id, event.target.value as RoleId);
                    onNotify(`${user.username} moved to ${event.target.value}`);
                  }}
                >
                  {roles.map((item) => (
                    <option key={item.id} value={item.id}>
                      {item.name}
                    </option>
                  ))}
                </select>
                <button
                  className={`btn sm ${user.status === 'ACTIVE' ? 'ghost' : 'secondary'}`}
                  onClick={() => {
                    onToggleUser(user.id);
                    onNotify(`${user.username} ${user.status === 'ACTIVE' ? 'suspended' : 'reactivated'}`);
                  }}
                >
                  {user.status === 'ACTIVE' ? 'Suspend' : 'Reactivate'}
                </button>
              </li>
            ))}
          </ul>
          <div className="inline-note">
            <UserRound size={16} /> New users get portal access only — device enrollment stays with
            admin and super admin roles.
          </div>
        </Card>
      </div>

      <Card title="Menu access at a glance" subtitle="What each role can open in this portal">
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr>
                <th>Role</th>
                {MENUS.map((menu) => (
                  <th key={menu.id}>{menu.label}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {roles.map((item) => (
                <tr key={item.id}>
                  <td>
                    <div className="cell-stack">
                      <strong>{item.name}</strong>
                      <span>{users.filter((user) => user.role === item.id).length} users</span>
                    </div>
                  </td>
                  {MENUS.map((menu) => {
                    const permission = item.permissions[menu.id];
                    return (
                      <td key={menu.id}>
                        <span
                          className={`perm-dot ${permission === 'full' ? 'full' : permission === 'view' ? 'view' : 'none'}`}
                          title={permissionLabel(permission)}
                        >
                          {permission === 'none' ? '—' : permission === 'view' ? 'View' : 'Full'}
                        </span>
                      </td>
                    );
                  })}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </Card>

      {dialogOpen && (
        <Modal
          title="Add a portal user"
          subtitle="Demo account — it is stored in this browser only."
          onClose={() => setDialogOpen(false)}
          footer={
            <>
              <button className="btn ghost" onClick={() => setDialogOpen(false)}>
                Cancel
              </button>
              <button className="btn primary" onClick={submitUser}>
                <CheckCircle2 size={16} /> Create user
              </button>
            </>
          }
        >
          <div className="form-grid">
            <Field label="Full name">
              <input
                value={name}
                onChange={(event) => {
                  setName(event.target.value);
                  setError('');
                }}
                placeholder="Ravi Menon"
              />
            </Field>
            <Field label="Username">
              <input
                value={username}
                onChange={(event) => {
                  setUsername(event.target.value);
                  setError('');
                }}
                placeholder="ravi.ops"
              />
            </Field>
            <Field label="Role" hint="Menu permissions come from the role you pick.">
              <select value={role} onChange={(event) => setRole(event.target.value as RoleId)}>
                {roles.map((item) => (
                  <option key={item.id} value={item.id}>
                    {item.name}
                  </option>
                ))}
              </select>
            </Field>
            {error && <div className="field-error">{error}</div>}
          </div>
        </Modal>
      )}
    </div>
  );
}
