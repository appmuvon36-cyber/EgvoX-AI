import { Locale } from '@/packages/shared-types';

export interface EgvoXDictionary {
  nav: {
    platform: string;
    howItWorks: string;
    marketplace: string;
    forContributors: string;
    forVendors: string;
    enterprise: string;
    resources: string;
    signIn: string;
    joinEgvox: string;
    openWorkspace: string;
    projects: string;
    services: string;
    explore: string;
    corporateSite: string;
    notifications: string;
    wallet: string;
  };
  landing: {
    kicker: string;
    heroTitle: string;
    heroHighlight: string;
    heroSubtitle: string;
    ctaExploreMarketplace: string;
    ctaStartNow: string;
    ctaBecomeContributor: string;
    ctaBecomeVendor: string;
    ctaEnterpriseQuote: string;
    whatIsTitle: string;
    whatIsSubtitle: string;
    benefitsTitle: string;
    howItWorksTitle: string;
    howItWorksSubtitle: string;
    systemTitle: string;
    catalogPreviewTitle: string;
    catalogPreviewSubtitle: string;
    moreProjects: string;
    moreFreelancers: string;
    annotationShowcaseTitle: string;
    annotationShowcaseSubtitle: string;
    supportedAnnotationTitle: string;
    ecosystemTitle: string;
    industriesTitle: string;
    privacyCaptureTitle: string;
    privacyCaptureSubtitle: string;
    trustTitle: string;
    enterpriseFormTitle: string;
    enterpriseFormSubtitle: string;
    faqTitle: string;
  };
  marketplace: {
    kicker: string;
    heroTitle: string;
    heroSubtitle: string;
    searchPlaceholder: string;
    searchButton: string;
    projectCatalogTitle: string;
    projectCatalogDesc: string;
    serviceCatalogTitle: string;
    serviceCatalogDesc: string;
    browseCategories: string;
    allCategories: string;
    featuredProjects: string;
    featuredFreelancers: string;
    viewAll: string;
    applyProposal: string;
    requestOrder: string;
    askVendor: string;
    filters: string;
    resetFilters: string;
    applyFilters: string;
  };
}

