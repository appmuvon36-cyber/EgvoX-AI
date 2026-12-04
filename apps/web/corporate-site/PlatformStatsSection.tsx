'use client';
// Landing-page counters from the database (GET /public/platform-stats). Every signed-up account and organization is
// counted, including those still in validation (owner decision 2026-12-04). No number is invented: while loading a skeleton is shown,
// and if the API fails the section says so instead of showing figures. Cards whose count is 0 are hidden.
import React, { useEffect, useRef, useState } from 'react';
import { Building2, Clock3, FolderKanban, ScanEye, ShieldCheck, Store, Users, Video } from 'lucide-react';
import { egvoxPublicApi } from '@/lib/egvox-api';

type Stats = {
  freelancers: number; video_contributors: number; data_annotators: number; qa_specialists: number; freelancer_countries: number;
  vendors: number; enterprises: number; catalog_projects: number; official_projects: number; approved_video_hours: number;
};

export const PlatformStatsSection: React.FC<{ locale: 'id' | 'en' }> = ({ locale }) => {
  const id = locale === 'id';
  const [stats, setStats] = useState<Stats | null>(null);
  const [failed, setFailed] = useState(false);
  const loaded = useRef(false);
  useEffect(() => {
    let active = true;
    // Refresh while the page stays open and when the visitor returns to the tab; a failed refresh keeps the last figures.
    const load = () => egvoxPublicApi<Stats>('public/platform-stats')
      .then((s) => { if (active) { loaded.current = true; setStats(s); setFailed(false); } })
      .catch(() => { if (active && !loaded.current) setFailed(true); });
    const onVisible = () => { if (document.visibilityState === 'visible') void load(); };
    void load();
    const timer = window.setInterval(onVisible, 30000);
    document.addEventListener('visibilitychange', onVisible);
    return () => { active = false; window.clearInterval(timer); document.removeEventListener('visibilitychange', onVisible); };
  }, []);
  const n = (v: number, digits = 0) => new Intl.NumberFormat(id ? 'id-ID' : 'en-US', { maximumFractionDigits: digits }).format(v);

  const cards = stats ? [
    { icon: FolderKanban, raw: stats.catalog_projects + stats.official_projects, value: n(stats.catalog_projects + stats.official_projects), label: id ? 'Proyek' : 'Projects',
      hint: id ? `${n(stats.catalog_projects)} katalog · ${n(stats.official_projects)} Official EgvoX` : `${n(stats.catalog_projects)} catalog · ${n(stats.official_projects)} Official EgvoX` },
    { icon: Users, raw: stats.freelancers, value: n(stats.freelancers), label: id ? 'Freelancer terdaftar' : 'Registered freelancers',
      hint: id ? `dari ${n(stats.freelancer_countries)} negara` : `from ${n(stats.freelancer_countries)} countries` },
    { icon: Video, raw: stats.video_contributors, value: n(stats.video_contributors), label: id ? 'Kontributor video' : 'Video contributors', hint: id ? 'Perekaman egocentric' : 'Egocentric capture' },
    { icon: ScanEye, raw: stats.data_annotators, value: n(stats.data_annotators), label: 'Data Annotator', hint: id ? 'Anotasi data' : 'Data annotation' },
    { icon: ShieldCheck, raw: stats.qa_specialists, value: n(stats.qa_specialists), label: 'QA Specialist', hint: id ? 'Review kualitas independen' : 'Independent quality review' },
    { icon: Store, raw: stats.vendors, value: n(stats.vendors), label: id ? 'Vendor dataset' : 'Dataset vendors', hint: id ? 'Organisasi vendor terdaftar' : 'Registered vendor organizations' },
    { icon: Building2, raw: stats.enterprises, value: n(stats.enterprises), label: id ? 'Klien enterprise' : 'Enterprise clients', hint: id ? 'Organisasi enterprise terdaftar' : 'Registered enterprise organizations' },
    { icon: Clock3, raw: stats.approved_video_hours, value: n(stats.approved_video_hours, 1), label: id ? 'Jam video disetujui QA' : 'QA-approved video hours', hint: id ? 'Diterima QA independen' : 'Accepted by independent QA' },
  ].filter((c) => c.raw > 0) : [];

  // Owner decision (2026-12-04): a card with no registered records yet is hidden rather than shown as 0; it appears on
  // its own once real data exists. With nothing to show at all, the section is omitted.
  if (stats && cards.length === 0) return null;

  return (
    <section aria-labelledby="platform-stats-title" className="mx-auto max-w-7xl px-4 py-12 sm:px-6 lg:px-8">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <p className="text-sm font-semibold text-[#027F86] dark:text-[#04B8B4]">{id ? 'EgvoX dalam angka' : 'EgvoX in numbers'}</p>
          <h2 id="platform-stats-title" className="mt-1 text-2xl font-bold tracking-tight text-[var(--egvox-text-primary)] sm:text-3xl">
            {id ? 'Komunitas dan proyek yang sudah terdaftar' : 'Registered community and projects'}
          </h2>
        </div>
        <p className="max-w-md text-xs text-[var(--egvox-text-muted)]">
          {id ? 'Data langsung dari database EgvoX. Menghitung semua akun dan organisasi yang sudah mendaftar, termasuk yang masih dalam proses validasi.'
            : 'Live from the EgvoX database. Counts every account and organization that has signed up, including those still being validated.'}
        </p>
      </div>
      {failed ? (
        <p role="status" className="mt-6 rounded-2xl border border-dashed border-[var(--egvox-border-default)] p-6 text-center text-sm text-[var(--egvox-text-muted)]">
          {id ? 'Statistik platform belum dapat dimuat. Coba muat ulang halaman.' : 'Platform statistics could not be loaded. Please reload the page.'}
        </p>
      ) : (
        <div className={`mt-6 grid grid-cols-2 gap-3 sm:gap-4 ${cards.length % 3 === 0 && cards.length % 4 !== 0 ? 'lg:grid-cols-3' : 'lg:grid-cols-4'}`}>
          {stats ? cards.map(({ icon: Icon, value, label, hint }) => (
            <div key={label} className="min-w-0 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4 sm:p-5">
              <div className="flex items-start gap-2 text-[#027F86] dark:text-[#04B8B4]"><Icon className="h-5 w-5 shrink-0" aria-hidden="true" />
                <span className="min-w-0 break-words text-xs font-semibold leading-5 text-[var(--egvox-text-secondary)]">{label}</span></div>
              <p className="mt-3 text-2xl font-bold tabular-nums text-[var(--egvox-text-primary)] sm:text-3xl">{value}</p>
              <p className="mt-1 break-words text-[11px] leading-snug text-[var(--egvox-text-muted)]">{hint}</p>
            </div>
          )) : Array.from({ length: 8 }, (_, i) => (
            <div key={i} className="h-[118px] animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]" aria-hidden="true" />
          ))}
        </div>
      )}
    </section>
  );
};
