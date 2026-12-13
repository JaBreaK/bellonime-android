# BelloNime Flutter (Android Native)

Aplikasi native **BelloNime** (Android & Windows) — streaming anime (**Samehadaku**, **Otakudesu**, **Sokuja Direct MP4**) dan baca komik/manga/manhwa (**Belloreaper**) dengan desain **minimalist monochrome `Inter`** yang ringan.

## Fitur Utama
- **Multi-Source Portal (`/`):** resume pill otomatis sesuai sumber terakhir, 3 kartu sumber, akses cepat Koleksi.
- **Home (Samehadaku · Otakudesu · Belloreaper):** Top Trending carousel, tab switcher 1 baris (lazy-load + state preservation), genre pills populer di depan, grid poster 2–4 kolom, infinite scroll, & pull-to-refresh.
- **Full-Screen Search (`/search`):** auto-keyboard instan, `SliverAppBar` mengecil mulus saat scroll, tetap inline saat Enter (+ tutup keyboard), riwayat pencarian lokal, & pagination *Muat lebih banyak* untuk Belloreaper.
- **Anime Detail, Watch & Batch:** judul Romaji utama, CTA putih solid (`Ep 1` / auto `Lanjut`), hybrid player (`video_player`/`chewie` untuk direct stream + `flutter_inappwebview` dengan fullscreen landscape & popup blocker untuk iframe embed), wakelock, bottom sheet Server (`unknown` → `Auto`, highlight aktif `✓`) & Download (segmented format tabs).
- **Manga Detail & Reader:** Shinigami API v1 direct dari HP (`limit`/`offset`, cursor chapter `limit=2000` untuk komik ribuan chapter, `/taxonomy/list?type=genre`), immersive fullscreen reader, mode **Webtoon** (vertical virtualized full-res + precache + aspect-ratio lock) & **Paged** (kiri/kanan), pinch-to-zoom, slider halaman, drawer chapter dengan search, & auto-resume halaman terakhir.
- **Koleksi:** tab **Riwayat** (1 kartu terbaru per seri, swipe-to-delete, cover & judul manga asli) & **Bookmark** (grid poster), filter sumber, konfirmasi hapus 2-klik.

## Build Lokal
### Android
```bash
bash scripts/setup_android.sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

### Windows (x64)
```powershell
.\scripts\build_windows.ps1 -PackageZip
```

Semua sumber (**Samehadaku**, **Otakudesu**, dan **Belloreaper**) kini diproses langsung di dalam aplikasi tanpa server backend eksternal, lengkap dengan auto-fallback DNS-over-HTTPS (`1.1.1.1` / `8.8.8.8`) dan pembaruan domain otomatis dari `config/sources.json`.

## GitHub Actions
Setiap push ke `main` otomatis menjalankan `flutter analyze`, `flutter test`, dan menghasilkan artifact **`bellonime-android-apks`**:
- `app-arm64-v8a-release.apk` *(direkomendasikan untuk mayoritas HP Android modern)*
- `app-armeabi-v7a-release.apk` *(untuk HP Android 32-bit lama)*
- `app-release.apk` *(universal)*

Push tag `v*` (mis. `v1.0.0`) akan otomatis membuat **GitHub Release** beserta file APK.
