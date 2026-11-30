import type { BackendConfig, PortalCustomer, PortalTxn } from '../types';

const TIMEOUT_MS = 6000;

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

export class ApiError extends Error {
  status: number;

  constructor(message: string, status = 0) {
    super(message);
    this.name = 'ApiError';
    this.status = status;
  }
}

function trimBaseUrl(baseUrl: string): string {
  return baseUrl.trim().replace(/\/+$/, '');
}

async function request<T>(url: string, init: RequestInit = {}): Promise<T> {
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), TIMEOUT_MS);
  try {
    const res = await fetch(url, { ...init, signal: controller.signal });
    if (!res.ok) {
      let message = `Request failed (${res.status})`;
      try {
        const body = (await res.json()) as { message?: string };
        if (body.message) message = body.message;
      } catch {
        // keep the status message
      }
      throw new ApiError(message, res.status);
    }
    if (res.status === 204) return undefined as T;
    return (await res.json()) as T;
  } catch (error) {
    if (error instanceof ApiError) throw error;
    if (error instanceof DOMException && error.name === 'AbortError') {
      throw new ApiError('Backend did not answer within 6 seconds');
    }
    throw new ApiError(
      `Cannot reach ${trimBaseUrl(url.split('/api/')[0] ?? url)} — is the Spring backend running?`,
    );
  } finally {
    window.clearTimeout(timer);
  }
}

export async function login(
  baseUrl: string,
  username: string,
  password: string,
): Promise<LoginResponse> {
  return request<LoginResponse>(`${trimBaseUrl(baseUrl)}/api/auth/login`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ username, password }),
  });
}

async function customersWithToken(baseUrl: string, token: string): Promise<BackendCustomerSummary[]> {
  return request<BackendCustomerSummary[]>(`${trimBaseUrl(baseUrl)}/api/customers?limit=50`, {
    headers: { Authorization: `Bearer ${token}` },
  });
}

async function customerDetail(
  baseUrl: string,
  token: string,
  id: number,
): Promise<BackendCustomerDetail> {
  return request<BackendCustomerDetail>(`${trimBaseUrl(baseUrl)}/api/customers/${id}`, {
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
  notice: string;
}

export async function loadBackend(config: BackendConfig): Promise<BackendSnapshot> {
  if (!config.baseUrl.trim()) throw new ApiError('Enter the backend URL first');
  const auth = await login(config.baseUrl, config.username, config.password);
  const summaries = await customersWithToken(config.baseUrl, auth.accessToken);

  const customers: PortalCustomer[] = [];
  for (const summary of summaries.slice(0, 20)) {
    let detail: BackendCustomerDetail | null = null;
    try {
      detail = await customerDetail(config.baseUrl, auth.accessToken, summary.id);
    } catch {
      // A single unreadable customer must not blank the whole console.
    }
    const wallet = detail?.wallet ?? null;
    customers.push({
      id: summary.id,
      name: summary.name,
      phone: summary.phone,
      status: summary.status,
      walletCode: wallet?.code ?? summary.walletCode,
      balancePaise: wallet?.balancePaise ?? summary.balancePaise ?? 0,
      walletStatus: wallet?.status ?? null,
      hasTag: summary.hasTag,
      hasQr: summary.hasQr,
      txns: (detail?.txns ?? []).map((txn) => toPortalTxn(txn, summary)),
    });
  }

  return {
    customers,
    username: auth.username,
    notice: `Live ledger from ${trimBaseUrl(config.baseUrl)} · ${customers.length} customers pulled`,
  };
}
