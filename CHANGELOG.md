# Changelog BelloNime

## v1.9.0
- **Sumber Baru: Sokuja (Direct MP4 HD)**: tertanam 100% native di dalam aplikasi tanpa server eksternal — mendukung streaming `.mp4` langsung per kualitas (`480p`/`720p`/`1080p`) dengan 4 mirror CDN *auto-failover* (`storages.sokuja.id`, `youtube.jantan.net`, `ww.opqrstuvwxyz.uk`, `storages.sokuja.uk`), pencarian JSON bawaan, 90 genre, dan 1-request Home Bundle (`Populer Mingguan`, `Terbaru`, `Ongoing`, `Tamat`).
- **UI Multi-Sumber 4 Tab**: daftar sumber di layar Pencarian kini mendukung scroll horizontal agar rapi di HP layar kecil hingga desktop, serta sinkronisasi domain Sokuja otomatis lewat `config/sources.json`.
- **Player Auto-Failover Direct MP4**: deteksi error `<video>` otomatis di player HTML5 Windows untuk langsung pindah mirror CDN cadangan jika host sibuk.

## v1.8.1
- **Notifikasi Update & Latar Belakang Lebih Andal**: perbaiki bug `JobScheduler` yang sebelumnya ter-reset setiap kali aplikasi dibuka sehingga cek latar belakang per 1 jam sering tertunda, serta tambahkan `setPersisted(true)` + `RECEIVE_BOOT_COMPLETED` agar tetap aktif setelah HP di-restart.
- **Deteksi Update Lebih Cepat**: pangkas cooldown cek pembaruan otomatis dari 12 jam menjadi **30 menit** dan tambahkan pengecekan ringan saat aplikasi di-*resume* dari *recent apps*.

## v1.8.0
- **Dukungan Windows Desktop (x64)**: build native Windows lengkap dengan dark title bar, ikon aplikasi, borderless fullscreen (`F11`/`Esc`), shared WebView2 profile, player HTML5 + `hls.js` untuk stream langsung, kolom baca Webtoon desktop, dan mouse-drag scroll.
- **Samehadaku Turbo**: tambah persistent warm `HeadlessInAppWebView` pool per origin dengan `fetch()` paralel (Windows & Android), jalur cepat native Windows SChannel + gzip (`~460–790ms`), skip round-trip DoH+SNI saat Cloudflare membalas HTTP 403, serta cache HTML 3 menit.
- **Startup Lebih Sigap**: prioritaskan `Home Bundle` 100% sebelum refresh genre latar belakang dan tambah pre-warm Samehadaku dari halaman Portal.
- **Perbaikan Visual Windows GPU**: hilangkan artefak garis/sudut putih `RadialGradient` & RRect `BoxShadow` pada Skia/ANGLE Windows.

## v1.7.0
- **Beranda instan 0ms (Disk SWR Cache)**: snapshot Beranda & daftar genre disimpan lokal sehingga saat aplikasi dibuka ulang atau ganti sumber langsung tampil tanpa skeleton berulang, lalu diperbarui diam-diam di latar belakang.
- **1-Request Home Bundle**: Samehadaku (`Top 10` + `Updates`) dan Otakudesu (`On-Going` + `Tamat`) kini diambil sekaligus dalam **1 request `GET /`** (hemat 50–66% traffic awal) + daftar genre bawaan & cache disk 7 hari.
- **Jaringan & Gambar Turbo**: host DoH dan cookie sesi Cloudflare (`cf_clearance`) kini persisten lintas restart, pre-warm IP DoH saat startup, timeout failover dipangkas (12s → 4.5s), jeda SNI fragmentation dipangkas (8ms → 3ms), dan `HttpOverrides` DoH+SNI otomatis agar poster Samehadaku/Otakudesu ikut mulus menembus DPI ISP.
- **Anti-Stall & Anti-Jank**: parsing HTML berat (>16 KB) dipindah ke *background isolate* (`compute`), hilangkan waterfall AJAX/detail ganda saat buka episode, tambah cache RAM untuk halaman berpaginasi/detail manga/chapter/URL server, pre-resolve URL server episode berikutnya, tunda & batasi cek notifikasi bookmark (cooldown 30 menit + tanpa WebView fallback di latar belakang), serta ringankan ticker animasi skeleton & blur Floating Dock.

