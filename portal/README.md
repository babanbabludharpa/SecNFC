# POS Enrollments & Management System — portal

React + TypeScript console for issuing merchant POS terminals and watching the
wallet ledger that the Spring backend serves.

## Run it

```bash
npm install
npm run dev
```

Open http://localhost:3000 and sign in with `superadmin` / `superpassword123`.

## Backend connection

The portal talks to the Spring backend at `/api/...` **on its own origin**. The
Vite dev/preview server proxies `/api` (and `/actuator`) to the backend, so the
browser never makes a cross-origin or mixed-content call.

Default target: `http://localhost:8080`. Override it without editing anything:

```bash
BACKEND_URL=http://192.168.1.20:8080 npm run dev
```

The portal uses these backend endpoints:

| Endpoint | Used for |
| --- | --- |
| `POST /api/auth/login` | Merchant token (`admin` / `Admin@123` by default) |
| `GET /api/customers?limit=50` | Customer rows, wallet code, balance, tag/QR flags |
| `GET /api/customers/{id}` | Last 10 ledger movements per customer |

Customers, balances and transactions on the Customers and Transactions pages
are these live responses — nothing is mocked there. Only the POS fleet, deposits
and RBAC demo data live in the browser's `localStorage`.

### Settings

* **Backend URL** — leave **empty** to use the portal's `/api` proxy
  (recommended). Fill it in only when the browser can reach the backend
  directly, e.g. `http://localhost:8080`; the backend's CORS config already
  allows any origin.
* **Test connection** — signs in, reads the customer list and reports the
  resolved URL, the account role, customer count and latency, or the exact
  failure (wrong credentials, unreachable host, 404 path, blocked HTTPS→HTTP).
* **Pull live data** — switch off to explore the seeded demo customers.

If the portal is opened over HTTPS, a plain `http://` backend URL is blocked by
the browser; keep the URL empty and let the proxy do the work.

## Build

```bash
npm run build     # tsc --noEmit + vite build
npm run preview   # serves dist/ with the same /api proxy on port 3000
```
