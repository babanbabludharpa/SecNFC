import { useState, type ReactNode } from 'react';
import {
  Bell,
  ChevronRight,
  LayoutDashboard,
  LogOut,
  Menu as MenuIcon,
  PlusCircle,
  ReceiptText,
  RefreshCw,
  Settings as SettingsIcon,
  ShieldCheck,
  Smartphone,
  Users,
  X,
} from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { BrandLogos } from './BrandLogos';
import { initials } from '../lib/format';
import type { DataStatus, MenuId, RoleDefinition, Session } from '../types';

interface NavItem {
  id: MenuId;
  label: string;
  icon: LucideIcon;
  group: string;
}

const NAV: NavItem[] = [
  { id: 'overview', label: 'Overview', icon: LayoutDashboard, group: 'Fleet' },
  { id: 'devices', label: 'POS devices', icon: Smartphone, group: 'Fleet' },
  { id: 'enroll', label: 'Enroll POS', icon: PlusCircle, group: 'Fleet' },
  { id: 'customers', label: 'Customers', icon: Users, group: 'Data' },
  { id: 'transactions', label: 'Transactions', icon: ReceiptText, group: 'Data' },
  { id: 'access', label: 'Roles & access', icon: ShieldCheck, group: 'Governance' },
  { id: 'settings', label: 'Settings', icon: SettingsIcon, group: 'Governance' },
];

const PAGE_META: Record<MenuId, { title: string; subtitle: string }> = {
  overview: { title: 'Fleet overview', subtitle: 'Onboarding, device readiness and live ledger totals' },
  devices: { title: 'POS devices', subtitle: 'Enrolled terminals, assignments and lifecycle actions' },
  enroll: { title: 'Enroll a POS device', subtitle: 'Collect device identity, activation code, operator and deposit' },
  customers: { title: 'Customers', subtitle: 'Pulled from the backend — balances, tags, QR and last 10 movements' },
  transactions: { title: 'Transactions', subtitle: 'Money in and money out across every customer wallet' },
  access: { title: 'Roles & access', subtitle: 'Super admin, merchant admin and cashier menus' },
  settings: { title: 'Settings', subtitle: 'Backend connection, demo data and portal account' },
};

const GROUPS = ['Fleet', 'Data', 'Governance'];

const STATUS_META: Record<DataStatus, { label: string; tone: string }> = {
  live: { label: 'Live backend', tone: 'ok' },
  loading: { label: 'Syncing…', tone: 'info' },
  demo: { label: 'Demo data', tone: 'muted' },
  offline: { label: 'Backend offline', tone: 'warn' },
};

interface LayoutProps {
  page: MenuId;
  onNavigate: (page: MenuId) => void;
  session: Session;
  onSignOut: () => void;
  dataStatus: DataStatus;
  dataNote: string;
  onRefresh: () => void;
  deviceCount: number;
  attentionCount: number;
  roles: RoleDefinition[];
  children: ReactNode;
}

export function Layout({
  page,
  onNavigate,
  session,
  onSignOut,
  dataStatus,
  dataNote,
  onRefresh,
  deviceCount,
  attentionCount,
  roles,
  children,
}: LayoutProps) {
  const [navOpen, setNavOpen] = useState(false);
  const meta = PAGE_META[page];
  const status = STATUS_META[dataStatus];
  const role = roles.find((r) => r.id === session.role);
  const permissionFor = (id: MenuId) => role?.permissions[id] ?? 'none';
  const visibleNav = NAV.filter((item) => permissionFor(item.id) !== 'none');
  const canEnroll = permissionFor('enroll') === 'full';

  const go = (id: MenuId) => {
    onNavigate(id);
    setNavOpen(false);
  };

  return (
    <div className="shell">
      {navOpen && <div className="nav-scrim" onClick={() => setNavOpen(false)} />}
      <aside className={`sidebar ${navOpen ? 'open' : ''}`}>
        <div className="sidebar-brand">
          <BrandLogos size={38} gap={8} />
          <div>
            <strong>POS Enrollments</strong>
            <span>&amp; management system</span>
          </div>
          <button className="icon-btn nav-close" onClick={() => setNavOpen(false)} aria-label="Close menu">
            <X size={18} />
          </button>
        </div>

        <nav className="sidebar-nav">
          {GROUPS.map((group) => {
            const items = visibleNav.filter((item) => item.group === group);
            if (!items.length) return null;
            return (
              <div className="nav-group" key={group}>
                <span className="nav-group-label">{group}</span>
                {items.map((item) => {
                  const Icon = item.icon;
                  const active = page === item.id;
                  return (
                    <button
                      key={item.id}
                      className={`nav-item ${active ? 'active' : ''}`}
                      onClick={() => go(item.id)}
                    >
                      <Icon size={18} />
                      <span>{item.label}</span>
                      {item.id === 'devices' && deviceCount > 0 && (
                        <span className="nav-badge">{deviceCount}</span>
                      )}
                      {active && <ChevronRight size={15} className="nav-chevron" />}
                    </button>
                  );
                })}
              </div>
            );
          })}
        </nav>

        <div className="sidebar-card">
          <span className="sidebar-card-title">Fleet health</span>
          <div className="sidebar-card-row">
            <strong>{deviceCount}</strong>
            <span>devices issued</span>
          </div>
          <div className={`sidebar-card-note ${attentionCount ? 'warn' : ''}`}>
            {attentionCount
              ? `${attentionCount} device${attentionCount > 1 ? 's' : ''} need attention`
              : 'All devices active and synced'}
          </div>
        </div>

        <div className="sidebar-user">
          <span className="avatar avatar-sm">{initials(session.name)}</span>
          <div>
            <strong>{session.name}</strong>
            <span>{role?.name ?? session.role}</span>
          </div>
          <button className="icon-btn" onClick={onSignOut} aria-label="Sign out" title="Sign out">
            <LogOut size={17} />
          </button>
        </div>
      </aside>

      <div className="main">
        <header className="topbar">
          <button className="icon-btn nav-toggle" onClick={() => setNavOpen(true)} aria-label="Open menu">
            <MenuIcon size={20} />
          </button>
          <div className="topbar-title">
            <h1>{meta.title}</h1>
            <p>{meta.subtitle}</p>
          </div>
          <div className="topbar-actions">
            <span className={`pill pill-${status.tone} source-pill`} title={dataNote}>
              <span className="dot" />
              {status.label}
            </span>
            {canEnroll && (
              <button className="btn primary topbar-cta" onClick={() => go('enroll')}>
                <PlusCircle size={16} /> Enroll POS
              </button>
            )}
            <button
              className="icon-btn"
              onClick={onRefresh}
              title={dataNote}
              aria-label="Re-pull backend data"
            >
              <RefreshCw size={17} className={dataStatus === 'loading' ? 'spin' : ''} />
            </button>
            <button className="icon-btn" aria-label="Notifications" title="Audit trail lives in the activity feed">
              <Bell size={17} />
            </button>
            <span className="avatar">{initials(session.name)}</span>
          </div>
        </header>

        <main className="content">{children}</main>
      </div>
    </div>
  );
}
