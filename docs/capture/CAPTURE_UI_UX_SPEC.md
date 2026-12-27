# EgvoX Capture — Spesifikasi UI/UX

**Versi:** 1.0 · 27 Desember 2026 · Lampiran `EGVOX_CAPTURE_MASTER_PRD.md`

**Referensi:**
- Pola interaksi aplikasi kontributor sejenis (contoh publik: Atlas Capture). Yang diadopsi hanya polanya: pilih task →
  baca instruksi → pasang headstrap → rekam dengan panduan → upload → tinjau status → earning.
- Merek, ilustrasi, maskot, copy, dan warna pihak lain **tidak boleh disalin**.
- Identitas visual mengikuti EgvoX (`packages/design-system/tokens.ts`, Master PRD §14.3).

---

## 1. Arah desain

Capture adalah **instrumen lapangan**: tenang, padat informasi, dan dapat dipakai dengan satu tangan di bawah cahaya
luar ruangan. Kesan premium datang dari ketepatan (tipografi, ritme spasi, status yang jelas), bukan dari dekorasi.

### 1.1 Aturan anti-AI-slop (wajib)

| Dilarang | Gantinya |
|---|---|
| Glassmorphism, blur latar berlapis, glow neon | Permukaan solid, border 1px `neutral.300` / `neutral.800` |
| Gradasi pelangi, ungu-biru generik, gradasi pada teks body | Satu gradasi merek EgvoX (lihat §2.3), dipakai terbatas |
| Ikon emoji, ilustrasi 3D generik, maskot | Ikon garis 1.75px konsisten (set ikon yang sama dengan Web PWA), foto contoh framing asli yang hak penggunaannya jelas |
| Kartu bersudut sangat bulat dengan bayangan tebal | Radius 12 (kartu) / 8 (kontrol), bayangan `elevation-1` saja |
| Copy hiperbola ("Revolusioner!", "AI ajaib") | Kata kerja di depan, spesifik: "Rekam ulang segmen 00:42–01:10" |
| Angka palsu, testimoni palsu, "1.000+ kontributor" | Hanya data nyata dari API; bila kosong, empty state jujur |
| Spinner tanpa konteks | Progres bertahap dengan label (mis. "Memverifikasi checksum…") |
| Menyiratkan prediksi AI = keputusan akhir | Label "Saran perangkat" pada semua hasil on-device |

### 1.2 Prinsip

1. Preview kamera dan instruksi task langsung dapat dipahami.
2. Peringatan penting terlihat tanpa menutupi objek target.
3. Prompt suara pendek dan dapat ditindaklanjuti.
4. Status rekam tidak pernah ambigu.
5. Pengguna selalu tahu posisi datanya: lokal, mengunggah, diproses, atau diterima.
6. Dapat dipakai di luar ruangan, dengan satu tangan.

---

## 2. Token visual

### 2.1 Warna (dari `egvoxTokens`)

| Peran | Terang | Gelap (kamera dan mode gelap) |
|---|---|---|
| Brand primer | `teal700 #027F86` | `teal500 #04B8B4` |
| Aksen aksi | `orange600 #FC840E` | `orange600 #FC840E` |
| Sorotan | `yellow500 #FDBA27` (hanya untuk status "perhatian", hemat) | sama |
| Permukaan | `neutral.0 #FFFFFF`, `neutral.100 #F4F8F8` | `neutral.950 #102326`, `neutral.900 #193235` |
| Teks | `neutral.950` / `neutral.600` | `neutral.100` / `neutral.400` |
| Status | `semantic.light.*` | `semantic.dark.*` |

Warna khusus Capture:

- **Merah rekam:** memakai `semantic.danger.solid #B4232F`, hanya untuk indikator REC dan tombol stop.
- **Overlay objek:** visible = `teal500`, missing = `orange600`. Selalu disertai ikon dan label, tidak bergantung pada
  warna saja.

### 2.2 Tipografi dan spasi

