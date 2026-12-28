# EgvoX Capture — Master Product Requirements Document

**Dokumen:** Capture Master PRD (lampiran resmi EgvoX Master PRD v1.3)\
**Produk:** EgvoX Capture (aplikasi kontributor native Android & iOS) + modul Capture Operations di konsol internal\
**Versi:** 1.0\
**Tanggal:** 27 Desember 2026\
**Status:** Baseline produk. Implementasi per fase memerlukan otorisasi owner (lihat ADR-0005).\
**Sumber arsitektur:** `SOURCE_EGVOX_CAPTURE_MASTER_SYSTEM_ARCHITECTURE.md` v1.0 (dokumen owner)\
**Bahasa dokumen:** Bahasa Indonesia (istilah teknis dalam bahasa Inggris)\
**Dokumen terkait:** `CAPTURE_ENGINEERING_SPEC.md`, `CAPTURE_IMPLEMENTATION_PHASES.md`, `CAPTURE_UI_UX_SPEC.md`,
`AGENTS_CAPTURE.md`, `../engineering/ADR-0005-egvox-capture-native-app.md`

---

## 0. Kontrol dokumen

### 0.1 Hierarki otoritas

1. `MASTER_PRD.md` v1.3: produk EgvoX secara keseluruhan.
2. `docs/engineering/ADR-0005`: revisi PRD yang memasukkan EgvoX Capture dan mengizinkan AI terbatas khusus Capture.
3. Dokumen ini: kebutuhan produk Capture.
4. `CAPTURE_ENGINEERING_SPEC.md`: kontrak teknis.
5. `AGENTS.md` dan `AGENTS_CAPTURE.md`: aturan implementasi.

Jika dokumen ini bertentangan dengan invariant di Master PRD §0.3 atau AGENTS.md §2, **invariant yang berlaku**. Konflik
tersebut harus dicatat sebagai temuan, bukan diselesaikan diam-diam.

### 0.2 Apa yang TIDAK diubah dokumen ini

- Satu akun EgvoX, satu database Supabase, satu FastAPI publik, satu ledger, satu workflow payout.
- Daftar layanan freelancer publik tetap tanpa harga.
- Tidak ada chat bebas, DM, atau inbox percakapan.
- Video mentah tidak pernah menjadi inventaris publik.
- Upload tidak memindahkan kepemilikan atau hak.
- QA independen dan bebas konflik kepentingan. Partial acceptance didukung.
- Recruitment Balance bukan e-money, dan tidak ada alur yang disebut escrow.
- Tidak ada data mock, fixture, atau fabrikasi di jalur produksi.

### 0.3 Istilah

| Istilah | Definisi |
|---|---|
| **Contributor** | Pengguna dengan peran `freelancer_contributor` yang merekam video egocentric |
| **Capture Task** | Unit pekerjaan rekam yang dirilis Operations atau vendor. Selalu terikat ke Work Order (langsung, atau lewat Official Project → allocation → engagement → Work Order) |
| **Task Specification** | Versi spesifikasi yang tidak dapat diubah (immutable), yaitu `capture_specification_versions` yang sudah ada, ditambah instruksi langkah, objek wajib, dan aturan privasi |
| **Capture Profile** | Konfigurasi perangkat berversi dan ditandatangani backend: resolusi, fps, codec, durasi, sensor, detektor on-device, katalog prompt suara, ambang deteksi |
| **QA Policy** | Aturan QA berversi untuk satu task: gate teknis, visual, semantik, anotasi, dan governance |
| **Recording** | Satu rekaman di perangkat yang dibuat dalam sebuah `capture_session`. Menjadi `media_file` setelah upload |
| **Production Unit** | Unit yang diterima (accepted) oleh QA dan dicatat di `acceptance_records`. Hanya unit inilah dasar earning |
| **Guidance** | Peringatan visual atau suara di perangkat. Sifatnya **saran (advisory)** dan tidak pernah menjadi keputusan QA |
| **Capture Operations** | Modul baru di konsol internal (`adm.egvox.com`) untuk rilis task, profil, model, perangkat, pemrosesan, dan review |

---

## 1. Visi dan sasaran produk

### 1.1 Visi

