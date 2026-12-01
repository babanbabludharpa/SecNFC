import {
  defaultState,
  issueLoginPassword,
  loginUsernameFor,
  seedDevices,
  seedRoles,
  seedUsers,
  defaultBackend,
} from '../data/seed';
import type { BackendConfig, PortalState, PosDevice, Session } from '../types';

/** Older builds hardcoded http://localhost:8080; the same-origin proxy replaces it. */
function migrateBackend(saved: Partial<BackendConfig>): BackendConfig {
  const backend = { ...defaultBackend(), ...saved };
  if (/^https?:\/\/(localhost|127\.0\.0\.1):8080\/?$/.test(backend.baseUrl.trim())) {
    backend.baseUrl = '';
  }
  return backend;
}

/** The two terminals already on the fleet: their identity is fixed in the portal. */
const FLEET_IDENTITY: Record<string, { serial: string; model: string }> = {
  'POS-1001': { serial: '25FAT00126', model: 'Wepsol HOOKS 2.0' },
  'POS-1002': { serial: '9F1FNSN22002', model: 'Android Device' },
};

/** A browser that saved an older fleet keeps that model name; correct it on load. */
function withFleetIdentity(device: PosDevice): PosDevice {
  const identity = FLEET_IDENTITY[device.id];
  if (!identity) return device;
  if (device.serial === identity.serial && device.model === identity.model) return device;
  return { ...device, serial: identity.serial, model: identity.model };
}

function withLogin(device: PosDevice): PosDevice {
  if (device.loginUsername && device.loginPassword) return device;
  return {
    ...device,
    loginUsername: device.loginUsername || loginUsernameFor(device.id),
    loginPassword: device.loginPassword || issueLoginPassword(),
    loginIssuedAt: device.loginIssuedAt || device.enrolledAt,
  };
}

const STATE_KEY = 'pos-portal:state:v1';
const SESSION_KEY = 'pos-portal:session:v1';

export function loadState(): PortalState {
  try {
    const raw = localStorage.getItem(STATE_KEY);
    if (!raw) return defaultState();
    const parsed = JSON.parse(raw) as Partial<PortalState>;
    return {
      devices: Array.isArray(parsed.devices)
        ? parsed.devices.map(withFleetIdentity).map(withLogin)
        : seedDevices(),
      roles: Array.isArray(parsed.roles) ? parsed.roles : seedRoles(),
      users: Array.isArray(parsed.users) ? parsed.users : seedUsers(),
      backend: migrateBackend(parsed.backend ?? {}),
    };
  } catch {
    return defaultState();
  }
}

export function saveState(state: PortalState): void {
  try {
    localStorage.setItem(STATE_KEY, JSON.stringify(state));
  } catch {
    // Storage can be full or blocked; the session keeps working in memory.
  }
}

export function resetStateStorage(): void {
  try {
    localStorage.removeItem(STATE_KEY);
  } catch {
    // ignore
  }
}

export function loadSession(): Session | null {
  try {
    const raw = localStorage.getItem(SESSION_KEY);
    return raw ? (JSON.parse(raw) as Session) : null;
  } catch {
    return null;
  }
}

export function saveSession(session: Session): void {
  try {
    localStorage.setItem(SESSION_KEY, JSON.stringify(session));
  } catch {
    // ignore
  }
}

export function clearSession(): void {
  try {
    localStorage.removeItem(SESSION_KEY);
  } catch {
    // ignore
  }
}
