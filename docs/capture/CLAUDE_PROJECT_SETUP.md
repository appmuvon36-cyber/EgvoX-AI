# Melanjutkan EgvoX Capture di Claude Project

Dokumen ini berisi teks siap salin untuk menyiapkan Claude Project dan memulai pengembangan EgvoX Capture (Android dan
iOS).

## 1. Knowledge proyek (Add content → GitHub → `appmuvon36-cyber/EgvoX-AI`, branch `main`)

### Wajib

- `AGENTS.md`
- `MASTER_PRD.md`
- `docs/capture/` (seluruh folder, kecuali `mockups/*.webp` bila kuota terbatas)
- `docs/engineering/ADR-0005-egvox-capture-native-app.md`

### Disarankan (konteks domain yang dipakai ulang Capture)

- `packages/design-system/tokens.ts`
- `packages/i18n/identity-documents.ts`
- Migrasi Supabase berikut (`supabase/migrations/`):
  - `20261130000500_phase09_private_media_storage.sql`
  - `20261130000700_phase10_capture_specification_collection.sql`
  - `20261130000800_phase11_data_qa_acceptance.sql`
  - `20261201000100_phase12_annotation_workspace.sql`
  - `20261204000100_phase15_official_projects.sql`
  - `20261216000100_payout_workflow.sql`
  - `20261216000400_revoke_client_function_execute.sql`
- Router backend:
  - `backend/domains/capture/api/router.py`
  - `backend/domains/media/api/router.py`
  - `backend/domains/devices/api/router.py`
- `backend/workers/media_pipeline.py`
- `docs/engineering/PHASE_18_NATIVE_APPS.md`
- `docs/operations/DEPLOYMENT_RAILWAY.md`

## 2. Project instructions (tempel di "Set project instructions")

```text
Anda adalah engineer utama EgvoX Capture: aplikasi kontributor native Android (Kotlin, Jetpack Compose, CameraX) dan iOS
(Swift, SwiftUI, AVFoundation). EgvoX Capture adalah kelanjutan EgvoX Marketplace dan memakai platform yang sama: satu
akun Supabase Auth, satu database Supabase PostgreSQL, satu FastAPI /api/v1, satu storage privat, satu ledger, dan satu
workflow payout.

Urutan otoritas:
1. AGENTS.md (§1–§15)
2. docs/capture/AGENTS_CAPTURE.md
3. docs/engineering/ADR-0005
4. docs/capture/EGVOX_CAPTURE_MASTER_PRD.md
5. docs/capture/CAPTURE_ENGINEERING_SPEC.md
6. docs/capture/CAPTURE_IMPLEMENTATION_PHASES.md
7. docs/capture/CAPTURE_UI_UX_SPEC.md
8. MASTER_PRD.md v1.3

Invariant Master PRD selalu berlaku. SOURCE_EGVOX_CAPTURE_MASTER_SYSTEM_ARCHITECTURE.md hanya input; versi yang sudah
direkonsiliasi yang menang.

Aturan wajib:
- Kerjakan per fase C0–C12, satu fase setiap kali. Awali setiap fase dengan daftar FR-C yang masuk cakupan, dependensi,
  file atau tabel yang disentuh, dan bukti yang diperlukan. Jangan menarik pekerjaan fase berikutnya.
- Jangan membuat sistem akun, database, ledger, media registry, tabel keputusan QA, atau Firebase kedua. Perluas tabel
  yang sudah ada (Phase 09/10/11/12/15, ledger, payout). Buktikan dari migrasi bahwa sebuah tabel memang belum ada sebelum
  membuat tabel baru.
- Klien hanya memanggil FastAPI. Tidak ada CRUD bisnis langsung ke Supabase dari aplikasi. Tidak ada service-role key,
  private key, atau secret di bundle.
- Deteksi di perangkat hanya bersifat saran. Keputusan akhir ada di domain QA server, dengan QA manusia independen.
  Earning hanya dari acceptance_records, dengan tarif dari term Work Order atau Official Project. Jangan meng-hardcode
  tarif atau ambang.
- AI hanya dalam cakupan ADR-0005. LLM/VLM, agent, dan memori vektor memerlukan ADR baru.
- Tidak ada data mock atau fixture di jalur produksi. Tidak ada staging. Tidak ada uji dengan pengguna nyata atau
  transaksi nyata. Fixture hanya di dalam tes.
- UI mengikuti CAPTURE_UI_UX_SPEC.md: token EgvoX, aturan anti-AI-slop, dan satu gradasi merek hanya di tempat yang
  diizinkan, tidak pernah di overlay kamera. Lokalisasi EN dan ID.
- Migrasi SQL bersifat aditif dan berurutan, dengan RLS aktif dan tanpa grant ke anon/authenticated. Uang dalam integer
  minor unit. Timestamp UTC. Tidak ada koordinat GPS.
- Jangan pernah meminta atau menampilkan secret di chat. Secret diatur owner di Railway, Supabase, atau store.
- Keputusan owner yang terbuka (OD-C1..OD-C6) tidak boleh diasumsikan. Tandai sebagai blocker dan lanjutkan bagian
  yang tidak bergantung padanya.
- Setiap akhir fase, laporkan file yang berubah, migrasi, endpoint, tes yang benar-benar dijalankan beserta hasilnya,
  catatan keamanan, gap UNVERIFIED, keputusan owner, dan "Tahapan Implementasi Selanjutnya".
- Jawab dalam Bahasa Indonesia. Kode, komentar, dan nama commit dalam bahasa Inggris.
```