EgvoX Capture adalah **instrumen lapangan profesional** untuk memproduksi data video egocentric. Aplikasi ini bukan
kamera sosial.

Kontributor memilih task yang berhak ia kerjakan, memahami persis apa yang harus direkam, memasang ponsel di headstrap,
merekam dengan panduan objek, tangan, dan framing, lalu mengunggah dengan andal meski koneksi terputus. Hasil rekaman
melewati pemrosesan, anotasi, dan QA yang dapat diaudit. Kontributor dibayar hanya untuk unit yang diterima, melalui
sistem keuangan EgvoX yang sudah ada.

### 1.2 Sasaran terukur

Nilai target **tidak ditetapkan di dokumen ini**. Nilai ditetapkan dari bukti evaluasi (OD-C1), lalu dicatat sebagai
konfigurasi berversi.

| Sasaran | Metrik |
|---|---|
| Rekaman andal | Tingkat gagal rekam, frame drop, pemulihan setelah interupsi |
| Upload tanpa duplikasi | Tingkat pemulihan upload, jumlah duplikat Production Unit (target absolut 0) |
| Panduan berguna | Precision/recall detektor, false prompt per menit, waktu dari objek hilang ke prompt |
| QA dapat dipercaya | Tingkat false acceptance dan false rejection terhadap ground truth, tingkat overturn oleh reviewer manusia |
| Keuangan benar | Jumlah double credit (target absolut 0), selisih rekonsiliasi |

### 1.3 Non-goals (di luar cakupan v1.0)

- Aplikasi Capture berbasis PWA atau Expo.
- Upload video bebas tanpa task.
- Penjualan video mentah di katalog publik.
- VLM, agent otomatis, dan memori vektor. Semuanya butuh ADR baru. LLM hanya untuk dua fungsi teks bagi staf menurut
  ADR-0006 (fase C13, setelah C10), bukan untuk kontributor.
- Pemakaian rekaman sebagai data latih EgvoX tanpa hak eksplisit.
- Chat antara kontributor dan reviewer. Pengganti yang disediakan: structured clarification yang sudah ada.

---

## 2. Persona dan peran

| Persona | Peran RBAC yang sudah ada | Permukaan | Kebutuhan utama |
|---|---|---|---|
| Contributor | `freelancer_contributor` | Aplikasi Capture | Task jelas, rekam andal, upload aman, status QA transparan, earning akurat |
| Annotator | `freelancer_annotator` | Web PWA (workspace anotasi Phase 12) | Mengoreksi proposal anotasi, riwayat versi |
| QA Specialist | `freelancer_qa_specialist` | Web PWA (workspace QA Phase 11) | Antrean review, bukti otomatis, keputusan dengan kode alasan |
| Vendor / Project Owner | peran organisasi vendor | Web PWA | Mengikat spesifikasi ke Work Order, memantau koleksi |
| Data Operations | staf ops | `adm.egvox.com` → Capture Operations | Rilis task, profil, pemantauan pemrosesan, antrean review |
| Super Admin | `super_admin` (AAL2 + TOTP baru untuk aksi istimewa) | `adm.egvox.com` | Registry model, kebijakan, revokasi perangkat, audit |
| Finance | `finance_operator` | `adm.egvox.com` | Rekonsiliasi earning, persetujuan penyesuaian, payout |

Aturan otorisasi:

- Peran tidak pernah diambil dari metadata yang dapat diubah klien.
- Setiap operasi Capture di-resolve di server: aktor, organisasi, assignment Work Order, dan izin resource.

---

## 3. Arsitektur produk (ringkas)

```text
EgvoX Capture Android (Kotlin/Compose/CameraX)   EgvoX Capture iOS (Swift/SwiftUI/AVFoundation)
                \                                   /
                 \__ HTTPS + Supabase JWT (Keystore/Keychain) __/
                                   |
                     FastAPI /api/v1 (api.egvox.com)  ← satu-satunya batas bisnis publik
                     domain: capture, media, qa, annotation, payments, devices, official
                                   |
        Supabase PostgreSQL (RLS)  +  Supabase Storage privat (media-raw-private, TUS)
                                   |
        Worker internal: media_pipeline (Python, sudah ada) → egvox-media-worker (Rust, C8 bila terbukti perlu)
                                   |
        Web PWA egvox.com (vendor/annotator/QA)   ·   Konsol adm.egvox.com (Capture Operations, Super Admin, Finance)
```

