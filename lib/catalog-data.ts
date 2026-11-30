import { CategoryInfo } from '@/packages/shared-types';

// Approved activity taxonomy labels only (static copy permitted by AGENTS.md §4).
// Business records, counts, balances, offers, Work Orders and every other factual state come from FastAPI.
export const ACTIVITY_CATEGORIES: CategoryInfo[] = [
  {
    slug: 'cooking',
    nameId: 'Memasak & Dapur',
    nameEn: 'Cooking & Kitchen',
    descriptionId:
      'Aktivitas persiapan bahan, pemotongan, memasak, dan penataan hidangan sudut pandang pertama.',
    descriptionEn:
      'First-person ingredient prep, chopping, cooking, and plating activities.',
  },
  {
    slug: 'manufacturing',
    nameId: 'Manufaktur & Perakitan',
    nameEn: 'Manufacturing & Assembly',
    descriptionId:
      'Proses perakitan komponen, inspeksi peralatan, dan alur kerja bengkel industri.',
    descriptionEn:
      'Component assembly, tool inspection, and industrial workbench workflows.',
  },
  {
    slug: 'automotive',
    nameId: 'Otomotif & Berkendara',
    nameEn: 'Automotive & Driving',
    descriptionId:
      'Perekaman kokpit kendaraan, perawatan mesin, dan interaksi pengemudi di jalan raya.',
    descriptionEn:
      'Cockpit driving POV, mechanical maintenance, and urban road interaction.',
  },
  {
    slug: 'warehouse',
    nameId: 'Gudang & Logistik',
    nameEn: 'Warehouse & Logistics',
    descriptionId:
      'Pemindaian barcode, pengambilan barang rak, pengepakan, dan distribusi gudang.',
    descriptionEn:
      'Barcode scanning, shelf picking, packing, and distribution operations.',
  },
  {
    slug: 'household',
    nameId: 'Aktivitas Rumah Tangga',
    nameEn: 'Household Activities',
    descriptionId:
      'Kegiatan sehari-hari di rumah dengan izin lokasi dan privasi terkontrol.',
    descriptionEn:
      'Daily home tasks recorded under explicit participant and privacy consent.',
  },
  {
    slug: 'retail',
    nameId: 'Ritel & Operasional Toko',
    nameEn: 'Retail & Store Operations',
    descriptionId:
      'Penataan rak toko, transaksi kasir, dan manajemen stok ritel modern.',
    descriptionEn:
      'Shelf restocking, point-of-sale handling, and store floor operations.',
  },
  {
    slug: 'office',
    nameId: 'Tugas Kantor & Profesional',
    nameEn: 'Office & Professional Tasks',
    descriptionId:
      'Interaksi meja kerja, pengarsipan dokumen fisik, dan alur kerja kantor.',
    descriptionEn:
      'Desk workflows, physical document handling, and workspace ergonomics.',
  },
  {
    slug: 'healthcare',
    nameId: 'Kesehatan & Simulasi Medis',
    nameEn: 'Healthcare (Policy Gated)',
    descriptionId:
      'Lingkungan simulasi medis non-PII dengan tinjauan kepatuhan dan legal tambahan.',
    descriptionEn:
      'Simulated non-PII healthcare training tasks subject to additional policy review.',
    requiresComplianceGate: true,
  },
];
