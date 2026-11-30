import { defaultState, seedDevices, seedRoles, seedUsers, defaultBackend } from '../data/seed';
import type { PortalState, Session } from '../types';

const STATE_KEY = 'pos-portal:state:v1';
const SESSION_KEY = 'pos-portal:session:v1';

export function loadState(): PortalState {
  try {
    const raw = localStorage.getItem(STATE_KEY);
    if (!raw) return defaultState();
    const parsed = JSON.parse(raw) as Partial<PortalState>;
    return {
      devices: Array.isArray(parsed.devices) ? parsed.devices : seedDevices(),
      roles: Array.isArray(parsed.roles) ? parsed.roles : seedRoles(),
      users: Array.isArray(parsed.users) ? parsed.users : seedUsers(),
      backend: { ...defaultBackend(), ...(parsed.backend ?? {}) },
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