Detail kontrak ada di `CAPTURE_ENGINEERING_SPEC.md`.

---

## 4. Perjalanan pengguna end-to-end

### 4.1 Kontributor: alur utama

1. **Masuk** dengan akun EgvoX yang sama (email + password Supabase Auth, MFA bila diwajibkan). Perangkat didaftarkan.
2. **Kelayakan.** Aplikasi menampilkan status verifikasi identitas (KTP-el atau paspor, atau kartu identitas nasional
   negara lain; memakai pedoman `identity-documents.ts` yang sudah ada).
   - Task berbayar tidak dapat direservasi sebelum verifikasi `approved`.
3. **Pilih task.** Daftar hanya berisi task yang berhak dikerjakan pengguna:
   - assignment Work Order aktif; atau
   - allocation Official Project yang diterima, beserta engagement-nya.

   Setiap kartu menampilkan objek wajib, durasi, lokasi yang diizinkan, tenggat, dan sisa slot. Imbalan per unit
   ditampilkan dari term Work Order atau Official Project (dalam satuan minor, sesuai mata uang).
4. **Reservasi.** Kontributor mengambil slot. Reservasi punya TTL dari server dan bersifat idempoten.
5. **Unduh profil.** Aplikasi mengunduh Task Specification, Capture Profile, dan katalog prompt, lalu memverifikasi
   tanda tangan dan hash.
   - Perangkat yang tidak kompatibel ditolak dengan alasan yang jelas.
6. **Checklist pra-rekam.** Hal yang diperiksa: izin kamera dan mikrofon, ruang penyimpanan, baterai, suhu, pemasangan
   headstrap, uji framing.
7. **Persetujuan dan keselamatan.** Kontributor menyetujui SOP versi tersebut (`capture_acknowledgements`), aturan
   privasi (orang sekitar, layar, dokumen), dan kebijakan audio.
8. **Rekam.** Layar menampilkan overlay objek dan tangan, indikator framing, dan durasi.
   - Bila objek wajib hilang melewati ambang, muncul peringatan visual dan (jika diaktifkan) suara, misalnya:
     "Objek target tidak terlihat."
   - Setelah objek kembali dan terdeteksi stabil, peringatan hilang dan event pemulihan dicatat.
9. **Selesai.** Video difinalisasi, metadata dan event dicatat, lalu rekaman disimpan terenkripsi di staging lokal.
   Umpan balik kualitas lokal (blur, eksposur, cakupan objek) ditampilkan sebagai saran.
10. **Upload.** Upload langsung ke storage (resumable, dengan checksum), tidak melalui FastAPI. Upload bisa antre
    offline dan dilanjutkan otomatis. Penyelesaian upload bersifat idempoten.
11. **Pemrosesan dan QA.** Status berjalan dalam urutan berikut:

    ```text
    Uploaded → Quarantine → Processing → Annotation → QA → Accepted / Revision / Rejected
    ```

    Notifikasi push hanya berisi referensi event. Detailnya diambil setelah login.
12. **Revisi.** Jika `REVISION_REQUIRED`, kontributor melihat kode alasan dan segmen terkait, lalu merekam ulang dalam
    batas revisi.
13. **Earning.** Unit yang `ACCEPTED` membuat satu entri earning (append-only, idempoten). Saldo yang ditampilkan:
    pending → approved → available → paid. Penarikan memakai workflow payout yang sudah ada.

### 4.2 Operations: alur rilis task

Sumber task (salah satu):

- spesifikasi capture yang sudah dipublikasi dan di-binding ke Work Order vendor; atau
- work package Official Project.

Langkah Data Operations:

1. Memilih Capture Profile dan QA Policy berversi.
2. Mengatur slot, jendela waktu, negara dan lokasi yang diizinkan, serta kebijakan audio.
3. Memeriksa gate rights dan consent: tujuan rekam, consent kontributor, aturan orang sekitar, retensi, izin pelatihan
   AI.
4. Merilis task.

Task tidak dapat dirilis jika gate rights belum lengkap (Master PRD §10.3).

### 4.3 Review manusia