- **Huruf:** sama dengan Web PWA (Master PRD §14.3). Android memakai font bundel yang sama; iOS memakai bundel yang sama.
  Fallback: SF Pro / Roboto.
- **Skala:** 12 / 14 / 16 (body) / 20 / 24 / 32. Angka penting (timer, saldo) memakai tabular numerals.
- **Grid:** 4/8 pt. Padding layar 16, jarak antarkartu 12.
- **Target sentuh:** minimal 48dp / 44pt. Tombol rekam 72.

### 2.3 Aturan gradasi (diminta owner, dipakai dengan disiplin)

**Gradasi merek tunggal:**
- Arah 135°, dari `teal700 #027F86` → `teal500 #04B8B4`.
- Aksen akhir opsional `orange600 #FC840E` hanya pada 0–8% ujung (garis aksen), tidak sebagai blok besar.

Gradasi **boleh** dipakai di:
1. Header Home (kartu ringkasan earning dan task aktif): satu permukaan per layar.
2. Tombol primer besar "Mulai rekam" di layar persiapan, dengan teks putih kontras ≥ 4.5:1 pada titik tergelap dan
   terang.
3. Progress bar upload dan pemrosesan (isi bar).
4. Splash screen dan ikon aplikasi.

Gradasi **dilarang** di:
- overlay kamera dan layar rekam (harus solid dan berkontras tinggi);
- teks;
- latar daftar;
- badge status;
- grafik data;
- lebih dari satu permukaan per layar.

Setiap pemakaian gradasi wajib lolos cek kontras di kedua ujungnya.

### 2.4 Gerak

- **Durasi:** 120ms (mikro), 200ms (transisi), 280ms (sheet).
- Hormati pengaturan reduce-motion: transisi instan.
- **Indikator REC:** berdenyut 1Hz; statis bila reduce-motion aktif.

---

## 3. Navigasi

Bottom navigation, lima tab:

1. **Beranda**
2. **Task**
3. **Rekam** (aksi tengah, menonjol, warna aksen)
4. **Produksi**
5. **Pendapatan**

- Profil, perangkat, pengaturan, bantuan, dan logout diakses dari avatar di header Beranda.
- Layar rekam berjalan fullscreen tanpa bottom nav.

---

## 4. Inventaris layar (A–L, mengikuti arsitektur §5.3)

Format setiap layar: **tujuan**, **elemen**, **state** (loading / kosong / error / sukses), dan **sumber data**.

### A. Autentikasi dan onboarding

- **Splash:** logo EgvoX Capture di atas gradasi merek. Tanpa teks promosi.
- **Masuk:** email + password, tombol tampilkan/sembunyikan password, tautan "Lupa password". Error tidak menyalahkan
  pengguna ("Email atau password tidak cocok"). Sumber: Supabase Auth melalui alur yang sama dengan Web.
- **Registrasi perangkat:** dilakukan otomatis setelah login. Bila gagal: error dan tombol coba lagi.
- **Edukasi izin:** kamera, mikrofon (hanya bila task membutuhkan), notifikasi. Setiap izin dijelaskan dalam satu
  kalimat dan diminta tepat sebelum dibutuhkan.
- **Consent rekam dan privasi:** ringkasan aturan orang sekitar, layar, dan dokumen; tautan ke dokumen legal per negara
  (`country_legal_documents`).
- **Tutorial headstrap:** 3 langkah bergambar dengan foto asli (aset berhak pakai). Dapat dilewati, dan dapat dibuka lagi
  dari Bantuan.
- **Uji kompatibilitas perangkat:** daftar periksa kamera/fps/codec/akselerator, hasil lulus/tidak per butir.
- **Kelayakan identitas:** kartu status verifikasi dengan pedoman dokumen per negara (KTP-el / paspor / kartu identitas
  nasional), memakai ulang copy Web.

### B. Beranda

- **Header (gradasi merek):**
  - sapaan;
  - saldo available dan pending (diberi label "Estimasi, belum final" bila pending);
  - task aktif dan sisa waktu reservasi.
