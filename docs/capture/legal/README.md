# Draf teks aturan Capture per negara

**Status: DRAF. Belum diterbitkan dan belum diperiksa pengacara.** Disusun 2026-12-28 atas permintaan owner. Ini bukan nasihat hukum.

Isi: persetujuan kontributor (`capture_consent`) dan daftar larangan rekam (`capture_prohibited_scenes`) untuk Indonesia (ID),
Malaysia (MY), Singapura (SG), dan Filipina (PH), masing-masing dalam bahasa Inggris dan Indonesia. Teks lengkapnya ada di
`drafts/<negara>/`. Ubah `build_drafts.py`, lalu jalankan `python3 docs/capture/legal/build_drafts.py`; jangan mengubah `drafts/`.

## Yang harus diisi owner

| Penanda | Isi |
|---|---|
| `[[LEGAL_ENTITY_NAME]]`, `[[REGISTERED_ADDRESS]]` | Nama badan hukum dan alamat resmi EgvoX |
| `[[PRIVACY_CONTACT]]` | Email atau kontak khusus privasi |
| `[[MEDIA_STORAGE_LOCATION]]` | Lokasi penyimpanan rekaman, ditetapkan sebelum unggahan dibuka (C5) |
| `[[MY_MALAY_VERSION]]` | Hanya Malaysia: keputusan tentang versi Bahasa Malaysia |
| `[[PH_RETENTION]]` | Hanya Filipina: masa simpan rekaman yang diterima |

Teks yang masih memuat `[[` tidak boleh diterbitkan.

## Usia minimum (OD-C5, keputusan owner)

**Indonesia: 18 tahun, diputuskan owner 2026-12-28.** Usia cakap membuat kontrak masih perlu dipastikan pengacara.

Teks tidak menyebut angka untuk kontributor; aplikasi menampilkan nilai dari konfigurasi negara. Untuk Malaysia, Singapura, dan
Filipina belum ada keputusan; rekomendasinya juga 18 tahun.

| Negara | Dasar yang dibaca |
|---|---|
| Indonesia | Anak adalah orang di bawah 18 tahun menurut UU 13/2003 Pasal 1 angka 26 [1] dan PP 33/2026 Pasal 1 angka 21, yang menambahkan "belum menikah" [2]. Data anak memerlukan persetujuan orang tua atau wali [2] |
| Malaysia | Di bawah 18 tahun tidak dapat memberi persetujuan data yang sah [3]; usia dewasa 18 tahun [4] |
| Singapura | Anak adalah orang di bawah 18 tahun. Usia 13 sampai 17 dapat menyetujui penggunaan data dengan syarat tertentu [5], jadi 18 adalah pilihan yang lebih hati-hati, bukan batas dari pedoman itu |
| Filipina | Belum ada sumber yang dibaca untuk batas usia. Pengacara perlu memastikan |

Pengacara juga perlu memastikan usia cakap membuat kontrak di Indonesia (KUHPerdata Pasal 330) dan Singapura. Sumber yang dibaca tidak menjawabnya.

Larangan merekam siapa pun di bawah 18 tahun adalah aturan produk yang diusulkan, lebih ketat daripada hukum di sebagian negara.

## Hal yang dapat menghalangi peluncuran

1. **Filipina, masa simpan.** NPC Circular 2025-01 bagian 4.F.2 menyebut 30 hari untuk rekaman pihak selain penegak hukum, "or as may be
   provided for in other laws" [6]. Definisi perangkatnya mencakup ponsel yang dipakai di badan. Ini berbenturan dengan rekaman yang
   dilisensikan kepada klien. Jangan buka Filipina sebelum ada jawaban pengacara.
2. **Malaysia, bahasa.** Pemberitahuan harus tersedia dalam Bahasa Malaysia dan Inggris [3]. Capture baru mendukung Inggris dan Indonesia.
3. **Indonesia, tempat umum.** UU 27/2022 Pasal 17 membatasi alat perekam visual yang dipasang di tempat umum untuk keamanan, pencegahan
   bencana, atau lalu lintas [7]. Belum jelas apakah ponsel yang dipakai di badan termasuk. Draf membatasi rekaman di tempat umum.