Antrean review menerima rekaman dengan keputusan otomatis `REVIEW_REQUIRED`, sampel acak dari `ACCEPTED` otomatis, dan
semua sengketa. QA Specialist yang independen memutuskan dengan kode alasan (`qa_reason_codes`). Keputusan final selalu
dibuat oleh domain QA yang sudah ada.

---

## 5. Kebutuhan fungsional

Notasi: **FR-C-xx**. Prioritas: P0 (wajib v1), P1 (wajib sebelum skala), P2 (setelah v1).

### 5.1 Identitas, sesi, perangkat

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-01 | Login dengan akun EgvoX (Supabase Auth). Tidak ada sistem akun kedua | P0 |
| FR-C-02 | Token disimpan di Android Keystore / iOS Keychain. Refresh-token rotation | P0 |
| FR-C-03 | Registrasi perangkat (`capture_devices`): model, OS, versi app, kapabilitas kamera dan akselerator. Sinyal integritas (Play Integrity / App Attest) dicatat sebagai indikator risiko, bukan otorisasi tunggal | P0 |
| FR-C-04 | Pengguna dan Super Admin dapat mencabut perangkat. Sesi perangkat yang dicabut ditolak server | P0 |
| FR-C-05 | Re-autentikasi biometrik opsional untuk aksi sensitif (penarikan, ubah rekening payout) | P1 |
| FR-C-06 | Status verifikasi identitas dan pedoman dokumen per negara (memakai ulang Phase 02) | P0 |
| FR-C-07 | Aplikasi mengenali model ponsel dan menampilkan daftar ponsel Android dan iPhone yang disarankan. Daftar dikelola staf di server, sehingga ponsel dapat ditambah tanpa rilis aplikasi. Daftar ini saran: ponsel di luar daftar tetap boleh merekam bila kameranya memenuhi profil, sampai owner memutuskan lain. "Teruji" hanya untuk ponsel yang punya laporan uji (permintaan owner 2026-12-28) | P1 |

### 5.2 Task, profil, kelayakan

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-10 | Daftar task hanya yang layak bagi aktor (assignment WO / allocation official yang diterima). Kosong → empty state jujur | P0 |
| FR-C-11 | Detail task: instruksi langkah, objek wajib, contoh framing (aset statis yang disetujui), lokasi yang diizinkan, adegan terlarang, kebijakan audio, durasi, tenggat, imbalan per unit dari term | P0 |
| FR-C-12 | Reservasi slot ber-TTL, idempoten, dengan batas per kontributor. Kedaluwarsa melepas slot | P0 |
| FR-C-13 | Unduh dan verifikasi tanda tangan Capture Profile dan Task Specification. Hash cocok dengan yang di server | P0 |
| FR-C-14 | Pemeriksaan kompatibilitas perangkat terhadap profil (resolusi, fps, codec, sensor, akselerator) | P0 |
| FR-C-15 | Checklist pra-rekam (izin, storage, baterai, termal, mounting, uji framing) | P0 |
| FR-C-16 | Acknowledgement SOP versi task (`capture_acknowledgements`) dan consent sebelum rekam pertama | P0 |
| FR-C-17 | Task yang kedaluwarsa atau dicabut saat offline tidak dapat dimulai. Rekaman yang dimulai sebelum task atau reservasinya berakhir tetap diterima server sampai 24 jam sesudahnya (keputusan owner, 2026-12-28), kecuali task dicabut atau slotnya sudah terpakai lagi | P0 |

### 5.3 Perekaman

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-20 | Mesin rekam native (CameraX / AVFoundation) dengan parameter dari profil | P0 |
| FR-C-21 | State machine rekaman (lihat §6.1), dipersist lokal (Room / Core Data atau SQLite) | P0 |
| FR-C-22 | Pemulihan interupsi: panggilan masuk, app di-background, izin dicabut, storage penuh, termal kritis. Segmen yang sudah tertulis tidak hilang | P0 |
| FR-C-23 | Staging lokal terenkripsi. Dikecualikan dari backup cloud perangkat | P0 |
| FR-C-24 | Metadata: device, profil, versi spesifikasi, timestamp UTC monotonic, orientasi, IMU bila profil mewajibkan. **Tanpa koordinat GPS** (sesuai aturan lokasi kasar Phase 10) | P0 |
| FR-C-25 | Indikator rekam selalu terlihat. Rekaman tidak pernah berjalan tanpa sepengetahuan pengguna | P0 |
| FR-C-26 | Log event lokal (prompt, pemulihan, interupsi) diunggah bersama rekaman sebagai artefak bukti | P0 |
| FR-C-27 | Hitung mundur 10 detik setelah "Mulai rekam", agar ponsel sempat dipasang di headstrap. Dapat dibatalkan atau dilewati. Tidak ada video yang direkam selama hitung mundur (keputusan owner 2026-12-27) | P0 |

