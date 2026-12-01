import { useState } from 'react';
import {
  ArrowLeft,
  ArrowRight,
  Banknote,
  Building2,
  Check,
  CheckCircle2,
  Copy,
  KeyRound,
  QrCode,
  RefreshCw,
  ScanLine,
  Smartphone,
  UserRound,
} from 'lucide-react';
import { Card, DataRow, Field, Pill } from '../components/ui';
import { issueLoginPassword, loginUsernameFor, nextDeviceId } from '../data/seed';
import { dateTime, inr } from '../lib/format';
import type { NewDeviceDraft, PosDevice, Session } from '../types';

interface EnrollProps {
  devices: PosDevice[];
  session: Session;
  onEnroll: (draft: NewDeviceDraft) => PosDevice;
  onNavigate: (page: 'devices' | 'overview') => void;
  onNotify: (message: string) => void;
}

const MODELS = ['Wepsol HOOKS 2.0', 'Android Device'];
const STEPS = ['Device details', 'Activation code', 'Assignment & deposit', 'Review'];

interface FormState {
  serial: string;
  model: string;
  imei: string;
  firmware: string;
  branch: string;
  operator: 'admin' | 'cashier';
  deposit: string;
  depositMethod: string;
  activationCode: string;
  loginUsername: string;
  loginPassword: string;
  notes: string;
}

function randomCode(): string {
  const block = () =>
    Array.from({ length: 4 }, () => 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[Math.floor(Math.random() * 32)]).join('');
  return `NW-${block()}-${block()}`;
}

