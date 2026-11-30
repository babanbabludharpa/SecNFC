import type { BackendConfig, PortalCustomer, PortalTxn } from '../types';

const TIMEOUT_MS = 10_000;
const CUSTOMER_LIMIT = 50;
const DETAIL_CONCURRENCY = 8;

interface LoginResponse {
  accessToken: string;
  refreshToken: string;
  expiresInSeconds: number;
  userId: number;
  username: string;
  role: string;
  merchantId: number | null;
}

interface BackendCustomerSummary {
  id: number;
  name: string;
  phone: string;
  status: string;
  walletCode: string | null;
  balancePaise: number | null;
  hasTag: boolean;
  hasQr: boolean;
}

interface BackendWallet {
  code: string;
  balancePaise: number;
  status: string;
}

interface BackendTxn {
  id: number;
  amountPaise: number;
  narration: string | null;
  channel: string | null;
  offline: boolean;
  createdAt: string;
  merchantId: number;
  direction?: string;
  type?: string | null;
}

interface BackendCustomerDetail {
  id: number;
  name: string;
  phone: string;
  status: string;
  createdAt: string;
  wallet: BackendWallet | null;
  txns: BackendTxn[];
}

export type ApiErrorKind =
  | 'config'
  | 'network'
  | 'timeout'
  | 'auth'
  | 'forbidden'
  | 'http'
  | 'shape';

export class ApiError extends Error {
  readonly kind: ApiErrorKind;
  readonly status: number;

  constructor(message: string, kind: ApiErrorKind = 'http', status = 0, hint = '') {
    super(hint ? `${message} — ${hint}` : message);
    this.name = 'ApiError';
    this.kind = kind;
    this.status = status;
  }
}

function normalizeBase(raw: string): string {
  const value = raw.trim().replace(/\/+$/, '');
  if (!value) return '';
  return /^https?:\/\//i.test(value) ? value : `http://${value}`;
}

function baseLabel(base: string): string {
  return base || `${window.location.origin} (portal proxy)`;
}

function isLocalPage(): boolean {
  const host = window.location.hostname;
  return host === 'localhost' || host === '127.0.0.1' || host === '::1' || host === '[::1]';
}

/**
 * The backend URL is optional on purpose: an empty value means "ask the server
 * that served this page", which the dev/preview server proxies to Spring. That
 * path has no CORS and no mixed-content problem.
 */
export function candidateBases(config: BackendConfig): string[] {
  const configured = normalizeBase(config.baseUrl);
  const bases: string[] = [];
  if (configured) bases.push(configured);
  if (!bases.includes('')) bases.push('');
  if (!configured && isLocalPage()) {
    bases.push('http://localhost:8080', 'http://127.0.0.1:8080');
  }
  return bases;
}

function statusKind(status: number): ApiErrorKind {
  if (status === 401) return 'auth';
  if (status === 403) return 'forbidden';
  return 'http';
}

function hintForStatus(status: number): string {
  if (status === 401) {
    return 'The seeded backend login is admin / Admin@123 — check the API username and password in Settings.';
  }
  if (status === 403) {
    return 'The backend accepted the login but this account may not read this endpoint (some routes need the ADMIN role).';
  }
  if (status === 404) {
    return 'Use the backend base URL only, for example http://localhost:8080, with no /api or path at the end.';
  }
  if (status >= 500) {
    return 'The backend threw an error — check its console for the stack trace.';
  }
  return '';
}

async function errorMessage(response: Response): Promise<string> {
  try {
    const text = await response.text();
    if (!text) return '';
    try {
      const body = JSON.parse(text) as { message?: string; error?: string };
      return body.message ?? body.error ?? text.slice(0, 160);
    } catch {
      return text.slice(0, 160);
    }
  } catch {
    return '';
  }
}

async function request<T>(url: string, init: RequestInit = {}): Promise<T> {
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), TIMEOUT_MS);
  try {
    let response: Response;
    try {
      response = await fetch(url, { ...init, signal: controller.signal, cache: 'no-store' });
    } catch (error) {
      if (error instanceof DOMException && error.name === 'AbortError') {
        throw new ApiError(
          `No answer within ${TIMEOUT_MS / 1000}s from ${url}`,
          'timeout',
          0,
          'the backend may still be starting, or the URL points at the wrong host',
        );
      }
      const blockedMixedContent = window.location.protocol === 'https:' && url.startsWith('http://');
      throw new ApiError(
        `Cannot reach ${url}`,
        'network',
        0,
        blockedMixedContent
          ? 'this page runs on HTTPS so the browser blocks plain-HTTP calls; leave the backend URL empty and let the portal proxy /api'
          : 'start the Spring backend and check the URL is reachable from this browser',
      );
    }

    if (!response.ok) {
      const detail = await errorMessage(response);
      throw new ApiError(
        `Backend answered ${response.status}${detail ? ` — ${detail}` : ''}`,
        statusKind(response.status),
        response.status,
        hintForStatus(response.status),
      );
    }

    if (response.status === 204) return undefined as T;
    try {
      return (await response.json()) as T;
    } catch {
      throw new ApiError(
        `${url} did not return JSON`,
        'shape',
        response.status,
        'is this really the Spring backend?',
      );
    }
  } finally {
    window.clearTimeout(timer);
  }
}

function path(base: string, suffix: string): string {
  return `${base}${suffix}`;
}

async function login(baseUrl: string, username: string, password: string): Promise<LoginResponse> {
  const auth = await request<LoginResponse>(path(baseUrl, '/api/auth/login'), {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ username, password }),
  });
  if (!auth || typeof auth.accessToken !== 'string' || !auth.accessToken) {
    throw new ApiError('/api/auth/login did not return an access token', 'shape', 200);
  }
  return auth;
}