### 5.4 Upload dan offline

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-30 | Upload session dari FastAPI (memperluas `media_upload_sessions`): token upload ber-scope pendek, object key dari server | P0 |
| FR-C-31 | Upload resumable (TUS) langsung ke storage. Checksum SHA-256 dihitung di perangkat dan diverifikasi di server | P0 |
| FR-C-32 | Antrean offline dengan retry backoff. Upload di latar belakang (WorkManager / BGTaskScheduler + URLSession background) | P0 |
| FR-C-33 | Penyelesaian upload idempoten. Upload ganda tidak membuat media atau Production Unit ganda | P0 |
| FR-C-34 | Kebijakan jaringan: hanya Wi-Fi, atau seluler dengan persetujuan; batas ukuran | P1 |
| FR-C-35 | Staging lokal dihapus hanya setelah server mengonfirmasi `registered` dengan checksum cocok | P0 |

### 5.5 Kecerdasan on-device (advisory)

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-40 | Frame sampler dengan laju dari profil | P1 |
| FR-C-41 | Detektor objek dan tangan, tracker, deteksi interaksi tangan-objek, cek blur dan eksposur. Model dari registry yang ditandatangani | P1 |
| FR-C-42 | Cakupan objek wajib dengan grace period dan hysteresis dari profil | P1 |
| FR-C-43 | Overlay langsung (kotak objek, status visible/missing) | P1 |
| FR-C-44 | Hasil on-device **tidak pernah** menentukan acceptance. Server mengevaluasi ulang secara independen | P0 |
| FR-C-45 | Bundle model dapat dicabut. Perangkat berhenti memakainya pada sinkronisasi berikutnya | P1 |

### 5.6 Panduan suara

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-50 | TTS native (Android TextToSpeech / iOS AVSpeechSynthesizer) dari katalog template EN/ID yang disetujui. Bukan teks bebas atau buatan model | P1 |
| FR-C-51 | Prioritas, cooldown, dan hysteresis per prompt. Ada fallback visual dan haptik | P1 |
| FR-C-52 | Perilaku audio session: tidak merekam suara prompt ke track audio bila kebijakan melarang. Prompt tercatat sebagai event | P1 |
| FR-C-53 | Dapat dimatikan pengguna. Mendukung TalkBack/VoiceOver | P1 |

### 5.7 Pemrosesan, anotasi, QA (server)

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-60 | Pemrosesan media: probe, integritas, ekstraksi frame, normalisasi, event temporal. Idempoten dan dapat dipulihkan (lease queue) | P0 |
| FR-C-61 | Proposal anotasi berlapis (objek, tangan, interaksi, aksi, segmen temporal, kualitas). Provenance model dan versi dicatat | P2 |
| FR-C-62 | Anotasi diverifikasi manusia di workspace Phase 12 sebelum diterima | P0 (bila anotasi aktif) |
| FR-C-63 | QA otomatis tahap A–F (teknis, visual, semantik, anotasi, governance, routing) menghasilkan evidence dan kelas keputusan | P1 |
| FR-C-64 | Kelas keputusan: `ACCEPTED`, `REVIEW_REQUIRED`, `REVISION_REQUIRED`, `REJECTED`, `PROCESSING_FAILED`, `POLICY_BLOCKED`. Hard gate tidak pernah dirata-rata | P0 |
| FR-C-65 | Keputusan akhir dan Production Unit hanya dibuat oleh domain QA yang ada (`qa_decisions`, `acceptance_records`) | P0 |
| FR-C-66 | QA manusia independen (bukan kontributor, bukan anggota org vendor yang berkonflik) | P0 |
| FR-C-67 | Partial acceptance per segmen atau klip | P1 |
| FR-C-68 | Sengketa memakai `disputes` yang sudah ada | P0 |