## v1.6.1
- Perbaiki akses langsung Samehadaku dari HP dengan 3-lapis jaringan otomatis: header Chrome lengkap, DoH (`1.1.1.1`/`8.8.8.8`) + **TLS ClientHello SNI Fragmentation** untuk tembus DPI SNI ISP Indonesia, serta fallback **Chromium Android HeadlessInAppWebView** untuk tembus Cloudflare 403 / JS challenge + simpan cookie `cf_clearance`.
- Hilangkan redirect 301 pada halaman pertama Samehadaku agar lebih cepat dimuat.

## v1.6.0
- Backend 100% tertanam di dalam aplikasi — Samehadaku, Otakudesu, dan Belloreaper kini langsung diproses secara native di HP tanpa bergantung pada server Vercel.
- Auto-fallback DNS-over-HTTPS (Cloudflare `1.1.1.1` / Google `8.8.8.8`) bawaan untuk otomatis menembus blokir DNS operator.
- Sinkronisasi domain sumber otomatis dari `config/sources.json` agar aplikasi tetap jalan meski situs sumber berganti domain.

## v1.5.1
- Floating Dock kini ramping (*icon-only* di tengah) dengan efek kaca blur (*frosted glass*) & ikon sumber berwarna aksen seperti di web.
- Fisika animasi *spring* di Floating Dock: *sliding circular bubble* elastis antar tab, *capsule spring bounce*, *icon spring pop*, dan *touch magnetic nudge* halus di GPU.

## v1.5.0
- Notifikasi HP native & tombol lonceng notifikasi di pojok kanan atas Beranda untuk episode/chapter terbaru yang di-bookmark dan pembaruan aplikasi terbaru (berjalan di foreground & latar belakang).
- Progress tontonan (detik + progress bar) dan bacaan (halaman + progress bar) sekarang muncul di setiap kartu daftar episode & chapter seperti di Riwayat.
- Perbaiki tipografi halaman Detail Anime & Komik, sejajarkan teks kotak pencarian episode/chapter, dan bersihkan sisa titik warna.

## v1.4.1
- Perbaiki video player agar tidak reload saat masuk maupun keluar fullscreen.
- Dukungan layar penuh hingga area poni/kamera (`LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS` / `shortEdges`) tanpa bar hitam & bebas flicker di Belloreaper Reader.
- Hapus indikator halaman (`9/19`) saat fullscreen dan hapus tombol mode Webtoon/Halaman agar pengalaman baca lebih bersih.
- Floating Dock tetap tampil stabil tanpa auto-hide saat scroll.
- Rapikan tipografi dialog pembaruan aplikasi, tambahkan Catatan Perubahan (Changelog), dan hapus pengaturan Custom API di Setelan.

## v1.4.0
- Seluruh banner notifikasi, status offline, tombol Urungkan (Undo), dan hitung mundur Auto-Next dipindah ke pojok kanan atas.
- Auto-hide Floating Dock saat scroll ke bawah & otomatis muncul saat scroll ke atas.
- Long-press poster untuk bookmark instan, Auto-Next episode 5 detik, Auto-Scroll Webtoon (1×/1.5×/2×), prefetch episode/chapter, dan deteksi offline + auto-retry.

## v1.3.0
- In-App Auto-Update langsung dari GitHub Releases dengan deteksi CPU (`arm64-v8a` / `armeabi-v7a`) dan installer APK native Android.

## v1.2.2
- Gabungkan tombol Ganti Sumber ke dalam Floating Dock di samping kiri Cari.
- Samakan bentuk curve pil genre & filter, hapus titik warna dekoratif, serta default kualitas `1080p` (otomatis `720p` di Otakudesu).
- Server video otomatis + auto-failover (termasuk anime lama & soft-404) serta simpan detik tontonan di riwayat.
