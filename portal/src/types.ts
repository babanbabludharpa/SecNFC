export type MenuId =
  | 'overview'
  | 'devices'
  | 'enroll'
  | 'customers'
  | 'transactions'
  | 'access'
  | 'settings';

export type Permission = 'full' | 'view' | 'none';

export type RoleId = 'SUPER_ADMIN' | 'ADMIN' | 'CASHIER';

export type DeviceStatus = 'ACTIVE' | 'PENDING' | 'LOST' | 'STOLEN' | 'REVOKED';

export type DeviceEventKind =
  | 'ENROLLED'
  | 'ASSIGNED'
  | 'DEPOSIT'
  | 'HEARTBEAT'
  | 'LOST'
  | 'STOLEN'
  | 'REVOKED'
  | 'RESTORED';

export interface DeviceEvent {
  at: string;
  kind: DeviceEventKind;
  note: string;
  actor: string;
}

export interface PosDevice {
  id: string;
  serial: string;
  model: string;
  imei: string;
  firmware: string;
  appVersion: string;
  branch: string;
  operator: string;
  operatorRole: 'ADMIN' | 'CASHIER';
  status: DeviceStatus;
  depositPaise: number;
  enrolledAt: string;
  enrolledBy: string;
  enrollmentMethod: string;
  loginUsername: string;
  loginPassword: string;
  loginIssuedAt: string;
  lastHeartbeat: string | null;
  battery: number | null;
  connectivity: string;
  nfcReady: boolean;
  qrReady: boolean;
  secureElement: string;
  events: DeviceEvent[];
}

export interface RoleDefinition {
  id: RoleId;
  name: string;
  description: string;
  permissions: Record<MenuId, Permission>;
}

export interface PortalUser {
  id: string;
  name: string;
  username: string;
  role: RoleId;
  status: 'ACTIVE' | 'SUSPENDED';
  lastActive: string;
}

export interface BackendConfig {
  baseUrl: string;
  username: string;
  password: string;
  enabled: boolean;
}

export interface PortalState {
  devices: PosDevice[];
  roles: RoleDefinition[];
  users: PortalUser[];
  backend: BackendConfig;
}

export interface NewDeviceDraft {
  serial: string;
  model: string;
  imei: string;
  firmware: string;
  branch: string;
  operator: string;
  operatorRole: 'ADMIN' | 'CASHIER';
  depositPaise: number;
  depositMethod: string;
  activationCode: string;
  enrollmentMethod: string;
  notes: string;
  /** Issued with the activation code, handed to the customer. Display only. */
  loginUsername: string;
  loginPassword: string;
}

export interface Session {
  username: string;
  name: string;
  role: RoleId;
  signedInAt: string;
}

export type DataStatus = 'demo' | 'loading' | 'live' | 'offline';

export interface DataConnection {
  status: DataStatus;
  note: string;
  baseUrl: string | null;
  viaProxy: boolean;
  customerCount: number;
  txnCount: number;
  latencyMs: number | null;
  checkedAt: string | null;
  error: string | null;
}

export interface PortalTxn {
  id: string;
  customerId: number;
  customerName: string;
  amountPaise: number;
  direction: 'CREDIT' | 'DEBIT';
  narration: string;
  channel: string;
  type: string;
  createdAt: string;
  offline: boolean;
}

export interface PortalCustomer {
  id: number;
  name: string;
  phone: string;
  status: string;
  walletCode: string | null;
  balancePaise: number;
  walletStatus: string | null;
  hasTag: boolean;
  hasQr: boolean;
  txns: PortalTxn[];
}