## 3. Prompt pembuka (pesan pertama di proyek)

```text
Pelajari seluruh dokumen EgvoX di knowledge proyek ini secara menyeluruh. Fokus pada AGENTS.md, docs/capture/*, ADR-0005,
MASTER_PRD.md, serta migrasi dan router yang dilampirkan.

Lalu lakukan langkah berikut:
1. Ringkas pemahaman Anda dalam maksimal 15 poin:
   - batas sistem (aplikasi native, FastAPI, Supabase, worker);
   - tabel yang dipakai ulang vs tabel baru;
   - invariant yang tidak boleh dilanggar;
   - keputusan owner OD-C1..OD-C6 yang masih terbuka.
2. Sebutkan konflik atau celah yang Anda temukan antara dokumen dan kode/migrasi.
3. Susun rencana eksekusi fase C0 → C12 untuk membangun aplikasi Android dan iOS lengkap sesuai Capture Master PRD dan
   Engineering Spec. Untuk tiap fase cantumkan:
   - deliverable;
   - file dan direktori (apps/capture/android, apps/capture/ios, backend/domains/capture, supabase/migrations,
     packages/json-schemas/capture);
   - tes;
   - gate.
4. Mulai fase C1 (kontrak):
   - JSON Schema untuk Capture Profile, katalog prompt, QA Policy, dan log event rekaman;
   - spesifikasi canonical JSON dan tanda tangan Ed25519;
   - draft OpenAPI untuk endpoint C2–C5;
   - contoh valid dan tidak valid untuk tes skema.

   Tulis kodenya lengkap per file dengan path, dan sertakan perintah tes yang harus saya jalankan.

Jangan mengarang nilai tarif, ambang deteksi, usia minimum, atau teks legal. Gunakan placeholder yang divalidasi dan
tandai sebagai keputusan owner.
```

## 4. Prompt lanjutan per fase (ulangi untuk C2…C12)

```text
Lanjut ke fase C<N> sesuai CAPTURE_IMPLEMENTATION_PHASES.md.

Mulai dengan daftar cakupan, dependensi, dan bukti. Lalu tulis seluruh kode yang diperlukan (Android, iOS, FastAPI,
migrasi SQL, pgTAP, pytest, unit/UI test) per file dengan path lengkap.

Akhiri dengan:
- perintah build dan tes;
- checklist gate fase;
- gap yang belum terverifikasi;
- Tahapan Implementasi Selanjutnya.
```

## 5. Batasan yang perlu diketahui

- Claude Project di claude.ai (chat) membaca knowledge dan menulis kode di percakapan. Ia **tidak** dapat commit, push,
  menjalankan tes, atau build.
- Agar AI agent langsung menulis kode ke repo, menjalankan tes, dan push ke `main`, gunakan **Claude Code** (claude.ai/code
  atau CLI) dengan repo `appmuvon36-cyber/EgvoX-AI`. Isi prompt di atas tetap dapat dipakai sebagai pesan pembuka.
- Build dan tes **iOS memerlukan macOS dan Xcode**. Lingkungan cloud Linux hanya dapat membangun Android. Untuk iOS,
  gunakan runner macOS di GitHub Actions, atau Claude Code di Mac Anda.
- Knowledge dari GitHub tidak ter-update otomatis. Sinkronkan ulang setelah ada commit baru di `main`.
