# Changelog BelloNime Android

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
