import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../systems/core/system_profile.dart';
import '../api/credentials.dart';
import '../models/profile.dart';

/// Key-value storage for everything the app keeps on the device.
///
/// On Android this is [FlutterSecureStorage]: values are encrypted with a key
/// held in the Android Keystore, and the app opts out of backups so nothing
/// leaves the device.
abstract class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<void> deleteAll();
}

class SecureKeyValueStore implements KeyValueStore {
  SecureKeyValueStore()
    : _storage = const FlutterSecureStorage(aOptions: AndroidOptions(storageNamespace: 'rack_hub_vault'));

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<void> deleteAll() => _storage.deleteAll();
}

/// In-memory store for tests.
class MemoryKeyValueStore implements KeyValueStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;

  @override
  Future<void> delete(String key) async => data.remove(key);

  @override
  Future<void> deleteAll() async => data.clear();
}

/// Profiles, credentials and settings, all kept in the [KeyValueStore].
class Vault {
  Vault(this._store);

  final KeyValueStore _store;

  static const _profilesKey = 'profiles.v1';
  static const _activeKey = 'profiles.active';
  static const _settingsKey = 'settings.v1';
  static String _credKey(String id) => 'credentials.$id';

  Future<List<ServerProfile>> profiles() async {
    final raw = await _store.read(_profilesKey);
    if (raw == null) return [];
    try {
      return [for (final p in jsonDecode(raw) as List) ?_profile(p)];
    } catch (_) {
      return [];
    }
  }

  /// One that can't be read doesn't take the others with it.
  static ServerProfile? _profile(Object? json) {
    try {
      return ServerProfile.fromJson(Map<String, dynamic>.from(json as Map));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveProfiles(List<ServerProfile> profiles) =>
      _store.write(_profilesKey, jsonEncode([for (final p in profiles) p.toJson()]));

  Future<void> upsertProfile(ServerProfile profile) async {
    final list = await profiles();
    final i = list.indexWhere((p) => p.id == profile.id);
    if (i >= 0) {
      list[i] = profile;
    } else {
      list.add(profile);
    }
    await saveProfiles(list);
  }

  Future<void> removeProfile(String id) async {
    final list = await profiles()
      ..removeWhere((p) => p.id == id);
    await saveProfiles(list);
    await _store.delete(_credKey(id));
    if (await activeProfileId() == id) await _store.delete(_activeKey);
  }

  Future<String?> activeProfileId() => _store.read(_activeKey);

  Future<void> setActiveProfile(String? id) async {
    if (id == null) {
      await _store.delete(_activeKey);
    } else {
      await _store.write(_activeKey, id);
    }
  }

  Future<Credentials?> credentials(String profileId) async {
    final raw = await _store.read(_credKey(profileId));
    if (raw == null) return null;
    try {
      return Credentials.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCredentials(String profileId, Credentials c) =>
      _store.write(_credKey(profileId), jsonEncode(c.toJson()));

  Future<void> deleteCredentials(String profileId) => _store.delete(_credKey(profileId));

  static const _systemsKey = 'systems.v1';
  static String _systemKey(String id) => 'system.$id';

  /// The connections to systems other than Komodo.
  Future<List<SystemProfile>> systems() async {
    final raw = await _store.read(_systemsKey);
    if (raw == null) return [];
    try {
      return [for (final p in jsonDecode(raw) as List) ?_readSystem(p)];
    } catch (_) {
      return [];
    }
  }

  /// One that can't be read doesn't take the others along.
  static SystemProfile? _readSystem(Object? json) {
    try {
      return SystemProfile.fromJson(Map<String, dynamic>.from(json! as Map));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSystems(List<SystemProfile> systems) =>
      _store.write(_systemsKey, jsonEncode([for (final p in systems) p.toJson()]));

  Future<void> upsertSystem(SystemProfile profile) async {
    final list = await systems();
    final i = list.indexWhere((p) => p.id == profile.id);
    if (i >= 0) {
      list[i] = profile;
    } else {
      list.add(profile);
    }
    await saveSystems(list);
  }

  Future<void> removeSystem(String id) async {
    await saveSystems(
      await systems()
        ..removeWhere((p) => p.id == id),
    );
    await _store.delete(_systemKey(id));
  }

  Future<SystemCredentials?> systemCredentials(String id) async {
    final raw = await _store.read(_systemKey(id));
    if (raw == null) return null;
    try {
      return SystemCredentials.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSystemCredentials(String id, SystemCredentials c) =>
      _store.write(_systemKey(id), jsonEncode(c.toJson()));

  Future<Map<String, dynamic>> settings() async {
    final raw = await _store.read(_settingsKey);
    if (raw == null) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  Future<void> saveSettings(Map<String, dynamic> settings) => _store.write(_settingsKey, jsonEncode(settings));

  /// Removes every profile, credential and setting.
  Future<void> wipe() => _store.deleteAll();
}
