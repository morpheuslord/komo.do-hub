import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/vault.dart';

/// The vault, overridden in tests with an in-memory store.
final vaultProvider = Provider<Vault>((ref) => Vault(SecureKeyValueStore()));

/// Preferences the person sets in Settings.
@immutable
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.refreshSeconds = 10,
    this.appLock = false,
    this.lockAfterSeconds = 60,
    this.screenPrivacy = true,
    this.liveUpdates = true,
  });

  final ThemeMode themeMode;

  /// How often open screens refresh. 0 turns automatic refresh off.
  final int refreshSeconds;

  /// Ask for the fingerprint, face or device PIN to open the app.
  final bool appLock;

  /// Lock again after the app was in the background this long.
  final int lockAfterSeconds;

  /// Hide the app in the recent apps view and block screenshots.
  final bool screenPrivacy;

  /// Keep a websocket open for live Updates.
  final bool liveUpdates;

  AppSettings copyWith({
    ThemeMode? themeMode,
    int? refreshSeconds,
    bool? appLock,
    int? lockAfterSeconds,
    bool? screenPrivacy,
    bool? liveUpdates,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        refreshSeconds: refreshSeconds ?? this.refreshSeconds,
        appLock: appLock ?? this.appLock,
        lockAfterSeconds: lockAfterSeconds ?? this.lockAfterSeconds,
        screenPrivacy: screenPrivacy ?? this.screenPrivacy,
        liveUpdates: liveUpdates ?? this.liveUpdates,
      );

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode.name,
        'refreshSeconds': refreshSeconds,
        'appLock': appLock,
        'lockAfterSeconds': lockAfterSeconds,
        'screenPrivacy': screenPrivacy,
        'liveUpdates': liveUpdates,
      };

  static AppSettings fromJson(Map<String, dynamic> j) => AppSettings(
        themeMode: ThemeMode.values.firstWhere((m) => m.name == j['themeMode'], orElse: () => ThemeMode.system),
        refreshSeconds: (j['refreshSeconds'] as num?)?.toInt() ?? 10,
        appLock: j['appLock'] as bool? ?? false,
        lockAfterSeconds: (j['lockAfterSeconds'] as num?)?.toInt() ?? 60,
        screenPrivacy: j['screenPrivacy'] as bool? ?? true,
        liveUpdates: j['liveUpdates'] as bool? ?? true,
      );
}

/// Settings, loaded from the vault before the first frame (see main.dart).
final initialSettingsProvider = Provider<AppSettings>((ref) => const AppSettings());

class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.read(initialSettingsProvider);

  Future<void> update(AppSettings Function(AppSettings) change) async {
    state = change(state);
    await ref.read(vaultProvider).saveSettings(state.toJson());
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(SettingsController.new);