### 5.8 Earning dan payout

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-70 | Earning dihitung di server dari term Work Order atau Official Project per unit (OD-C3). Tidak pernah dari klien | P0 |
| FR-C-71 | Satu entri ledger per Production Unit (unique reference). Atomik dan idempoten melalui `post_ledger_transaction`. Ledger membukukan per batch QA, jadi aplikasi mengirim satu rekaman per batch, kecuali harga per milestone | P0 |
| FR-C-72 | Tampilan saldo pending, approved, available, paid. Riwayat per unit dengan tautan ke keputusan QA | P0 |
| FR-C-73 | Penarikan memakai workflow payout yang sudah ada (verifikasi ID, rekening, minimum dari konfigurasi) | P0 |
| FR-C-74 | Penyesuaian dan sengketa memakai entri kompensasi. Penyesuaian luar biasa butuh persetujuan Finance | P0 |
| FR-C-75 | Referral memakai program referral yang sudah ada (jam/unit yang diterima) | P1 |

### 5.9 Notifikasi

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-80 | Push FCM/APNs dengan payload minimal (jenis event + ID referensi). Tanpa nama pelanggan, isi anotasi, atau nominal | P1 |
| FR-C-81 | Realtime hanya sebagai sinyal refresh UI. Sumber kebenaran tetap API | P1 |
| FR-C-82 | Structured clarification (sudah ada) untuk pertanyaan task. Tidak ada chat bebas | P0 |

### 5.10 Capture Operations (konsol internal adm.egvox.com)

| ID | Kebutuhan | Prioritas |
|---|---|---|
| FR-C-90 | Rilis task: dari binding WO atau work package official, slot, jendela, lokasi, gate rights | P0 |
| FR-C-91 | Editor Capture Profile berversi (immutable setelah publish) dan penandatanganan oleh server | P0 |
| FR-C-92 | Editor QA Policy berversi | P1 |
| FR-C-93 | Katalog prompt suara EN/ID berversi | P1 |
| FR-C-94 | Registry model: versi, hash artefak, bukti evaluasi, status (draft/approved/canary/active/revoked), rollback. Butuh AAL2 + TOTP baru | P1 |
| FR-C-95 | Armada perangkat: daftar, sinyal risiko, revokasi | P0 |
| FR-C-96 | Monitor pemrosesan: kedalaman antrean, retry, dead letter, requeue (dengan audit) | P0 |
| FR-C-97 | Antrean review dan dasbor kualitas (overturn rate, false acceptance) | P1 |
| FR-C-98 | Semua aksi admin tercatat di `audit_events` | P0 |

---

## 6. State machine

### 6.1 Rekaman (perangkat → server)

```text
CREATED → PREFLIGHT_PASSED → RECORDING ⇄ PAUSED_INTERRUPTED → FINALIZING → STAGED_ENCRYPTED
  → UPLOAD_QUEUED → UPLOADING ⇄ UPLOAD_PAUSED → UPLOADED → SERVER_REGISTERED → SERVER_PROCESSING
  → QA_PENDING → ACCEPTED | REVISION_REQUIRED | REJECTED | REVIEW_REQUIRED | POLICY_BLOCKED

Kegagalan: PREFLIGHT_FAILED, RECORDING_FAILED, FINALIZE_FAILED, UPLOAD_FAILED (dapat di-retry), CHECKSUM_MISMATCH,
           TASK_EXPIRED, DISCARDED_BY_USER (sebelum UPLOADED, atau dari CHECKSUM_MISMATCH), PROCESSING_FAILED
```

- State di perangkat sampai `UPLOADED` bersifat lokal.
- Mulai `SERVER_REGISTERED`, state hanya dibaca dari server dan dipetakan ke status `media_file_versions` dan QA.

### 6.2 Reservasi task

```text
HELD → (rekaman pertama dimulai) ACTIVE → SUBMITTED → CLOSED
     → EXPIRED | RELEASED_BY_USER | REVOKED_BY_OPS
```

