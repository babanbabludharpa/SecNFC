import type {
  BackendConfig,
  PortalCustomer,
  PortalState,
  PortalTxn,
  PortalUser,
  PosDevice,
  RoleDefinition,
} from '../types';

function hoursAgo(hours: number): string {
  return new Date(Date.now() - hours * 3600_000).toISOString();
}

function daysAgo(days: number): string {
  return new Date(Date.now() - days * 86_400_000).toISOString();
}

const PASSWORD_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

/** Display-only handover password: the portal never authenticates with it. */
export function issueLoginPassword(): string {
  const block = () =>
    Array.from(
      { length: 4 },
      () => PASSWORD_ALPHABET[Math.floor(Math.random() * PASSWORD_ALPHABET.length)],
    ).join('');
  return `${block()}-${block()}`;
}

export function loginUsernameFor(deviceId: string): string {
  return `pos${deviceId.replace(/\D/g, '') || '0000'}`;
}

/**
 * The next terminal id in the POS-#### series. The enrollment wizard issues the
 * activation code and the customer login from this number before the device
 * record exists, so both sides read the id from the same rule.
 */
export function nextDeviceId(devices: PosDevice[]): string {
  const highest = devices.reduce(
    (max, device) => Math.max(max, Number(device.id.replace(/\D/g, '')) || 1000),
    1000,
  );
  return `POS-${highest + 1}`;
}

export function seedDevices(): PosDevice[] {
  return [
    {
      id: 'POS-1001',
      serial: '25FAT00126',
      model: 'Wepsol HOOKS 2.0',
      imei: '356938035643809',
      firmware: '2.4.1',
      appVersion: '3.2.0',
      branch: 'Main Counter',
      operator: 'admin',
      operatorRole: 'ADMIN',
      status: 'ACTIVE',
      depositPaise: 500_000,
      enrolledAt: daysAgo(46),
      enrolledBy: 'superadmin',
      enrollmentMethod: 'QR scan',
      loginUsername: 'pos1001',
      loginPassword: 'KX4P-92MF',
      loginIssuedAt: daysAgo(46),
      lastHeartbeat: hoursAgo(0.1),
      battery: 92,
      connectivity: 'Wi-Fi · strong',
      nfcReady: true,
      qrReady: true,
      secureElement: 'Provisioned · keyed',
      events: [
        { at: hoursAgo(0.1), kind: 'HEARTBEAT', note: 'Offline queue drained · 0 pending', actor: 'device' },
        { at: hoursAgo(5), kind: 'HEARTBEAT', note: 'Synced 3 payments · counter 41', actor: 'device' },
        { at: daysAgo(3), kind: 'ASSIGNED', note: 'Operator admin confirmed on Main Counter', actor: 'superadmin' },
        { at: daysAgo(46), kind: 'DEPOSIT', note: 'Security deposit ₹5,000 collected via UPI', actor: 'superadmin' },
        { at: daysAgo(46), kind: 'ENROLLED', note: 'Activated by QR scan · key injected into secure element', actor: 'superadmin' },
      ],
    },
    {
      id: 'POS-1002',
      serial: '9F1FNSN22002',
      model: 'Android Device',
      imei: '356938035643817',
      firmware: '2.4.1',
      appVersion: '3.2.0',
      branch: 'Counter 2',
      operator: 'cashier',
      operatorRole: 'CASHIER',
      status: 'ACTIVE',
      depositPaise: 300_000,
      enrolledAt: daysAgo(31),
      enrolledBy: 'superadmin',
      enrollmentMethod: 'QR scan',
      loginUsername: 'pos1002',
      loginPassword: 'TM77-4QWK',
      loginIssuedAt: daysAgo(31),
      lastHeartbeat: hoursAgo(0.4),
      battery: 78,
      connectivity: 'Wi-Fi · fair',
      nfcReady: true,
      qrReady: true,
      secureElement: 'Provisioned · keyed',
      events: [
        { at: hoursAgo(0.4), kind: 'HEARTBEAT', note: 'Device healthy · app 3.2.0', actor: 'device' },
        { at: hoursAgo(26), kind: 'HEARTBEAT', note: 'Synced 5 payments · counter 28', actor: 'device' },
        { at: daysAgo(31), kind: 'DEPOSIT', note: 'Security deposit ₹3,000 collected via cash', actor: 'superadmin' },
        { at: daysAgo(31), kind: 'ENROLLED', note: 'Activated by QR scan · key injected into secure element', actor: 'superadmin' },
      ],
    },
  ];
}

const allMenus = {
  overview: 'full',
  devices: 'full',
  enroll: 'full',
  customers: 'full',
  transactions: 'full',
  access: 'full',
  settings: 'full',
} as const;

export function seedRoles(): RoleDefinition[] {
  return [
    {
      id: 'SUPER_ADMIN',
      name: 'Super admin',
      description: 'Platform owner. Issues devices, moves deposits and manages every role.',
      permissions: { ...allMenus },
    },
    {
      id: 'ADMIN',
      name: 'Merchant admin',
      description: 'Runs the merchant: fleet, staff, deposits and the full ledger view.',
      permissions: {
        overview: 'full',
        devices: 'full',
        enroll: 'full',
        customers: 'full',
        transactions: 'full',
        access: 'view',
        settings: 'view',
      },
    },
    {
      id: 'CASHIER',
      name: 'Cashier',
      description: 'Counter operator. Takes payments and syncs; no device or deposit control.',
      permissions: {
        overview: 'view',
        devices: 'view',
        enroll: 'none',
        customers: 'view',
        transactions: 'view',
        access: 'none',
        settings: 'none',
      },
    },
  ];
}