export const dictionaries: Record<Locale, EgvoXDictionary> = {
  id: {
    nav: {
      platform: 'Platform',
      howItWorks: 'Cara Kerja',
      marketplace: 'Marketplace',
      forContributors: 'Kontributor',
      forVendors: 'Vendor',
      enterprise: 'Enterprise',
      resources: 'Bantuan',
      signIn: 'Masuk',
      joinEgvox: 'Daftar',
      openWorkspace: 'Workspace',
      projects: 'Katalog Project',
      services: 'Katalog Freelancer',
      explore: 'Beranda',
      corporateSite: 'Halaman Corporate',
      notifications: 'Notifikasi',
      wallet: 'Dompet Rekruter',
    },
    landing: {
      kicker: 'Video Egocentric · Data Annotation · Operasi Dataset Terkelola',
      heroTitle: 'Data Video Egocentric dan Data Annotation Berstandar Produksi untuk',
      heroHighlight: 'Tim AI & Robotika',
      heroSubtitle:
        'EgvoX merekrut dan mengelola talenta freelance terverifikasi — Contributor video egocentric, Data Annotator, dan QA Specialist independen — untuk menghasilkan dataset pelatihan yang terjamin kualitasnya dan jelas hak penggunaannya, dari brief perekaman hingga dataset diterima.',
      ctaExploreMarketplace: 'Jelajahi Marketplace',
      ctaStartNow: 'Mulai Sekarang',
      ctaBecomeContributor: 'Gabung sebagai Freelancer',
      ctaBecomeVendor: 'Daftar Data Provider',
      ctaEnterpriseQuote: 'Ajukan Kemitraan Enterprise',
      whatIsTitle: 'Apa itu EgvoX?',
      whatIsSubtitle:
        'Platform marketplace rekrutmen talenta data dan operasi produksi terkelola untuk perekaman video sudut pandang pertama (egocentric), Data Annotation terstandar, QA independen, dan pengiriman dataset siap pakai.',
      benefitsTitle: 'Model Nilai & Rencana Kemampuan',
      howItWorksTitle: 'Rancangan Alur Kerja EgvoX',
      howItWorksSubtitle:
        'Alur target yang dirancang untuk diluncurkan bertahap. Katalog publik dan workflow produksi belum tersedia sebagai layanan aktif.',
      systemTitle: 'Enam Domain Sistem EgvoX · Peluncuran Bertahap',
      catalogPreviewTitle: 'Katalog Marketplace EgvoX',
      catalogPreviewSubtitle:
        'Listing project dan profil talenta hanya akan ditampilkan setelah tersedia dan disetujui untuk publikasi. Saat ini belum ada listing publik.',
      moreProjects: 'Lihat Semua Proyek',
      moreFreelancers: 'Lihat Semua Freelancer',
      annotationShowcaseTitle: 'Ilustrasi Anotasi per Kategori Platform',
      annotationShowcaseSubtitle:
        'Berbagai standar perekaman egocentric dan jenis Data Annotation untuk membangun dataset berkualitas di tiap industri.',
      supportedAnnotationTitle: 'Ilustrasi Kategori Anotasi',
      ecosystemTitle: 'Ekosistem EgvoX',
      industriesTitle: 'Solusi untuk Berbagai Industri',
      privacyCaptureTitle: 'Standar Perekaman Video & Perlindungan Data Pribadi',
      privacyCaptureSubtitle:
        'Rancangan tata kelola EgvoX menempatkan privasi, persetujuan, sanitasi media, dan verifikasi kualitas sebagai kontrol yang harus tersedia sebelum workflow produksi diaktifkan.',
      trustTitle: 'Prinsip Kepercayaan, Hak Data & Kualitas',
      enterpriseFormTitle: 'Permintaan Kemitraan Enterprise',
      enterpriseFormSubtitle:
        'Formulir ini mencatat inquiry awal untuk ditinjau tim Partnership. Pengiriman bukan kontrak, penawaran harga, atau order otomatis.',
      faqTitle: 'Pertanyaan yang Sering Diajukan',
    },
    marketplace: {
      kicker: 'Marketplace Resmi EgvoX',
      heroTitle: 'Marketplace Data & Rekrutmen Talenta Terstruktur',
      heroSubtitle:
        'Katalog Vendor dan layanan Freelancer akan menampilkan listing nyata setelah tersedia dan disetujui untuk publikasi. Saat ini belum ada listing publik.',
      searchPlaceholder: 'Cari project, keahlian, kamera, tools QA, atau kategori aktivitas...',
      searchButton: 'Cari',
      projectCatalogTitle: 'Project Catalog',
      projectCatalogDesc: 'Project Vendor akan ditampilkan setelah verifikasi dan persetujuan publikasi; belum ada listing publik.',
      serviceCatalogTitle: 'Katalog Freelancer',
      serviceCatalogDesc: 'Capability Contributor, Annotator & QA Specialist setelah persetujuan publikasi; belum ada listing publik.',
      browseCategories: 'Jelajahi Kategori Aktivitas',
      allCategories: 'Semua Kategori',
      featuredProjects: 'Project Unggulan',
      featuredFreelancers: 'Talenta Freelancer Unggulan',
      viewAll: 'Lihat Semua',
      applyProposal: 'Ajukan Minat',
      requestOrder: 'Rekrut',
      askVendor: 'Klarifikasi Proyek',
      filters: 'Filter',
      resetFilters: 'Reset',
      applyFilters: 'Terapkan',
    },
  },
  en: {
    nav: {
      platform: 'Platform',
      howItWorks: 'How It Works',
      marketplace: 'Marketplace',
      forContributors: 'Contributors',
      forVendors: 'Providers',
      enterprise: 'Enterprise',
      resources: 'Resources',
      signIn: 'Sign In',
      joinEgvox: 'Join EgvoX',
      openWorkspace: 'Workspace',
      projects: 'Project Catalog',
      services: 'Freelancer Catalog',
      explore: 'Explore',
      corporateSite: 'Corporate Site',
      notifications: 'Notifications',
      wallet: 'Recruiter Wallet',
    },
    landing: {
      kicker: 'Egocentric Video · Data Annotation · Managed Dataset Operations',
      heroTitle: 'Production-Grade Egocentric Video Data and Data Annotation for',
      heroHighlight: 'AI & Robotics Teams',
      heroSubtitle:
        'EgvoX recruits and manages vetted freelance talent — egocentric video contributors, data annotators and independent QA specialists — to deliver quality-assured, rights-cleared training datasets, from capture brief to accepted delivery.',
      ctaExploreMarketplace: 'Explore Marketplace',
      ctaStartNow: 'Get Started',
      ctaBecomeContributor: 'Join as a Freelancer',
      ctaBecomeVendor: 'Become a Data Provider',
      ctaEnterpriseQuote: 'Partner with EgvoX',
      whatIsTitle: 'What is EgvoX?',
      whatIsSubtitle:
        'EgvoX is being built as a B2B marketplace and managed data operations platform for egocentric capture, data annotation, independent QA and rights-governed dataset delivery.',
      benefitsTitle: 'Value Model & Planned Capabilities',
      howItWorksTitle: 'EgvoX Planned Operating Model',
      howItWorksSubtitle:
        'These target workflows are planned for phased delivery. Public catalogs and production workflows are not currently available as active services.',
      systemTitle: 'Six EgvoX Platform Domains · Phased Rollout',
      catalogPreviewTitle: 'EgvoX Marketplace Preview',
      catalogPreviewSubtitle:
        'Project listings and talent profiles will appear only after real records are available and approved for publication. No public listings are available yet.',
      moreProjects: 'More Projects',
      moreFreelancers: 'More Freelancers',
      annotationShowcaseTitle: 'Illustrative Annotation Examples by Platform Category',
      annotationShowcaseSubtitle:
        'Illustrative annotation schemas and capture concepts. These examples are not production datasets or published business listings.',
      supportedAnnotationTitle: 'Illustrative Annotation Categories',
      ecosystemTitle: 'EgvoX Ecosystem',
      industriesTitle: 'Industry Solutions',
      privacyCaptureTitle: 'Capture Guidelines & Personal Data Protection',
      privacyCaptureSubtitle:
        'EgvoX is designed around privacy, consent, media sanitization and quality controls that must be implemented before production collection workflows are activated.',
      trustTitle: 'Trust, Rights Governance & Quality Assurance',
      enterpriseFormTitle: 'Enterprise Partnership Request',
      enterpriseFormSubtitle:
        'This form records an initial inquiry for Partnership team review. Submission is not a contract, price quote or automatic order.',
      faqTitle: 'Frequently Asked Questions',
    },
    marketplace: {
      kicker: 'EgvoX Official Marketplace',
      heroTitle: 'Structured Data Collection & Talent Recruitment Marketplace',
      heroSubtitle:
        'Vendor and Freelancer catalogs will show real listings after they are available and approved for publication. No public listings are available yet.',
      searchPlaceholder: 'Search projects, capabilities, cameras, QA tools, or domains...',
      searchButton: 'Search',
      projectCatalogTitle: 'Project Catalog',
      projectCatalogDesc: 'Vendor projects will appear after verification and publication approval; no public listings are available yet.',
      serviceCatalogTitle: 'Freelancer Catalog',
      serviceCatalogDesc: 'Contributor, Annotator and QA capability listings after publication approval; no public listings are available yet.',
      browseCategories: 'Browse Activity Categories',
      allCategories: 'All Categories',
      featuredProjects: 'Featured Projects',
      featuredFreelancers: 'Featured Freelancers',
      viewAll: 'View All',
      applyProposal: 'Express Interest',
      requestOrder: 'Recruit Freelancer',
      askVendor: 'Project Clarification',
      filters: 'Filters',
      resetFilters: 'Reset',
      applyFilters: 'Apply Filters',
    },
  },
};