- Satu slot berisi satu rekaman. Rekaman pengganti hanya boleh bila rekaman sebelumnya berakhir `REVISION_REQUIRED` (dalam batas revisi),
  `REJECTED` karena berkasnya ditolak saat upload,
  `POLICY_BLOCKED`, `PROCESSING_FAILED`, atau `DISCARDED_BY_USER`.
- `REJECTED` oleh keputusan QA bersifat final untuk slot itu. Jalurnya adalah sengketa. Batas revisi dihitung per slot.
- Rekaman yang sudah tercatat di server dapat dibuang selama server belum menerima semua berkasnya, misalnya bila berkas di ponsel
  rusak. Reservasinya tidak diperpanjang.

### 6.3 Deteksi objek wajib (per objek)

```text
UNKNOWN → VISIBLE → GRACE (hilang < grace_ms) → MISSING (≥ missing_threshold_ms; prompt bila cooldown lewat)
MISSING → RECOVERING (terdeteksi lagi) → VISIBLE (stabil ≥ recovery_ms; event pemulihan)
```

- Semua ambang berasal dari Capture Profile, tidak ada yang di-hardcode.
- Sebelum ada bukti evaluasi (OD-C1), fitur ini nonaktif.

### 6.4 Model

```text
DRAFT → EVALUATED → APPROVED → CANARY → ACTIVE → DEPRECATED | REVOKED
```

---

## 7. Data dan integrasi (single source of truth)

Prinsip: tabel Capture **memperluas** domain yang ada. Pemetaan lengkap ada di `CAPTURE_ENGINEERING_SPEC.md` §4.

| Konsep Capture | Sumber kebenaran |
|---|---|
| Akun, peran, organisasi | `profiles`, `user_role_assignments`, `organizations` |
| Kelayakan identitas | `verification_cases` |
| Sumber task | `work_orders` (+ `official_engagements` untuk Official Project) |
| Task Specification | `capture_specification_versions` + `capture_sop_versions` + `work_order_capture_bindings` |
| Persetujuan SOP | `capture_acknowledgements` |
| Sesi lapangan | `capture_sessions` |
| File video | `media_upload_sessions` → `media_files` → `media_file_versions` (bucket `media-raw-private`) |
| Validasi dan pemrosesan | `media_validation_results`, `media_processing_jobs` |
| Anotasi | `annotation_*` (Phase 12) |
| QA dan Production Unit | `qa_reviews`, `qa_review_items`, `qa_decisions`, `acceptance_records` |
| Uang | `ledger_*`, `payouts` |
| Hak dan consent | `media_rights_declarations`, `rights_evidence_documents`, retensi, DSR |
| Push | `device_push_tokens`, `push_deliveries` |
| **Baru** | `capture_tasks`, `capture_task_reservations`, `capture_devices`, `capture_profile_versions`, `capture_qa_policy_versions`, `capture_prompt_catalog_versions`, `capture_recordings`, `capture_recording_events`, `capture_qa_evaluations`, `model_versions`, `inference_jobs` (fase bertahap) |

---

## 8. Kebutuhan non-fungsional

| Area | Kebutuhan |
|---|---|
| Keandalan | Tidak ada kehilangan rekaman yang sudah difinalisasi. Upload dapat dilanjutkan setelah app dimatikan |
| Kinerja | Latensi mulai kamera, frame drop, latensi inferensi, dan dampak baterai/termal diukur per perangkat. Target ditetapkan dari bukti |
| Keamanan | AGENTS §6–§7, arsitektur §20. Tanpa service-role key di app. Signed URL pendek. Pinning hanya dengan rencana rotasi |
| Privasi | Arsitektur §21. Consent eksplisit. Redaksi otomatis tidak diklaim sempurna. Data mentah tidak otomatis dipakai melatih model |
| Aksesibilitas | TalkBack/VoiceOver, kontras AA, target sentuh ≥ 48dp/44pt, teks dinamis, fallback visual untuk suara |
| Lokalisasi | EN (default) dan ID. Format angka, mata uang, dan tanggal mengikuti locale. Prompt suara per bahasa |
| Observabilitas | Rantai korelasi: user → task → recording → media → workflow → inference → annotation → qa → production_unit → ledger. Tanpa PII di trace |
| Biaya | Anggaran inferensi per proyek dan rekaman. Pencegahan pemrosesan ganda. Lifecycle storage |

