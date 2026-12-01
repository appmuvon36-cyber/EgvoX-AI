'use client';
// Break-glass access is granted per private media version through the audited FastAPI media module (Phase 09): a
// recent-MFA super admin records a reason, the grant expires and every download is written to the server access log.
// This dialog only explains that path; it never simulates a grant or writes client-side audit entries.
import React from 'react';
import { ShieldAlert, X } from 'lucide-react';
import { useAppState } from '@/lib/hooks/useAppState';

export const BreakGlassAccessModal: React.FC<{ open: boolean; onClose: () => void; onOpenMedia?: () => void }> = ({ open, onClose, onOpenMedia }) => {
  const { locale } = useAppState();
  const isId = locale === 'id';
  if (!open) return null;
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4">
      <div className="w-full max-w-md space-y-4 rounded-2xl border border-[#C43D3D]/40 bg-[var(--egvox-bg-surface)] p-5 shadow-2xl sm:p-6">
        <div className="flex items-start justify-between">
          <div className="flex items-center gap-2">
            <ShieldAlert className="h-5 w-5 text-[#C43D3D]" />
            <h3 className="text-base font-bold">{isId ? 'Akses Darurat (Break-Glass)' : 'Emergency Break-Glass Access'}</h3>
          </div>
          <button type="button" onClick={onClose} aria-label={isId ? 'Tutup' : 'Close'} className="rounded-lg p-1.5 hover:bg-[var(--egvox-bg-subtle)]"><X className="h-4 w-4" /></button>
        </div>
        <p className="rounded-xl bg-[#C43D3D]/10 p-3 text-xs font-medium text-[#C43D3D]">
          {isId
            ? 'Akses break-glass diberikan per versi media privat melalui modul Media & QA: memerlukan MFA terbaru dan alasan tertulis, berlaku terbatas waktu, dan setiap unduhan tercatat di log akses server.'
            : 'Break-glass access is granted per private media version in the Media & QA module: it requires recent MFA and a written reason, expires, and every download is recorded in the server access log.'}
        </p>
        <p className="text-xs text-[var(--egvox-text-secondary)]">
          {isId
            ? 'Override ledger/payout tidak tersedia sebagai akses darurat; koreksi keuangan memakai entri kompensasi melalui modul Finance.'
            : 'Ledger/payout overrides are not available as emergency access; financial corrections use compensating entries through the Finance module.'}
        </p>
        <div className="grid grid-cols-2 gap-2">
          <button type="button" onClick={onClose} className="rounded-xl border border-[var(--egvox-border-default)] py-2.5 text-xs font-semibold">{isId ? 'Tutup' : 'Close'}</button>
          <button type="button" onClick={() => { onClose(); onOpenMedia?.(); }} className="rounded-xl bg-[#C43D3D] py-2.5 text-xs font-semibold text-white">{isId ? 'Buka Media & QA' : 'Open Media & QA'}</button>
        </div>
      </div>
    </div>
  );
};
