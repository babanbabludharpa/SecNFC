import { useState } from 'react';
import { ArrowRight, Lock, QrCode, ShieldCheck, Smartphone } from 'lucide-react';
import { BrandLogos } from '../components/BrandLogos';

interface LoginProps {
  onSignIn: (username: string, password: string) => void;
  error: string;
}

export function Login({ onSignIn, error }: LoginProps) {
  const [username, setUsername] = useState('superadmin');
  const [password, setPassword] = useState('superpassword123');
  const [show, setShow] = useState(false);

  return (
    <div className="login">
      <section className="login-story">
        <BrandLogos size={54} gap={14} />
        <div className="login-story-copy">
          <span className="eyebrow">Merchant operations console</span>
          <h1>
            POS enrollments
            <br />
            <span>&amp; management system</span>
          </h1>
          <p>
            Issue merchant terminals, verify their activation code, hold a security deposit and keep
            every counter tied to the right operator — with the wallet ledger pulled live from the
            payments backend.
          </p>
        </div>

        <ul className="login-points">
          <li>
            <span className="login-point-icon">
              <QrCode size={18} />
            </span>
            <div>
              <strong>Scan-to-enroll</strong>
              <span>Serial, IMEI and activation code captured in one pass.</span>
            </div>
          </li>
          <li>
            <span className="login-point-icon">
              <ShieldCheck size={18} />
            </span>
            <div>
              <strong>Lifecycle control</strong>
              <span>Revoke, report lost or stolen, reassign to another counter.</span>
            </div>
          </li>
          <li>
            <span className="login-point-icon">
              <Smartphone size={18} />
            </span>
            <div>
              <strong>Two terminals already live</strong>
              <span>POS-1001 for the admin, POS-1002 for the cashier.</span>
            </div>
          </li>
        </ul>

        <div className="login-story-foot">
          <span>Signed with merchant partner marks</span>
          <strong>Orange × Airtel Africa</strong>
        </div>
      </section>

      <section className="login-panel">
        <div className="login-card">
          <div className="login-card-head">
            <span className="login-badge">
              <Lock size={14} /> Super admin
            </span>
            <h2>Sign in to the portal</h2>
            <p>Only the platform super admin issues and manages POS terminals.</p>
          </div>

          <form
            className="login-form"
            onSubmit={(event) => {
              event.preventDefault();
              onSignIn(username, password);
            }}
          >
            <label className="field">
              <span className="field-label">Username</span>
              <input
                value={username}
                onChange={(event) => setUsername(event.target.value)}
                autoComplete="username"
                placeholder="superadmin"
              />
            </label>
            <label className="field">
              <span className="field-label">Password</span>
              <div className="input-with-action">
                <input
                  type={show ? 'text' : 'password'}
                  value={password}
                  onChange={(event) => setPassword(event.target.value)}
                  autoComplete="current-password"
                  placeholder="••••••••••••"
                />
                <button type="button" className="link-btn" onClick={() => setShow((v) => !v)}>
                  {show ? 'Hide' : 'Show'}
                </button>
              </div>
            </label>

            {error && <div className="alert danger">{error}</div>}

            <button className="btn primary block" type="submit">
              Sign in <ArrowRight size={17} />
            </button>
          </form>

          <div className="login-demo">
            <strong>Demo credentials</strong>
            <span>
              <code>superadmin</code> / <code>superpassword123</code>
            </span>
            <p>
              Device, deposit and RBAC data is demo state kept in this browser. Customers,
              transactions and balances are pulled from the Spring backend when it is reachable.
            </p>
          </div>
        </div>

        <p className="login-foot">POS Enrollments &amp; Management System · demo build</p>
      </section>
    </div>
  );
}
