# Changelog

---

## Hyper Charging+ v2.1.4-viva (Redmi Note 11 Pro 4G Edition)

Isolasi mode USB PC (ADB / Mirroring / Audio) dari charger 67W serta perbaikan crash pop-up Companion APK.

### Perbaikan Utama:
- **Isolasi USB PC / ADB (`service.sh`)**:
  - Membedakan sumber daya `AC_CHARGER` (Wall Charger / PD / Mi Turbo) vs `USB_PC` (SDP / CDP melalui `ac/online`, `usb/real_type`, `usb/type`, dan `dumpsys battery`).
  - Saat terhubung ke PC (`USB_PC`), mesin 67W, penulisan `sysfs` arus tinggi, dan `input_suspend` dinonaktifkan sepenuhnya agar koneksi ADB, mirroring, dan audio ke PC tetap stabil tanpa putus-nyambung.
  - Menampilkan notifikasi pasif `"USB Connected — ADB / Data"` dengan polling ringan 5 detik.
- **Fix Pop-Up "Hyper Charging+ keeps stopping" (`ChargeNotificationService.java` & `service.sh`)**:
  - Menghapus `am start-foreground-service --es mode "DISCONNECTED"` pada `stop_notification_service()` dan menggantinya langsung dengan `am stopservice`.
  - Menjamin `startForeground()` selalu dipanggil sebelum `stopSelf()` pada setiap perintah stop/disconnect agar tidak memicu `ForegroundServiceDidNotStartInTimeException`.
  - Menambahkan flag `Context.RECEIVER_EXPORTED` untuk registrasi `BroadcastReceiver` di Android 13/14+.

---

## Hyper Charging+ v2.1.3-viva (Redmi Note 11 Pro 4G Edition)

Perbaikan kecepatan pengisian 67W Turbo Charge & penyempurnaan kurva arus berdasarkan persentase baterai.

### Perbaikan Utama:
- **Fix Penyebab Cas Lambat**:
  - Menghapus node input charger (`usb/current_max`, `ac/current_max`, `input_current_limit`, `batt_tune_input_charge_current`) dari `apply_current()` agar negosiasi 67W Mi Turbo Charge / Charge Pump tidak ter-reset atau terkena failsafe driver PMIC.
  - Menambahkan `system_temp_level` ke daftar pembersihan thermal per-loop agar `mi_thermald` tidak membatasi arus secara diam-diam.
  - Memperbaiki batas deteksi satuan `current_now` (`< 20000`) untuk pembacaan arus > 10A.
- **Kurva Persentase Baterai & Termal 67W Baru (Battery-Side)**:
  - **0% – 49%**: maks **11.5A** (67W Peak CC)
  - **50% – 69%**: maks **9.0A** (Mid CC)
  - **70% – 79%**: maks **7.2A** (Late CC)
  - **80% – 89%**: maks **5.5A** (Early CV)
  - **90% – 94%**: maks **4.0A** (Mid CV)
  - **95% – 98%**: maks **2.5A** (Late CV)
  - **99% – 100%**: maks **1.2A** (Trickle)
  - Thermal Ladder disesuaikan (`<41°C` 11.5A, `41–43°C` 8.5A, `43–44.5°C` 6.5A, `44.5–46°C` 4.8A, `46–47.5°C` 3.0A, `47.5–48°C` 1.5A).

---

## Hyper Charging+ v2.1.2-viva (Redmi Note 11 Pro 4G Edition)

Pembaruan stabilitas, efisiensi CPU/IPC (zero-fork optimization), keamanan komponen APK, dan penyempurnaan UX notifikasi.

### Perbaikan & Optimasi:
- **Zero-Fork Optimization (`service.sh`)**:
  - Probe node `sysfs` yang tersedia sekali saat startup (`EXISTING_CURRENT_NODES`, `EXISTING_THERMAL_NODES`, `EXISTING_ONLINE_NODES`, `EXISTING_CABLE_NODES`).
  - Mengganti `cat` dengan shell builtin `read` serta `grep` daftar game dengan `case` builtin.
- **Stabilitas & Keamanan Logika Charging**:
  - Validasi silang `RECHARGE_THRESHOLD` vs `MAX_CHARGE_LIMIT` dan `RESTORE_TEMP` vs `MAX_TEMP_CUTOFF` untuk mencegah *micro-cycling*.
  - Menyertakan `mtk-master-charger/online` dan `charger/online` pada sanity check arus negatif agar tidak terjadi *false-disconnect* saat bypass/full.
  - Menegakkan batas aman `BYPASS_MAX_SECONDS` (4 jam) dan mengganti `sleep` desimal ke integer.
  - Fallback log ke `/data/adb/hypercharge/hyper_charge.log` saat `/sdcard/Android` belum siap (FBE).
