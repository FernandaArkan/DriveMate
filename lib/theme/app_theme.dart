import 'package:flutter/material.dart';

// ==========================================
// TEMA & PENGATURAN WARNA TERPUSAT (GLOBAL)
// ==========================================
// File ini adalah pusat pengaturan warna utama aplikasi DriveMate.
// Mengubah nilai warna di sini akan langsung memengaruhi seluruh halaman
// yang menggunakan variabel AppTheme.*, yaitu:
// - DriveMateApp & MainNavigation (lib/main.dart)
// - SplashPage (lib/pages/splash_page.dart)
// - LoginPage (lib/pages/login_page.dart)
// - RegisterPage (lib/pages/register_page.dart)
// - HomePage / Dashboard (lib/pages/home_page.dart)
// - VehiclesPage / Kendaraan (lib/pages/vehicles_page.dart)
// - TripsPage / Perjalanan (lib/pages/trips_page.dart)
// - AiPage / Asisten AI (lib/pages/ai_page.dart)
// - ProfilePage / Profil (lib/pages/profile_page.dart)
// - ServiceHistoryPage / Service (lib/pages/service_history_page.dart)
// - AddServicePage / Tambah Servis (lib/pages/add_service_page.dart)
// - NotificationsPage / Notifikasi (lib/pages/notifications_page.dart)
// - SettingsPage / Pengaturan (lib/pages/settings_page.dart)
// - ActivityHistoryPage / Riwayat Aktivitas (lib/pages/activity_history_page.dart)
// - FeedbackPage / Masukan (lib/pages/feedback_page.dart)
// - GamePage / Mini Game 2D (lib/pages/game_page.dart)
// - Widget pendukung: AppLockOverlay, DynamicCompassWidget, SectionHeader, VehicleFormDialog
class AppTheme {
  AppTheme._();

  // WARNA BACKGROUND UTAMA (GLOBAL)
  // Digunakan sebagai background Scaffold pada: HomePage, VehiclesPage, TripsPage,
  // AiPage, ProfilePage, ServiceHistoryPage, AddServicePage, NotificationsPage,
  // SettingsPage, ActivityHistoryPage, FeedbackPage, dan MainNavigation.
  static const background = Color(0xFFF4F7FD);

  // WARNA PERMUKAAN / CARD & BOTTOM NAVIGATION GLOBAL
  // Digunakan pada colorScheme.surface dan navigationBarTheme.
  static const surface = Color(0xFFFFFFFF);

  // WARNA GELAP AKSEN (NAVY)
  // Digunakan pada tab aktif Riwayat Servis, chip kendaraan terpilih, tombol verifikasi,
  // serta bayangan (shadow) card di berbagai halaman.
  static const navy = Color(0xFF142B50);

  // WARNA UTAMA APLIKASI (PRIMARY / TOMBOL UTAMA / ICON AKTIF)
  // Ganti nilai hex di bawah ini untuk mengubah warna utama di semua halaman
  // (tombol FilledButton, icon aktif BottomNavigation, border fokus input, dsb.).
  static const primary = Color(0xFF1683F8);

  // WARNA AKSEN SEKUNDER (CYAN)
  // Digunakan pada icon logo Splash/Login/AppLock, link teks, statistik Home,
  // dan tombol aksi SectionHeader.
  static const cyan = Color(0xFF35C8F2);

  // WARNA TEKS JUDUL & TEKS UTAMA (GLOBAL)
  // Digunakan untuk teks judul AppBar, heading halaman, dan isi teks utama.
  static const textPrimary = Color(0xFF17233B);

  // WARNA TEKS SUBJUDUL / LABEL / ICON TIDAK AKTIF (GLOBAL)
  // Digunakan untuk keterangan, hint input, subjudul, dan icon sekunder.
  static const textSecondary = Color(0xFF7D8AA3);

  // WARNA STATUS SUKSES / SEHAT / TERVERIFIKASI
  // Digunakan pada badge status kendaraan, status blockchain valid, tombol selesai, dan SnackBar sukses.
  static const success = Color(0xFF20B486);

  // WARNA STATUS PERINGATAN (WARNING)
  // Digunakan pada indikator menunggu, pajak, status GPS/sensor, dan obstacle game.
  static const warning = Color(0xFFFFA53D);

  // WARNA STATUS BAHAYA / ERROR / HAPUS / LOGOUT
  // Digunakan pada tombol hapus, tombol keluar (logout), error validasi, dan status gagal.
  static const danger = Color(0xFFE65365);

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      // WARNA BACKGROUND SCAFFOLD GLOBAL (TEMA)
      scaffoldBackgroundColor: background,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primary,
        brightness: Brightness.light,
        surface: surface,
      ),
      fontFamily: 'Roboto',
      // WARNA APPBAR GLOBAL (TEMA)
      // Digunakan oleh seluruh halaman yang memakai AppBar default (AiPage, ServiceHistoryPage,
      // AddServicePage, NotificationsPage, SettingsPage, ActivityHistoryPage, FeedbackPage).
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        foregroundColor: textPrimary,
        elevation: 0,
      ),
      // WARNA BOTTOM NAVIGATION GLOBAL (TEMA)
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: primary.withValues(alpha: 0.12),
        height: 72,
        labelTextStyle:
            WidgetStateProperty.resolveWith((states) {
          return TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: states.contains(WidgetState.selected)
                ? primary
                : textSecondary,
          );
        }),
        iconTheme:
            WidgetStateProperty.resolveWith((states) {
          return IconThemeData(
            color: states.contains(WidgetState.selected)
                ? primary
                : textSecondary,
          );
        }),
      ),
    );
  }
}