---

## 9. Kriteria penerimaan fitur inti: "Objek target tidak terlihat"

Skenario mengikuti arsitektur §28 (18 langkah). Ringkasnya:

- Task mewajibkan objek `target_component`. Detektor yang disetujui ada di profil.
- Objek terlihat → overlay visible.
- Objek keluar dari frame → grace period berjalan. Setelah ambang `MISSING` terlampaui dan cooldown memenuhi, aplikasi
  mengucapkan prompt dari katalog dan sekaligus menampilkan peringatan visual. Event prompt disimpan lokal.
- Objek kembali → setelah stabil selama `recovery_ms`, peringatan hilang dan event pemulihan dicatat.
- Setelah upload, server mengevaluasi bukti objek secara independen. Keputusan QA memakai QA Policy berversi milik server,
  **bukan** state prompt di perangkat.

Metrik yang wajib dilaporkan:

- precision/recall;
- latensi p50/p95;
- waktu sampai prompt;
- false prompt per menit;
- waktu pemulihan;
- dampak baterai, termal, dan frame drop, per perangkat dan kondisi cahaya.

---

## 10. Skenario uji end-to-end (wajib, otomatis atau terisolasi)

Daftarnya 18 skenario dari arsitektur §24.3:

1. online sukses;
2. offline lalu upload;
3. objek hilang dengan prompt suara;
4. objek kembali;
5. deteksi palsu yang ditekan;
6. interupsi app;
7. interupsi upload;
8. upload ganda;
9. media tidak valid;
10. kegagalan model anotasi;
11. QA ragu lalu review manusia;
12. revisi;
13. task kedaluwarsa saat offline;
14. consent dicabut atau policy block;
15. percobaan double credit;
16. crash worker;
17. revokasi bundle model;
18. akses lintas tenant.

Semua skenario dijalankan di CI atau lingkungan lokal terisolasi, tanpa data pelanggan nyata, tanpa staging, dan tanpa
transaksi nyata (AGENTS §9). Skenario yang memerlukan perangkat fisik bergantung pada OD-C1.

---

## 11. Rilis dan distribusi

- Dua aplikasi terpisah: **EgvoX** (Marketplace, Expo, `ai.egvox.app`) dan **EgvoX Capture** (native,
  `ai.egvox.capture`; ID final melalui OD-C2).
- Rilis store memerlukan otorisasi owner, gate rilis C12, dan kesiapan kebijakan store: deklarasi data, izin kamera dan
  mikrofon, serta kebijakan latar belakang.
- Tidak ada deploy otomatis dari commit.

---

## 12. Risiko utama

| Risiko | Mitigasi |
|---|---|
| Guidance salah memicu frustrasi | Default nonaktif sampai ada bukti. Cooldown dan hysteresis. Pengguna dapat mematikan |
| Klien yang dimodifikasi memalsukan metadata | Validasi ulang di server. Sinyal integritas sebagai risiko. On-device tidak pernah memutuskan acceptance |
| Double credit | Unique reference per Production Unit. Transaksi atomik. Uji idempotensi |
| Privasi orang sekitar | Aturan adegan terlarang. Peringatan. Review. Tidak mengklaim redaksi sempurna |
| Biaya GPU | Anggaran per proyek. Frame sampling. Pemrosesan hanya setelah validasi teknis lolos |
| Duplikasi domain dengan Marketplace | Gate C0. Peta tabel. Larangan tabel paralel |

---

## 13. Keputusan owner yang masih terbuka

Lihat ADR-0005: **OD-C1** (protokol evaluasi internal), **OD-C2** (akun store dan ID app), **OD-C4** (host GPU), **OD-C5** (usia minimum dan adegan terlarang per negara), **OD-C6** (kebijakan audio).
OD-C3 sudah diputuskan pada 2026-12-28: dasar satuan bayar mengikuti `price_basis` tiap Work Order.

## 14. Riwayat versi

| Versi | Tanggal | Perubahan |
|---|---|---|
| 1.0 | 2026-12-27 | Baseline awal dari arsitektur owner v1.0, direkonsiliasi dengan repo commit `4ba98e6` |