- **Companion APK & Notifikasi**:
  - Throttle pengiriman intent `am start-foreground-service` pada seluruh mode (`NORMAL`, `GAME`, `FULL`, `OVERHEAT`).
  - Menambahkan mode notifikasi `OVERHEAT` dan memperjelas label timer Game Bypass (`Bypass limit: ...`).
  - Mengamankan `CommandReceiver` dan `ChargeNotificationService` dengan `android:exported="false"`, serta menetralkan `BootReceiver` untuk mencegah notifikasi hantu saat modul di-disable.

---

## Hyper Charging+ v2.1.1-viva (Redmi Note 11 Pro 4G Edition)

Pembaruan penyempurnaan fitur auto-update in-app Magisk, pembersihan notifikasi saat cabut charger, serta kenaikan plafon termal 67W Turbo Charge.

### Fitur Baru & Perbaikan Kritis:
- **Magisk In-App Auto-Update Terintegrasi**:
  - Penambahan metadata `updateJson` resmi yang terhubung ke repositori publik `ajwan14/Hyper-Charging-Release`.
  - Notifikasi dan tombol **Update** langsung muncul otomatis di aplikasi Magisk jika ada rilis versi baru.
- **Pembersihan Notifikasi Instan Saat Cabut Charger**:
  - Memperbaiki bug deteksi kabel yang sebelumnya membaca `/sys/class/power_supply/battery/present` (selalu 1 pada semua HP).
  - Menambahkan listener event Android OS `ACTION_POWER_DISCONNECTED` langsung di dalam companion APK Java (`ChargeNotificationService.java`). Notifikasi langsung lenyap seketika (1 milidetik) begitu kabel dicabut.
  - Memperbaiki deteksi arus pemakaian baterai (*discharging*) agar tidak terbaca sebagai arus pengisian.
- **Plafon Kecepatan 67W Turbo Charge Dinaikkan (6.5A Output)**:
  - Ambang batas kecepatan puncak Turbo dinaikkan dari 38.0°C ke **41.0°C** dengan batas arus hingga **6500mA (6.5A)**.
  - Pengisian daya jauh lebih cepat dan tidak mudah turun ke kecepatan rendah di suhu ruangan tropis.
  - Enforcer loop dipercepat ke 1.2 detik untuk mencegah daemon Xiaomi `mi_thermald` membatasi arus cas secara diam-diam.
  - Penambahan properti performa `persist.vendor.quickcharge=1` dan `ro.vendor.charging.boost=true`.
- **Optimalisasi Notifikasi MIUI / HyperOS**:
  - Target SDK companion APK disesuaikan ke API 33 untuk memotong batasan background execution Android 14/15.
  - Ikon notifikasi menggunakan aset PNG multi-density (`R.mipmap.ic_launcher`) yang kompatibel 100% dengan SystemUI semua ROM.
  - Channel notifikasi diatur ke `IMPORTANCE_DEFAULT` + `PRIORITY_HIGH` agar tidak dilipat/disembunyikan oleh HyperOS ke folder "Notifikasi Tidak Penting".

---

## Hyper Charging+ v2.1-viva (Redmi Note 11 Pro 4G Edition)

Pembaruan khusus yang dirancang dan disempurnakan untuk **Xiaomi Redmi Note 11 Pro 4G (`viva`, Helio G96 MT6781, 5000mAh, 67W Xiaomi Turbo Charge)**.

### Perbaikan Kritis & Optimasi
- **Mengatasi Cas Lambat (67W Restored)**: Menghilangkan target arus 12.65A yang memicu failsafe driver MediaTek ke 1A. Menerapkan profil arus 67W Xiaomi terukur (6.2A max) melalui jalur MediaTek MTK (`/proc/mtk_battery_cmd/current_cmd`, `fast_charge`, dan pelepasan limit thermal Xiaomi).
- **Notifikasi Stuck & Palsu Teratasi**: Layanan APK `com.hypercharge.service` otomatis dihentikan total (`am stopservice`) saat charger dicabut. Notifikasi langsung hilang bersih dari status bar.
- **Eliminasi Total Battery Drain (0% Idle Standby)**: Saat tidak dicas, loop tidur diperpanjang ke 10 detik, *dumpsys* dimatikan, dan subshell enforcer 0.3s dihapus total. CPU dapat memasuki Deep Sleep 100%.
- **Penamaan File Magisk Standar**: Mengubah semua nama file utama ke huruf kecil resmi (`customize.sh`, `module.prop`, `service.sh`) agar terdeteksi sempurna di filesystem Linux/Android ext4.
- **Proteksi Baterai Anti Micro-Cycling**: Menambahkan batas histeresis pengisian (setelah penuh, tidak akan mengecas lagi hingga kapasitas turun ke 94%), melindungi kesehatan sel baterai jangka panjang.
- **Kompatibilitas Universal**: Menambahkan dukungan otomatis untuk Magisk, KernelSU, dan APatch pada `update-binary` dan permission installer.
- **File Konfigurasi Pengguna**: Menambahkan `/data/adb/hypercharge/config.prop` untuk kustomisasi batas charge dan batas suhu tanpa harus mengedit kode script.

---

## Hyper Charging+ v2.0
...