export function seedUsers(): PortalUser[] {
  return [
    {
      id: 'USR-01',
      name: 'Platform Superadmin',
      username: 'superadmin',
      role: 'SUPER_ADMIN',
      status: 'ACTIVE',
      lastActive: hoursAgo(0.05),
    },
    {
      id: 'USR-02',
      name: 'Demo Mart Admin',
      username: 'admin',
      role: 'ADMIN',
      status: 'ACTIVE',
      lastActive: hoursAgo(2),
    },
    {
      id: 'USR-03',
      name: 'Counter Cashier',
      username: 'cashier',
      role: 'CASHIER',
      status: 'ACTIVE',
      lastActive: hoursAgo(5),
    },
    {
      id: 'USR-04',
      name: 'Priya Sharma',
      username: 'priya.ops',
      role: 'CASHIER',
      status: 'ACTIVE',
      lastActive: daysAgo(4),
    },
  ];
}

export function defaultBackend(): BackendConfig {
  return {
    // Empty means "same origin": the portal's own /api route, which Vite
    // proxies to the Spring backend (BACKEND_URL overrides the target).
    baseUrl: '',
    username: 'admin',
    password: 'Admin@123',
    enabled: true,
  };
}

export function defaultState(): PortalState {
  return {
    devices: seedDevices(),
    roles: seedRoles(),
    users: seedUsers(),
    backend: defaultBackend(),
  };
}

function demoCustomer(
  id: number,
  name: string,
  rawPhone: string,
  walletCode: string | null,
  balancePaise: number,
  hasTag: boolean,
  hasQr: boolean,
  txns: Array<[PortalTxn['direction'], number, string, string, string, string]>,
): PortalCustomer {
  return {
    id,
    name,
    phone: rawPhone,
    status: 'ACTIVE',
    walletCode,
    balancePaise,
    walletStatus: walletCode ? 'ACTIVE' : null,
    hasTag,
    hasQr,
    txns: txns.map(([direction, amountPaise, narration, channel, type, createdAt], index) => ({
      id: `TXN-${id}-${index + 1}`,
      customerId: id,
      customerName: name,
      amountPaise,
      direction,
      narration,
      channel,
      type,
      createdAt,
      offline: false,
    })),
  };
}

export function demoCustomers(): PortalCustomer[] {
  return [
    demoCustomer(1, 'Rahul Kumar', '9876543210', 'NW-4F2A-91C3', 84_250, true, true, [
      ['CREDIT', 100_000, 'Wallet recharge · UPI', 'MOCK_UPI', 'RECHARGE', hoursAgo(2)],
      ['DEBIT', 18_000, 'Payment to Demo Mart', 'NFC', 'PAYMENT', hoursAgo(6)],
      ['DEBIT', 12_500, 'Payment to Demo Mart', 'QR', 'PAYMENT', hoursAgo(27)],
      ['CREDIT', 50_000, 'Wallet recharge · cash', 'CASH', 'RECHARGE', daysAgo(2)],
      ['DEBIT', 9_900, 'Payment to Demo Mart', 'NFC', 'PAYMENT', daysAgo(3)],
      ['DEBIT', 25_000, 'Payment to Demo Mart', 'QR', 'PAYMENT', daysAgo(4)],
      ['CREDIT', 20_000, 'Wallet recharge · UPI', 'MOCK_UPI', 'RECHARGE', daysAgo(6)],
      ['DEBIT', 4_500, 'Payment to Demo Mart', 'QR', 'PAYMENT', daysAgo(7)],
      ['DEBIT', 1_500, 'Payment to Demo Mart', 'NFC', 'PAYMENT', daysAgo(9)],
      ['CREDIT', 5_000, 'Staff adjustment', 'CASH', 'RECHARGE', daysAgo(11)],
    ]),
    demoCustomer(2, 'Priya Sharma', '9812345678', 'NW-8B7D-22E1', 25_000, false, true, [
      ['CREDIT', 40_000, 'Wallet recharge · UPI', 'MOCK_UPI', 'RECHARGE', hoursAgo(4)],
      ['DEBIT', 7_500, 'Payment to Demo Mart', 'QR', 'PAYMENT', hoursAgo(9)],
      ['DEBIT', 22_000, 'Payment to Demo Mart', 'QR', 'PAYMENT', daysAgo(2)],
      ['CREDIT', 15_000, 'Wallet recharge · cash', 'CASH', 'RECHARGE', daysAgo(5)],
      ['DEBIT', 500, 'Payment to Demo Mart', 'QR', 'PAYMENT', daysAgo(8)],
    ]),
    demoCustomer(3, 'Imran Sheikh', '9001234567', 'NW-1C9E-77A4', 126_000, true, false, [
      ['DEBIT', 15_000, 'Payment to Demo Mart', 'NFC', 'PAYMENT', hoursAgo(1)],
      ['CREDIT', 200_000, 'Wallet recharge · UPI', 'MOCK_UPI', 'RECHARGE', hoursAgo(21)],
      ['DEBIT', 32_000, 'Payment to Demo Mart', 'NFC', 'PAYMENT', daysAgo(1)],
      ['DEBIT', 6_000, 'Payment to Demo Mart', 'NFC', 'PAYMENT', daysAgo(3)],
      ['CREDIT', 25_000, 'Wallet recharge · cash', 'CASH', 'RECHARGE', daysAgo(4)],
    ]),
    demoCustomer(4, 'Ananya Rao', '9870001122', null, 0, false, false, []),
  ];
}