async function customerList(baseUrl: string, token: string): Promise<BackendCustomerSummary[]> {
  const rows = await request<BackendCustomerSummary[]>(
    path(baseUrl, `/api/customers?limit=${CUSTOMER_LIMIT}`),
    { headers: { Authorization: `Bearer ${token}` } },
  );
  if (!Array.isArray(rows)) {
    throw new ApiError('/api/customers did not return a list', 'shape', 200);
  }
  return rows;
}

async function customerDetail(
  baseUrl: string,
  token: string,
  id: number,
): Promise<BackendCustomerDetail> {
  return request<BackendCustomerDetail>(path(baseUrl, `/api/customers/${id}`), {
    headers: { Authorization: `Bearer ${token}` },
  });
}

function toPortalTxn(txn: BackendTxn, customer: { id: number; name: string }): PortalTxn {
  const direction = txn.direction === 'CREDIT' ? 'CREDIT' : 'DEBIT';
  return {
    id: `BE-${txn.id}`,
    customerId: customer.id,
    customerName: customer.name,
    amountPaise: txn.amountPaise,
    direction,
    narration: txn.narration ?? (direction === 'CREDIT' ? 'Wallet recharge' : 'Payment'),
    channel: txn.channel ?? '—',
    type: txn.type ?? (direction === 'CREDIT' ? 'RECHARGE' : 'PAYMENT'),
    createdAt: txn.createdAt,
    offline: txn.offline,
  };
}

export interface BackendSnapshot {
  customers: PortalCustomer[];
  username: string;
  role: string;
  baseUrl: string;
  viaProxy: boolean;
  customerCount: number;
  txnCount: number;
  detailFailures: number;
  latencyMs: number;
}

async function pull(
  base: string,
  config: BackendConfig,
  withDetails: boolean,
): Promise<BackendSnapshot> {
  const started = performance.now();
  const auth = await login(base, config.username.trim(), config.password);
  const summaries = (await customerList(base, auth.accessToken)).slice(0, CUSTOMER_LIMIT);

  const details = new Map<number, BackendCustomerDetail>();
  let detailFailures = 0;

  if (withDetails && summaries.length) {
    let cursor = 0;
    const worker = async () => {
      while (cursor < summaries.length) {
        const summary = summaries[cursor];
        cursor += 1;
        try {
          details.set(summary.id, await customerDetail(base, auth.accessToken, summary.id));
        } catch {
          detailFailures += 1;
        }
      }
    };
    await Promise.all(
      Array.from({ length: Math.min(DETAIL_CONCURRENCY, summaries.length) }, () => worker()),
    );
    if (detailFailures === summaries.length) {
      throw new ApiError(
        `Customers loaded, but all ${summaries.length} transaction-history calls failed`,
        'http',
        0,
        'the login token may have expired, try again',
      );
    }
  }

  const customers: PortalCustomer[] = summaries.map((summary) => {
    const detail = details.get(summary.id) ?? null;
    const wallet = detail?.wallet ?? null;
    const txns = (detail?.txns ?? [])
      .map((txn) => toPortalTxn(txn, summary))
      .sort((a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime());
    return {
      id: summary.id,
      name: summary.name,
      phone: summary.phone,
      status: summary.status,
      walletCode: wallet?.code ?? summary.walletCode,
      balancePaise: wallet?.balancePaise ?? summary.balancePaise ?? 0,
      walletStatus: wallet?.status ?? null,
      hasTag: summary.hasTag,
      hasQr: summary.hasQr,
      txns,
    };
  });

  return {
    customers,
    username: auth.username,
    role: auth.role,
    baseUrl: base ? base : window.location.origin,
    viaProxy: !base,
    customerCount: customers.length,
    txnCount: customers.reduce((total, customer) => total + customer.txns.length, 0),
    detailFailures,
    latencyMs: Math.round(performance.now() - started),
  };
}

async function attempt(
  config: BackendConfig,
  withDetails: boolean,
): Promise<BackendSnapshot> {
  if (!config.username.trim() || !config.password) {
    throw new ApiError(
      'The backend API username and password are empty',
      'config',
      0,
      'add them in Settings',
    );
  }

  const failures: string[] = [];
  for (const base of candidateBases(config)) {
    try {
      return await pull(base, config, withDetails);
    } catch (error) {
      if (
        error instanceof ApiError &&
        (error.kind === 'auth' || error.kind === 'forbidden' || error.kind === 'config')
      ) {
        throw error;
      }
      failures.push(`${baseLabel(base)}: ${error instanceof Error ? error.message : 'failed'}`);
    }
  }

  throw new ApiError(
    failures.length > 1
      ? `Could not reach the backend. ${failures.join(' · ')}`
      : failures[0] ?? 'Could not reach the backend',
    'network',
  );
}

export async function loadBackend(config: BackendConfig): Promise<BackendSnapshot> {
  if (!config.enabled) throw new ApiError('Live pull is switched off', 'config');
  return attempt(config, true);
}

export interface ConnectionReport {
  username: string;
  role: string;
  baseUrl: string;
  viaProxy: boolean;
  customerCount: number;
  latencyMs: number;
}

export async function testConnection(config: BackendConfig): Promise<ConnectionReport> {
  const snapshot = await attempt({ ...config, enabled: true }, false);
  return {
    username: snapshot.username,
    role: snapshot.role,
    baseUrl: snapshot.baseUrl,
    viaProxy: snapshot.viaProxy,
    customerCount: snapshot.customerCount,
    latencyMs: snapshot.latencyMs,
  };
}