- **Kartu, masing-masing hanya tampil bila datanya ada:**
  - antrean upload ("2 menunggu Wi-Fi");
  - hasil QA terbaru;
  - revisi yang diminta;
  - unit diterima minggu ini;
  - pemberitahuan sistem.
- **Empty state:** "Belum ada task untuk Anda. Task muncul setelah Anda menerima undangan proyek." Disertai tombol
  "Lihat status verifikasi" bila verifikasi belum selesai.
- **Sumber:** `/capture/tasks`, `/capture/recordings`, `/capture/earnings/summary`.

### C. Daftar task

- **Kartu task:**
  - judul;
  - kategori dari taxonomy;
  - durasi;
  - perlengkapan (headstrap);
  - lokasi yang diizinkan (negara/kota);
  - tenggat;
  - sisa slot;
  - imbalan per unit beserta basisnya ("per menit diterima"), diformat per mata uang dari minor unit.
- **Filter:** kategori, durasi, perlengkapan. Tidak ada urutan berdasarkan harga di katalog publik; ini daftar privat yang
  layak bagi pengguna.
- **State:** skeleton 3 kartu; empty state jujur; error dengan tombol coba lagi.

### D. Detail task

Bagian (accordion, yang pertama terbuka):

1. Tujuan.
2. Langkah aksi berurutan.
3. Objek wajib, dengan chip dan foto referensi.
4. Yang dilarang (orang lain tanpa consent, layar, dokumen, anak-anak sesuai kebijakan negara/proyek).
5. Pemasangan kamera.
6. Durasi min/maks, resolusi/fps.
7. Kebijakan audio.
8. Kriteria penerimaan.
9. Basis pembayaran.

CTA bawah (sticky): "Ambil task" → reservasi, lalu menjadi "Siapkan rekaman" dengan timer kedaluwarsa reservasi.

### E. Persiapan rekam

- Preview kamera dengan grid horizon.
- Checklist live:
  - izin;
  - storage (GB tersedia vs estimasi);
  - baterai;
  - suhu;
  - jaringan (informasi saja);
  - posisi headstrap ("Pastikan kedua tangan terlihat");
  - pencahayaan;
  - fokus.
- Daftar objek wajib, tercentang saat terdeteksi bila deteksi aktif.
- Tombol "Rekam uji 5 detik" (tidak diunggah).
- CTA primer bergradasi: "Mulai rekam". Nonaktif sampai checklist wajib lolos, dengan alasan yang tertulis jelas.

### F. Rekam cerdas (fullscreen, permukaan gelap solid)

Ikon pada wireframe ditulis `[..]` (ikon garis di implementasi).

```text
┌──────────────────────────────────────────┐
│ ● REC 03:12        Langkah 2/5  [■ Stop] │  ← bar atas solid neutral.950/85%, teks putih
│                                          │
│        [kotak objek: teal + label]       │
│                                          │
│  ┌ Objek target tidak terlihat ┐         │  ← banner orange600 solid, ikon + teks, di tepi atas
│  └ Arahkan kamera ke meja kerja ┘        │     tidak pernah di tengah frame
│                                          │
│ Objek: [ok] obeng [x] komponen [tgn] 2   │  ← chip status bawah, ikon + label
│ Saran perangkat · suara aktif [ikon]     │
└──────────────────────────────────────────┘
```

- Peringatan suhu dan storage muncul sebagai banner di posisi yang sama, dengan prioritas lebih tinggi.
- Stop memerlukan tahan 1 detik untuk mencegah sentuhan tak sengaja; ada juga tombol hardware volume bila diizinkan.
- "Stop darurat" selalu tersedia.
- Tidak ada animasi dekoratif. Overlay mematuhi kontras ≥ 4.5:1 di atas video.

### G. Tinjau rekaman

- Pemutar dengan timeline. Penanda momen: prompt, objek hilang, pemulihan, interupsi.
- Temuan lokal ditampilkan sebagai "Saran perangkat": blur, eksposur, cakupan objek %.
- Status integritas file.
- Pilihan: "Kirim" (primer) dan "Rekam ulang" (sekunder). Membuang rekaman memerlukan konfirmasi.

