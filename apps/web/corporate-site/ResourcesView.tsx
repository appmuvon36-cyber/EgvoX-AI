'use client';

import React, { useEffect, useState } from 'react';
import Link from 'next/link';
import {
  BookOpen,
  FileText,
  HelpCircle,
  LifeBuoy,
  ShieldCheck,
  Workflow,
} from 'lucide-react';
import { useAppState } from '@/lib/hooks/useAppState';
import { egvoxPublicApi } from '@/lib/egvox-api';
import type { PublicContentDTO, PublicContentListDTO } from '@/packages/api-contracts';

export default function ResourcesPage() {
  const { locale } = useAppState();
  const [resources, setResources] = useState<PublicContentDTO[]>([]);
  useEffect(() => {
    let active = true;
    egvoxPublicApi<PublicContentListDTO>(`content?content_type=resource&locale=${locale}`)
      .then((result) => { if (active) setResources(result.items); })
      .catch(() => { if (active) setResources([]); });
    return () => { active = false; };
  }, [locale]);

  const tiles = [
    {
      icon: BookOpen,
      title: locale === 'id' ? 'Tentang Marketplace' : 'About Marketplace',
      desc:
        locale === 'id'
          ? 'Arsitektur dua katalog publik dan pemisahan jalur Vendor vs Enterprise.'
          : 'Dual public catalog architecture separating Vendor Marketplace and Enterprise Managed tracks.',
      href: '/marketplace',
    },
    {
      icon: Workflow,
      title: locale === 'id' ? 'Cara Kerja' : 'How It Works',
      desc:
        locale === 'id'
          ? 'Ringkasan alur target EgvoX; workflow produksi akan diluncurkan bertahap.'
          : 'Overview of EgvoX target workflows; production capabilities will roll out in phases.',
      href: '/#cara-kerja',
    },
    {
      icon: LifeBuoy,
      title: locale === 'id' ? 'Kemitraan Enterprise' : 'Enterprise Partnership',
      desc:
        locale === 'id'
          ? 'Hubungi tim EgvoX untuk menyampaikan kebutuhan data dan kerja sama.'
          : 'Contact EgvoX to discuss data requirements and partnership scope.',
      href: '/enterprise/partnership',
    },
    {
      icon: ShieldCheck,
      title: locale === 'id' ? 'Kebijakan (Privacy & Terms)' : 'Privacy & Terms Policy',
      desc:
        locale === 'id'
          ? 'Tata kelola Data Rights Manifest, consent peserta, dan perlindungan PII.'
          : 'Data Rights Manifest governance, participant consent records, and PII redaction.',
      href: '#privacy',
    },
    {
      icon: FileText,
      title: locale === 'id' ? 'Blog & Resource' : 'Guides & Resources',
      desc:
        locale === 'id'
          ? 'Praktik terbaik perekaman egocentric dan pelabelan temporal.'
          : 'Best practices for egocentric capture and temporal action annotation.',
      href: '#sop',
    },
    {
      icon: HelpCircle,
      title: 'FAQ',
      desc:
        locale === 'id'
          ? 'Informasi umum tentang platform, inquiry partnership, dan tata kelola hak data.'
          : 'General information about the platform, partnership inquiries and data rights governance.',
      href: '/#cara-kerja',
    },
  ];

  return (
    <div className="mx-auto max-w-6xl px-4 py-10 sm:px-6 lg:px-8 space-y-10">
      <div>
        <h1 className="text-2xl sm:text-3xl font-bold">
          {locale === 'id'
            ? 'Pusat Bantuan, Kebijakan & Resource EgvoX'
            : 'EgvoX Help Center, Policies & Resources'}
        </h1>
        <p className="mt-1.5 text-sm text-[var(--egvox-text-secondary)]">
          {locale === 'id'
            ? 'Informasi platform, prinsip hak data, dan jalur inquiry partnership untuk Kontributor, Vendor, dan Enterprise.'
            : 'Platform information, data-rights principles and the partnership inquiry route for Contributors, Vendors and Enterprise.'}
        </p>
      </div>

      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {tiles.map((t) => {
          const Icon = t.icon;
          return (
            <Link
              key={t.title}
              href={t.href}
              className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5 hover:border-[#027F86] transition-colors"
            >
              <Icon className="h-5 w-5 text-[#027F86] dark:text-[#04B8B4]" />
              <h2 className="mt-3 text-sm font-bold text-[var(--egvox-text-primary)]">
                {t.title}
              </h2>
              <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{t.desc}</p>
            </Link>
          );
        })}
      </div>

      <div id="rights" className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 space-y-3">
        <h2 id="privacy" className="text-lg font-bold">
          {locale === 'id'
            ? 'Hak Data, Persetujuan & Tata Kelola Media Privat'
            : 'Data Rights, Consent & Private Media Governance'}
        </h2>
        <p className="text-sm leading-relaxed text-[var(--egvox-text-secondary)]">
          {locale === 'id'
            ? 'Rancangan tata kelola EgvoX memisahkan kepemilikan hak cipta, izin pemrosesan, lisensi komersial, retensi, dan persetujuan peserta/pihak ketiga. Kontrol operasional akan diaktifkan bersama workflow project terkait.'
            : 'EgvoX governance is designed to separate copyright ownership, processing permission, commercial licenses, retention bounds and participant consent. Operational controls will be activated with the related project workflows.'}
        </p>
      </div>

      <div id="sop" className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 space-y-3">
        <h2 className="text-lg font-bold">
          {locale === 'id'
            ? 'Standar Capture & Checklist QA'
            : 'Capture Standards & QA Checklist'}
        </h2>
        <ul className="space-y-2 text-sm text-[var(--egvox-text-secondary)]">
          <li>
            •{' '}
            {locale === 'id'
              ? 'Saat project dibuka, ikuti resolusi dan frame rate yang tercantum pada spesifikasi resmi project tersebut.'
              : 'When a project is opened, follow the resolution and frame rate stated in its official project specification.'}
          </li>
          <li>
            •{' '}
            {locale === 'id'
              ? 'Hindari merekam wajah bystander, pelat nomor, atau dokumen rahasia tanpa izin tertulis.'
              : 'Avoid capturing bystander faces, license plates, or confidential documents without written consent.'}
          </li>
          <li>
            •{' '}
            {locale === 'id'
              ? 'Pengiriman media privat belum tersedia melalui website publik. Ikuti instruksi upload khusus project hanya setelah workflow tersebut diaktifkan.'
              : 'Private media submission is not available through the public website. Follow project-specific upload instructions only after that workflow is enabled.'}
          </li>
        </ul>
      </div>

      <section className="space-y-4">
        <div>
          <h2 className="text-lg font-bold">{locale === 'id' ? 'Artikel & Resource' : 'Articles & Resources'}</h2>
          <p className="text-sm text-[var(--egvox-text-secondary)]">{locale === 'id' ? 'Konten resmi yang diterbitkan melalui CMS EgvoX.' : 'Official content published through EgvoX CMS.'}</p>
        </div>
        {resources.length === 0 ? (
          <p className="rounded-xl border border-dashed border-[var(--egvox-border-default)] p-6 text-sm text-[var(--egvox-text-muted)]">{locale === 'id' ? 'Belum ada resource yang dipublikasikan.' : 'No published resources yet.'}</p>
        ) : (
          <div className="grid gap-4 md:grid-cols-2">
            {resources.map((item) => (
              <article key={item.id} className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5">
                {item.featured_image_url && <img src={item.featured_image_url} alt={item.title} loading="lazy" className="mb-4 max-h-48 w-full rounded-lg object-cover" />}
                <Link href={"/resources/" + encodeURIComponent(item.slug) + "?locale=" + locale} className="font-bold text-[var(--egvox-text-primary)] hover:text-[#027F86]">{item.title}</Link>
                {item.summary && <p className="mt-2 text-sm font-medium text-[var(--egvox-text-secondary)]">{item.summary}</p>}
                <p className="mt-3 whitespace-pre-wrap text-sm leading-relaxed text-[var(--egvox-text-secondary)]">{item.body.slice(0, 180)}{item.body.length > 180 ? "…" : ""}</p>
              </article>
            ))}
          </div>
        )}
      </section>
      <div className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6">
        <h2 className="text-lg font-bold">{locale === 'id' ? 'Butuh Kerja Sama Enterprise?' : 'Need an Enterprise Partnership?'}</h2>
        <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{locale === 'id' ? 'Sampaikan kebutuhan data Anda melalui formulir partnership. Permintaan akan tersimpan setelah backend mengonfirmasi penerimaan.' : 'Share your data requirements through the partnership form. Your inquiry is recorded only after the backend confirms receipt.'}</p>
        <Link href="/enterprise/partnership" className="mt-4 inline-flex rounded-lg bg-[#027F86] px-4 py-2 text-sm font-semibold text-white">{locale === 'id' ? 'Ajukan Partnership' : 'Submit Partnership Inquiry'}</Link>
      </div>
    </div>
  );
}
