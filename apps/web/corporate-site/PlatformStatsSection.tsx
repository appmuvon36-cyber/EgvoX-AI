'use client';
// Landing-page counters from the database (GET /public/platform-stats). Registered records only: accounts or
// organizations still waiting for validation are not counted. No number is invented: while loading a skeleton is shown,
// and if the API fails the section says so instead of showing figures.
import React, { useEffect, useState } from 'react';
import { BadgeCheck, Building2, Clock3, FolderKanban, ScanEye, ShieldCheck, Users, Video } from 'lucide-react';
import { egvoxPublicApi } from '@/lib/egvox-api';

type Stats = {
  freelancers: number; video_contributors: number; data_annotators: number; qa_specialists: number; freelancer_countries: number;
  vendors: number; enterprises: number; catalog_projects: number; official_projects: number; approved_video_hours: number;
};

export const PlatformStatsSection: React.FC<{ locale: 'id' | 'en' }> = ({ locale }) => {
  const id = locale === 'id';
  const [stats, setStats] = useState<Stats | null>(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    let active = true;
    egvoxPublicApi<Stats>('public/platform-stats')
      .then((s) => { if (active) { setStats(s); setFailed(false); } })
      .catch(() => { if (active) setFailed(true); });
    return () => { active = false; };
  }, []);
  const n = (v: number, digits = 0) => new Intl.NumberFormat(id ? 'id-ID' : 'en-US', { maximumFractionDigits: digits }).format(v);

  const cards = stats ? [
    { icon: FolderKanban, value: n(stats.catalog_projects + stats.official_projects), label: id ? 'Proyek' : 'Projects',
      hint: id ? `${n(stats.catalog_projects)} katalog · ${n(stats.official_projects)} Official EgvoX` : `${n(stats.catalog_projects)} catalog · ${n(stats.official_projects)} Official EgvoX` },
    { icon: Users, value: n(stats.freelancers), label: id ? 'Freelancer terdaftar' : 'Registered freelancers',
      hint: id ? `dari ${n(stats.freelancer_countries)} negara` : `from ${n(stats.freelancer_countries)} countries` },
    { icon: Video, value: n(stats.video_contributors), label: id ? 'Kontributor video' : 'Video contributors', hint: id ? 'Perekaman egocentric' : 'Egocentric capture' },
    { icon: ScanEye, value: n(stats.data_annotators), label: 'Data Annotator', hint: id ? 'Anotasi data' : 'Data annotation' },
    { icon: ShieldCheck, value: n(stats.qa_specialists), label: 'QA Specialist', hint: id ? 'Review kualitas independen' : 'Independent quality review' },
    { icon: BadgeCheck, value: n(stats.vendors), label: id ? 'Vendor dataset terverifikasi' : 'Verified dataset vendors', hint: id ? 'Lolos verifikasi bisnis' : 'Business verification approved' },
    { icon: Building2, value: n(stats.enterprises), label: id ? 'Klien enterprise terverifikasi' : 'Verified enterprise clients', hint: id ? 'Lolos verifikasi bisnis' : 'Business verification approved' },
    { icon: Clock3, value: n(stats.approved_video_hours, 1), label: id ? 'Jam video disetujui QA' : 'QA-approved video hours', hint: id ? 'Diterima QA independen' : 'Accepted by independent QA' },
  ] : [];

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
          {id ? 'Data langsung dari database EgvoX. Hanya akun dan organisasi yang sudah terdaftar atau terverifikasi; yang masih menunggu validasi tidak dihitung.'
            : 'Live from the EgvoX database. Only registered or verified accounts and organizations are counted; anything awaiting validation is excluded.'}
        </p>
      </div>
      {failed ? (
        <p role="status" className="mt-6 rounded-2xl border border-dashed border-[var(--egvox-border-default)] p-6 text-center text-sm text-[var(--egvox-text-muted)]">
          {id ? 'Statistik platform belum dapat dimuat. Coba muat ulang halaman.' : 'Platform statistics could not be loaded. Please reload the page.'}
        </p>
      ) : (
        <div className="mt-6 grid grid-cols-2 gap-3 sm:gap-4 lg:grid-cols-4">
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
