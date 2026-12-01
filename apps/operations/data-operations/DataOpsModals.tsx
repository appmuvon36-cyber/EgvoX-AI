'use client';
// Data Operations SOP guide. QA reason codes are read live from FastAPI (Phase 11 approved taxonomy), never hardcoded.
import React, { useEffect, useState } from 'react';
import { HelpCircle, ShieldCheck, X } from 'lucide-react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';

type ReasonCode = { code: string; layer: string; label_en: string; label_id: string; decisions: string[] };

export const OpsHelpSopModal: React.FC<{ open: boolean; onClose: () => void }> = ({ open, onClose }) => {
  const { locale } = useAppState();
  const isId = locale === 'id';
  const [codes, setCodes] = useState<ReasonCode[] | null>(null); const [error, setError] = useState('');
  useEffect(() => {
    if (!open || codes) return;
    let active = true;
    egvoxApi<{ items: ReasonCode[] }>('/qa/reason-codes').then((r) => { if (active) setCodes(r.items || []); }).catch((e) => { if (active) setError(e instanceof Error ? e.message : ''); });
    return () => { active = false; };
  }, [open, codes]);
  if (!open) return null;
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4">
      <div className="max-h-[90vh] w-full max-w-lg space-y-4 overflow-y-auto rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5 shadow-2xl sm:p-6">
        <div className="flex items-start justify-between">
          <div className="flex items-center gap-2"><HelpCircle className="h-5 w-5 text-[#027F86]" />
            <h3 className="text-base font-bold">{isId ? 'Panduan SOP & Pipeline Data Operations' : 'Data Operations SOP & Pipeline Guide'}</h3></div>
          <button type="button" onClick={onClose} aria-label={isId ? 'Tutup' : 'Close'} className="rounded-lg p-1.5 hover:bg-[var(--egvox-bg-subtle)]"><X className="h-4 w-4" /></button>
        </div>
        <div className="space-y-1.5 rounded-xl bg-[var(--egvox-bg-canvas)] p-3.5 text-xs">
          <p className="font-bold text-[#027F86]">{isId ? 'Alur produksi dataset end-to-end' : 'End-to-end dataset production workflow'}</p>
          <p className="leading-relaxed text-[var(--egvox-text-secondary)]">{isId
            ? 'Work Order (terotorisasi) → Upload (terbatas) → Karantina → Validasi teknis (SHA-256, pemindaian malware) → Review QA terhadap versi spesifikasi yang terikat → Anotasi (opsional) → Review anotasi → Packaging & Rights Manifest → Pengiriman ke pembeli.'
            : 'Work Order (authorized) → Upload (scoped) → Quarantine → Technical validation (SHA-256, malware scan) → QA review against the bound specification version → Annotation (optional) → Annotation review → Packaging & Rights Manifest → Buyer delivery.'}</p>
        </div>
        <div className="space-y-2 text-xs">
          <p className="font-bold">{isId ? 'Kode alasan QA wajib (rework/tolak):' : 'Mandatory QA reason codes (rework/reject):'}</p>
          {error && <p role="alert" className="text-red-700">{error}</p>}
          {codes === null && !error ? <div className="h-16 animate-pulse rounded-lg bg-[var(--egvox-bg-subtle)]" /> : <div className="grid gap-1.5">
            {(codes || []).map((rc) => <div key={rc.code} className="rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2 text-[11px]">
              <span className="font-mono">{rc.code}</span> · {isId ? rc.label_id : rc.label_en}</div>)}
            {codes && !codes.length && <p className="text-[var(--egvox-text-muted)]">{isId ? 'Belum ada kode alasan aktif.' : 'No active reason codes.'}</p>}</div>}
        </div>
        <div className="flex items-start gap-2 rounded-xl border border-[#16835D]/30 bg-[#16835D]/10 p-3 text-xs">
          <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-[#16835D]" />
          <span>{isId
            ? 'RBAC least-privilege aktif: akses media mentah memerlukan penugasan atau alasan tertulis, dan seluruhnya tercatat di log akses server.'
            : 'Least-privilege RBAC: raw media access requires an assignment or a written reason and is fully recorded in the server access log.'}</span>
        </div>
        <button type="button" onClick={onClose} className="w-full rounded-xl bg-[#027F86] py-2.5 text-xs font-semibold text-white">{isId ? 'Tutup panduan' : 'Close guide'}</button>
      </div>
    </div>
  );
};