4. **Indonesia, KUHP.** Teks Pasal 258 dan 259 yang dibaca belum memuat perubahan oleh UU 1/2026 [8]. Periksa versi terbaru.
5. **Negara selain Indonesia** belum mempunyai konfigurasi negara di Egvox DB.

## Janji dalam teks yang harus sanggup dijalankan EgvoX

- Indonesia: menghentikan pemrosesan setelah penarikan, menjawab akses dan perbaikan, serta memberi tahu kegagalan data, semuanya dalam 3 x 24 jam.
- Memberi tahu klien saat kontributor menarik persetujuan. Belum ada alur otomatis untuk ini.
- Keputusan penolakan diambil manusia. Rekaman tidak dipakai untuk mengenali orang dari wajah atau suara.
- Pelatihan AI hanya bila ketentuan Work Order atau proyek mengizinkan.
- Masa simpan mengikuti `retention_policies` di Egvox DB per 2026-12-28: `rejected_media` 30 hari, `superseded_media` 365 hari lalu ditinjau,
  `rights_evidence` 1.825 hari, `audit_logs` 2.555 hari, `financial_records` 3.650 hari. Bila kebijakan berubah, teks harus diterbitkan ulang.
- Database (Supabase) dan server (Railway) berada di Singapura.

Kebijakan suara (OD-C6) masih terbuka. Teks berlaku untuk kedua pilihan karena merujuk ke aturan suara di layar task.

## Batas pemeriksaan sumber

Dibaca langsung: UU 27/2022 dan PP 33/2026 (salinan tidak resmi; bagian transfer lintas negara dan tanggal berlaku PP tidak terbaca), pedoman PDPC,
aturan pelaksana dan Circular NPC, serta RA 4200. Aturan Malaysia dan lokasi terlindungi di Singapura berasal dari ringkasan firma hukum, polisi, atau
situs hukum, kecuali Act 298 yang dibaca dalam terjemahan. Bagian berikut ditulis dari pengetahuan umum dan belum dicocokkan ke sumber: daftar lengkap hak di
bagian 13 untuk Indonesia, Malaysia, Singapura, dan Filipina; standar transfer dan pemberitahuan pelanggaran Singapura; dan klausul bahasa yang berlaku.

1. https://www.hukumonline.com/klinik/a/usia-minimum-kerja-cl5600/
2. https://pemerintahdigital.id/assets/resources/PP33_2026-PeraturanPelaksanaanUU27_2022_PerlindunganDataPribadi.pdf
3. https://chambers.com/practice-guides/guides/data-protection-privacy-2026/malaysia/law-and-practice
4. https://en.wikipedia.org/wiki/Age_of_Majority_Act_1971
5. https://www.pdpc.gov.sg/-/media/files/pdpc/pdf-files/advisory-guidelines/advisory-guidelines-on-the-pdpa-for-children's-personal-data-in-the-digital-environment_mar24.pdf
6. https://privacy.gov.ph/wp-content/uploads/2025/05/SGD-NPC-Circular-No.-2025-01-Body-Worn-Cameras.pdf
7. https://datacenter.ortax.org/ortax/aturan/show/24963
8. https://pasal.id/peraturan/uu/uu-no-1-tahun-2023/pasal-259
9. https://privacy.gov.ph/wp-content/uploads/2023/06/IRR_RA-10173-as-amended.pdf (hak, penarikan, dan pemberitahuan 72 jam di Filipina)
10. https://accralaw.com/?p=16522 (syarat persetujuan di Filipina)
11. https://issuances-library.senate.gov.ph/sites/default/files/2023-01/RA%204200.pdf (rekaman percakapan pribadi)
12. https://pdpc.gov.sg/-/media/files/pdpc/pdf-files/advisory-guidelines/ag-on-selected-topics/advisory-guidelines-on-the-pdpa-for-selected-topics-(revised-may-2024).pdf (foto, video, penarikan)
13. https://singaporelegaladvice.com/law-articles/protected-area-place-singapore/
14. https://www.moha.gov.my/utama/images/Bahagian%20Keselamatan%20dan%20Ketenteraman%20Awam/AKTA/KLTL/AKTA%20KAWASAN%20LARANGAN%20DAN%20TEMPAT%20LARANGAN%201959.pdf
15. https://chambers.com/articles/excuse-me-do-you-mind-the-illusive-right-of-privacy-in-malaysia (section 509 Penal Code)