export function Enroll({ devices, session, onEnroll, onNavigate, onNotify }: EnrollProps) {
  const [step, setStep] = useState(0);
  const [form, setForm] = useState<FormState>({
    serial: '',
    model: MODELS[0],
    imei: '',
    firmware: '2.4.1',
    branch: 'Main Counter',
    operator: 'cashier',
    deposit: '3000',
    depositMethod: 'UPI',
    activationCode: '',
    loginUsername: '',
    loginPassword: '',
    notes: '',
  });
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [confirmed, setConfirmed] = useState(false);
  const [created, setCreated] = useState<PosDevice | null>(null);
  const [copied, setCopied] = useState(false);
  const [loginCopied, setLoginCopied] = useState(false);

  const set = <K extends keyof FormState>(key: K, value: FormState[K]) => {
    setForm((prev) => ({ ...prev, [key]: value }));
    setErrors((prev) => ({ ...prev, [key]: '' }));
  };

  /**
   * Issue the one-time activation code together with the customer login, so
   * the operator can hand both over in one go the moment the code is on the
   * device. Nothing is typed by hand and nothing here authenticates anyone.
   */
  const issueCode = () => {
    const id = nextDeviceId(devices);
    setForm((prev) => ({
      ...prev,
      activationCode: randomCode(),
      loginUsername: loginUsernameFor(id),
      loginPassword: issueLoginPassword(),
    }));
    setErrors((prev) => ({ ...prev, activationCode: '' }));
    setCopied(false);
    setLoginCopied(false);
  };

  const validate = (current: number): boolean => {
    const next: Record<string, string> = {};
    if (current === 0) {
      if (form.serial.trim().length < 6) next.serial = 'Scan or type the serial printed on the device.';
      if (!/^\d{15}$/.test(form.imei.trim())) next.imei = 'IMEI must be exactly 15 digits.';
      if (!form.firmware.trim()) next.firmware = 'Record the firmware build.';
    }
    if (current === 1) {
      if (form.activationCode.trim().length < 8) next.activationCode = 'Generate the activation code to continue.';
    }
    if (current === 2) {
      if (!form.branch.trim()) next.branch = 'Pick the counter this terminal will sit on.';
      const deposit = Number(form.deposit);
      if (!Number.isFinite(deposit) || deposit < 0) next.deposit = 'Enter the deposit amount in rupees.';
    }
    setErrors(next);
    return Object.keys(next).length === 0;
  };

  const advance = () => {
    if (!validate(step)) return;
    // Entering the activation step issues the code and the login for it.
    if (step === 0) issueCode();
    setStep((prev) => Math.min(prev + 1, STEPS.length - 1));
  };

  const submit = () => {
    if (!confirmed) {
      setErrors({ confirmed: 'Confirm the deposit and the sealed device before activation.' });
      return;
    }
    const device = onEnroll({
      serial: form.serial.trim(),
      model: form.model,
      imei: form.imei.trim(),
      firmware: form.firmware.trim(),
      branch: form.branch.trim(),
      operator: form.operator,
      operatorRole: form.operator === 'admin' ? 'ADMIN' : 'CASHIER',
      depositPaise: Math.round(Number(form.deposit) * 100),
      depositMethod: form.depositMethod,
      activationCode: form.activationCode.trim(),
      enrollmentMethod: 'Generated code',
      notes: form.notes.trim(),
      loginUsername: form.loginUsername,
      loginPassword: form.loginPassword,
    });
    setCreated(device);
    onNotify(`${device.id} enrolled and live`);
  };

  const reset = () => {
    setCreated(null);
    setStep(0);
    setConfirmed(false);
    setCopied(false);
    setLoginCopied(false);
    setForm({
      serial: '',
      model: MODELS[0],
      imei: '',
      firmware: '2.4.1',
      branch: 'Main Counter',
      operator: 'cashier',
      deposit: '3000',
      depositMethod: 'UPI',
      activationCode: '',
      loginUsername: '',
      loginPassword: '',
      notes: '',
    });
  };

  if (created) {
    return (
      <div className="page">
        <div className="success-panel">
          <span className="success-icon">
            <CheckCircle2 size={30} />
          </span>
          <span className="eyebrow">Enrollment complete</span>
          <h2>
            {created.id} is live on {created.branch}
          </h2>
          <p>Deposit recorded and the terminal is on the fleet.</p>

          <div className="activation-code">
            <div>
              <span>Activation code</span>
              <strong className="mono">{form.activationCode}</strong>
            </div>
            <button
              className="btn ghost sm"
              onClick={() => {
                void navigator.clipboard?.writeText(form.activationCode);
                setCopied(true);
              }}
            >
              {copied ? <Check size={15} /> : <Copy size={15} />} {copied ? 'Copied' : 'Copy'}
            </button>
          </div>

          <div className="handover-card">
            <div className="handover-head">
              <KeyRound size={15} />
              <strong>Customer login</strong>
              <span>Hand over and ask the customer to store it.</span>
            </div>
            <div className="handover-grid">
              <div>
                <span>Username</span>
                <strong className="mono">{created.loginUsername}</strong>
              </div>
              <div>
                <span>Password</span>
                <strong className="mono">{created.loginPassword}</strong>
              </div>
            </div>
            <button
              className="btn ghost sm"
              onClick={() => {
                void navigator.clipboard?.writeText(
                  `Username: ${created.loginUsername}\nPassword: ${created.loginPassword}`,
                );
                setLoginCopied(true);
              }}
            >
              {loginCopied ? <Check size={15} /> : <Copy size={15} />}{' '}
              {loginCopied ? 'Copied' : 'Copy login'}
            </button>
          </div>

          <div className="success-grid">
            <DataRow label="Device" value={created.id} />
            <DataRow label="Serial" value={<span className="mono">{created.serial}</span>} />
            <DataRow label="Operator" value={`${created.operator} · ${created.operatorRole}`} />
            <DataRow label="Deposit" value={inr(created.depositPaise)} />
            <DataRow label="Enrolled by" value={created.enrolledBy} />
            <DataRow label="Activated" value={dateTime(created.enrolledAt)} />
          </div>

          <div className="success-actions">
            <button className="btn secondary" onClick={reset}>
              <ScanLine size={16} /> Enroll another
            </button>
            <button className="btn primary" onClick={() => onNavigate('devices')}>
              <Smartphone size={16} /> Open fleet
            </button>
          </div>
        </div>
      </div>
    );
  }

  return (
    <div className="page">
      <div className="page-head">
        <div>
          <h2>Enroll a new terminal</h2>
          <p>Codes and logins are issued here, not typed.</p>
        </div>
        <Pill tone="brand">Step {step + 1} of {STEPS.length}</Pill>
      </div>

      <div className="enroll-layout">
        <div className="enroll-main">
          <ol className="stepper">
            {STEPS.map((label, index) => (
              <li
                key={label}
                className={index === step ? 'current' : index < step ? 'done' : ''}
                onClick={() => {
                  if (index < step) setStep(index);
                }}
              >
                <span>{index < step ? <Check size={14} /> : index + 1}</span>
                <em>{label}</em>
              </li>
            ))}
          </ol>

          <Card>
            {step === 0 && (
              <div className="form-grid">
                <div className="form-row">
                  <Field label="Serial number" error={errors.serial} hint="Printed under the battery cover.">
                    <input
                      value={form.serial}
                      onChange={(event) => set('serial', event.target.value)}
                      placeholder="SLX-9F2A-1003"
                    />
                  </Field>
                  <Field label="Device model">
                    <select value={form.model} onChange={(event) => set('model', event.target.value)}>
                      {MODELS.map((model) => (
                        <option key={model} value={model}>
                          {model}
                        </option>
                      ))}
                    </select>
                  </Field>
                </div>
                <div className="form-row">
                  <Field label="IMEI" error={errors.imei} hint="15 digits, from the device settings.">
                    <input
                      value={form.imei}
                      onChange={(event) => set('imei', event.target.value.replace(/\D/g, '').slice(0, 15))}
                      placeholder="356938035643825"
                      inputMode="numeric"
                    />
                  </Field>
                  <Field label="Firmware build" error={errors.firmware}>
                    <input value={form.firmware} onChange={(event) => set('firmware', event.target.value)} />
                  </Field>
                </div>
              </div>
            )}

            {step === 1 && (
              <div className="scan-step">
                <div className={`scan-frame ${form.activationCode ? 'done' : ''}`}>
                  <span className="scan-corner tl" />
                  <span className="scan-corner tr" />
                  <span className="scan-corner bl" />
                  <span className="scan-corner br" />
                  <div className="scan-body">
                    {form.activationCode ? (
                      <>
                        <CheckCircle2 size={30} />
                        <span>One-time activation code issued</span>
                      </>
                    ) : (
                      <>
                        <QrCode size={34} />
                        <span>Generate the code this terminal will boot with</span>
                      </>
                    )}
                  </div>
                </div>

                {errors.activationCode && <div className="field-error">{errors.activationCode}</div>}

                <div className="activation-code">
                  <div>
                    <span>Activation code</span>
                    <strong className="mono">{form.activationCode || '—'}</strong>
                  </div>
                  <button
                    className="btn ghost sm"
                    disabled={!form.activationCode}
                    onClick={() => {
                      void navigator.clipboard?.writeText(form.activationCode);
                      setCopied(true);
                    }}
                  >
                    {copied ? <Check size={15} /> : <Copy size={15} />} {copied ? 'Copied' : 'Copy'}
                  </button>
                </div>

                <div className="handover-card">
                  <div className="handover-head">
                    <KeyRound size={15} />
                    <strong>Customer login</strong>
                    <span>Issued with the code — hand both over together.</span>
                  </div>
                  <div className="handover-grid">
                    <div>
                      <span>Username</span>
                      <strong className="mono">{form.loginUsername || '—'}</strong>
                    </div>
                    <div>
                      <span>Password</span>
                      <strong className="mono">{form.loginPassword || '—'}</strong>
                    </div>
                  </div>
                  <button
                    className="btn ghost sm"
                    disabled={!form.loginPassword}
                    onClick={() => {
                      void navigator.clipboard?.writeText(
                        `Activation code: ${form.activationCode}\nUsername: ${form.loginUsername}\nPassword: ${form.loginPassword}`,
                      );
                      setLoginCopied(true);
                    }}
                  >
                    {loginCopied ? <Check size={15} /> : <Copy size={15} />}{' '}
                    {loginCopied ? 'Copied' : 'Copy code and login'}
                  </button>
                </div>

                <div className="hint-strip quiet">
                  <RefreshCw size={15} /> Single use, bound to this IMEI, expires in 24 hours
                </div>

                <button className="btn secondary block" onClick={issueCode}>
                  <RefreshCw size={15} /> Regenerate code and login
                </button>
              </div>
            )}

            {step === 2 && (
              <div className="form-grid">
                <div className="form-row">
                  <Field label="Operator" hint="Decides the mobile app scope on this terminal.">
                    <select
                      value={form.operator}
                      onChange={(event) => set('operator', event.target.value as 'admin' | 'cashier')}
                    >
                      <option value="admin">admin — merchant admin</option>
                      <option value="cashier">cashier — counter operator</option>
                    </select>
                  </Field>
                  <Field label="Branch / counter" error={errors.branch}>
                    <input value={form.branch} onChange={(event) => set('branch', event.target.value)} />
                  </Field>
                </div>
                <div className="form-row">
                  <Field
                    label="Security deposit (₹)"
                    error={errors.deposit}
                    hint="No money moves in this demo."
                  >
                    <input
                      value={form.deposit}
                      onChange={(event) => set('deposit', event.target.value.replace(/[^\d.]/g, ''))}
                      inputMode="decimal"
                    />
                  </Field>
                  <Field label="Deposit method">
                    <select
                      value={form.depositMethod}
                      onChange={(event) => set('depositMethod', event.target.value)}
                    >
                      <option value="UPI">UPI</option>
                      <option value="Cash">Cash</option>
                      <option value="Bank transfer">Bank transfer</option>
                    </select>
                  </Field>
                </div>
                <Field label="Notes (optional)">
                  <textarea
                    rows={3}
                    value={form.notes}
                    onChange={(event) => set('notes', event.target.value)}
                    placeholder="Delivered by the regional ops team, sealed box."
                  />
                </Field>
                <div className="deposit-preview">
                  <Banknote size={18} />
                  <div>
                    <span>Deposit to collect</span>
                    <strong>{inr(Math.round((Number(form.deposit) || 0) * 100))}</strong>
                  </div>
                  <Pill tone="info">{form.depositMethod}</Pill>
                </div>
              </div>
            )}

            {step === 3 && (
              <div className="review-step">
                <div className="review-grid">
                  <div>
                    <h4>Device</h4>
                    <DataRow label="Model" value={form.model} />
                    <DataRow label="Serial" value={<span className="mono">{form.serial || '—'}</span>} />
                    <DataRow label="IMEI" value={<span className="mono">{form.imei || '—'}</span>} />
                    <DataRow label="Firmware" value={form.firmware} />
                  </div>
                  <div>
                    <h4>Activation</h4>
                    <DataRow label="Code" value={<span className="mono">{form.activationCode || '—'}</span>} />
                    <DataRow label="Customer login" value={<span className="mono">{form.loginUsername || '—'}</span>} />
                    <DataRow label="Secure element" value="Keyed on activation" />
                  </div>
                  <div>
                    <h4>Assignment</h4>
                    <DataRow label="Operator" value={`${form.operator} · ${form.operator.toUpperCase()}`} />
                    <DataRow label="Branch" value={form.branch} />
                    <DataRow label="Deposit" value={inr(Math.round((Number(form.deposit) || 0) * 100))} />
                    <DataRow label="Method" value={form.depositMethod} />
                  </div>
                </div>
                {form.notes && (
                  <div className="note-box">
                    <strong>Notes</strong>
                    <p>{form.notes}</p>
                  </div>
                )}
                <label className="check-row">
                  <input
                    type="checkbox"
                    checked={confirmed}
                    onChange={(event) => {
                      setConfirmed(event.target.checked);
                      setErrors({});
                    }}
                  />
                  <span>
                    I collected the deposit and the device is sealed and assigned to{' '}
                    <strong>{form.operator}</strong> at <strong>{form.branch}</strong>.
                  </span>
                </label>
                {errors.confirmed && <div className="field-error">{errors.confirmed}</div>}
              </div>
            )}

            <div className="wizard-foot">
              <button className="btn ghost" onClick={() => setStep((prev) => Math.max(0, prev - 1))} disabled={step === 0}>
                <ArrowLeft size={16} /> Back
              </button>
              {step < STEPS.length - 1 ? (
                <button className="btn primary" onClick={advance}>
                  Continue <ArrowRight size={16} />
                </button>
              ) : (
                <button className="btn primary" onClick={submit}>
                  <CheckCircle2 size={16} /> Activate terminal
                </button>
              )}
            </div>
          </Card>
        </div>

        <aside className="enroll-aside">
          <Card title="What the portal collects" subtitle="Four records per terminal">
            <ul className="collect-list">
              <li>
                <Smartphone size={16} /> Serial, model, IMEI, firmware
              </li>
              <li>
                <KeyRound size={16} /> Activation code and customer login, issued once
              </li>
              <li>
                <UserRound size={16} /> Operator and counter assignment
              </li>
              <li>
                <Banknote size={16} /> Security deposit and its method
              </li>
            </ul>
          </Card>

          <Card title="Fleet right now" subtitle={`${devices.length} terminals issued`}>
            <div className="mini-list">
              {devices.slice(0, 4).map((device) => (
                <div className="mini-row" key={device.id}>
                  <span className={`status-dot ${device.status === 'ACTIVE' ? 'ok' : 'warn'}`} />
                  <div>
                    <strong>{device.id}</strong>
                    <span>
                      {device.operator} · {device.branch}
                    </span>
                  </div>
                </div>
              ))}
            </div>
            <div className="hint-strip quiet">
              <Building2 size={15} /> Issued by {session.name}
            </div>
          </Card>
        </aside>
      </div>
    </div>
  );
}