### H. Pusat upload

- Daftar per rekaman dengan status: Menunggu · Mengunggah (progres bergradasi + byte) · Dijeda (alasan: tidak ada Wi-Fi) ·
  Perlu coba lagi · Verifikasi checksum · Terunggah · Validasi server.
- Pengaturan jaringan: hanya Wi-Fi / seluler diizinkan.
- Riwayat upload.

### I. Status produksi

Timeline vertikal per rekaman:

```text
Validasi media → Pemrosesan → Anotasi → QA → Review manusia → Diterima / Revisi / Ditolak
```

- Setiap langkah memakai ikon dan label teks, plus waktu (UTC dikonversi ke zona waktu pengguna).
- Revisi menampilkan kode alasan yang dapat dibaca manusia, segmen terkait, dan sisa kuota revisi.

### J. Review anotasi (bergantung peran)

Untuk annotator dan QA, layar ini ada di Web PWA (workspace Phase 12 dan Phase 11). Aplikasi Capture hanya menampilkan
tautan bila pengguna memiliki peran tersebut. Ini menghindari duplikasi editor.

### K. Pendapatan

- **Ringkasan:** pending (estimasi, belum final) · approved · available · paid.
- **Daftar unit diterima:** tanggal, task, jumlah unit, nominal; tautan ke keputusan QA.
- **Penyesuaian:** beserta alasannya.
- **Tombol "Tarik dana":** memakai workflow payout yang sudah ada. Syarat ditampilkan dari konfigurasi: verifikasi ID,
  rekening, minimum.
- **Referral:** kartu program referral yang sudah ada.
- **Teks:** tanpa istilah "escrow" atau "e-money".

### L. Profil, perangkat, pengaturan

- **Profil:** status verifikasi.
- **Perangkat:** perangkat terdaftar, dengan tombol "Cabut" pada perangkat lain.
- **Bahasa:** EN/ID.
- **Panduan suara:** on/off dan volume.
- **Jaringan upload.**
- **Penyimpanan:** ruang dipakai staging.
- **Lainnya:** dokumen legal, bantuan (structured clarification, bukan chat), Logout.

---

## 5. Konsol Capture Operations (adm.egvox.com)

Konsol mengikuti layout konsol internal yang sudah ada (sidebar, tabel, slide-over). Tidak ada desain baru.

Modul:

1. Task: daftar, rilis, cabut.
2. Capture Profile: editor JSON berskema dengan pratinjau, publish (immutable).
3. Katalog prompt.
4. Registry model: transisi status memerlukan MFA.
5. Perangkat.
6. Pemrosesan: antrean, retry, dead letter.
7. Antrean review dan kualitas.

Gradasi tidak dipakai di konsol.

---

## 6. Copy dan lokalisasi

- EN dan ID untuk semua string.
- Prompt suara berasal dari katalog berversi. Contoh ID:
  - "Objek target tidak terlihat."
  - "Tunjukkan kedua tangan."
  - "Kamera terlalu gelap."
- Contoh EN:
  - "Target object is not visible."
  - "Show both hands."
  - "Too dark."
- Maksimal sekitar 6 kata per prompt.
- Error dan empty state ditulis dengan kata kerja di depan dan tidak menyalahkan pengguna.

## 7. Aksesibilitas

- TalkBack/VoiceOver memberi label setiap kontrol.
- Status rekam diumumkan.
- Prompt suara juga muncul sebagai teks dan haptik.
- Kontras minimal AA; overlay kamera ≥ 4.5:1.
- Teks dinamis sampai 200% tanpa terpotong. Layar rekam memakai tata letak alternatif.
- Tidak ada informasi yang hanya disampaikan lewat warna.

## 8. Mockup

Mockup statis untuk layar B, D, E, F, H, dan K: `mockups/capture-key-screens.html` (pratinjau: `mockups/capture-key-screens.webp`). Ini adalah ilustrasi tata letak
dengan data contoh berlabel "Contoh", bukan data produksi.
