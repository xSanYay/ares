import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

enum AgentAvatarPickStatus { selected, cancelled, invalid }

class AgentAvatarSelection {
  const AgentAvatarSelection._(this.status, this.bytes);

  const AgentAvatarSelection.selected(Uint8List bytes)
    : this._(AgentAvatarPickStatus.selected, bytes);
  const AgentAvatarSelection.cancelled()
    : this._(AgentAvatarPickStatus.cancelled, null);
  const AgentAvatarSelection.invalid()
    : this._(AgentAvatarPickStatus.invalid, null);

  final AgentAvatarPickStatus status;
  final Uint8List? bytes;
}

/// Device-local, gateway/profile-scoped avatar images.
///
/// Only PNG images are accepted, and the original bytes are written unchanged
/// so transparent pixels and color data survive a save/load cycle.
class AgentAvatarStore extends ChangeNotifier {
  AgentAvatarStore({required this.gatewayIdentity});

  static const int maxImageBytes = 8 * 1024 * 1024;
  static const int _maxDimension = 4096;
  static const int _maxPixels = 12 * 1000 * 1000;

  final String gatewayIdentity;
  bool _disposed = false;

  String _key(String profile) {
    final gateway = gatewayIdentity.trim();
    final normalizedProfile = profile.trim();
    if (gateway.isEmpty || gateway.length > 4096) {
      throw ArgumentError.value(gatewayIdentity, 'gatewayIdentity');
    }
    if (normalizedProfile.isEmpty || normalizedProfile.length > 256) {
      throw ArgumentError.value(profile, 'profile');
    }
    return sha256
        .convert(utf8.encode(jsonEncode([gateway, normalizedProfile])))
        .toString();
  }

  Future<Directory> _directory() async {
    final root = await getApplicationSupportDirectory();
    final directory = Directory(
      '${root.path}${Platform.pathSeparator}agent_avatars',
    );
    await directory.create(recursive: true);
    return directory;
  }

  Future<File> _file(String profile) async => File(
    '${(await _directory()).path}${Platform.pathSeparator}${_key(profile)}.png',
  );

  /// Returns the saved PNG bytes, or null when this profile has no valid image.
  Future<Uint8List?> read(String profile) async {
    final file = await _file(profile);
    if (!await file.exists()) return null;
    final length = await file.length();
    if (length <= 0 || length > maxImageBytes) {
      await _removeIfExists(file);
      return null;
    }
    final bytes = await file.readAsBytes();
    if (!_validPng(bytes)) {
      await _removeIfExists(file);
      return null;
    }
    return bytes;
  }

  /// Opens the system image picker and stores the selected PNG unchanged.
  /// Returns false when the user cancels or the selected file is not a safe PNG.
  Future<bool> pickAndSave(String profile, {ImagePicker? picker}) async {
    final selection = await pickImage(picker: picker);
    if (selection.status != AgentAvatarPickStatus.selected) return false;
    return saveBytes(profile, selection.bytes!);
  }

  /// Picks a bounded PNG and returns it for preview before the caller saves it.
  Future<AgentAvatarSelection> pickImage({ImagePicker? picker}) async {
    final selected = await (picker ?? ImagePicker()).pickImage(
      source: ImageSource.gallery,
    );
    if (selected == null) return const AgentAvatarSelection.cancelled();
    final length = await selected.length();
    if (length <= 0 || length > maxImageBytes) {
      return const AgentAvatarSelection.invalid();
    }
    final bytes = await selected.readAsBytes();
    if (bytes.length != length || !_validPng(bytes)) {
      return const AgentAvatarSelection.invalid();
    }
    return AgentAvatarSelection.selected(bytes);
  }

  /// Saves [bytes] exactly as provided after checking PNG bounds and signature.
  Future<bool> saveBytes(String profile, Uint8List bytes) async {
    final key = _key(profile); // Validate before creating any files.
    if (bytes.isEmpty || bytes.length > maxImageBytes || !_validPng(bytes)) {
      return false;
    }
    final directory = await _directory();
    final file = File('${directory.path}${Platform.pathSeparator}$key.png');
    final staging = await directory.createTemp('avatar-');
    try {
      final pending = File('${staging.path}${Platform.pathSeparator}image.png');
      await pending.writeAsBytes(bytes, flush: true);
      await pending.rename(file.path);
    } finally {
      await staging.delete(recursive: true);
    }
    if (!_disposed) notifyListeners();
    return true;
  }

  /// Removes the avatar for [profile] on this gateway only.
  Future<void> reset(String profile) async {
    final file = await _file(profile);
    await _removeIfExists(file);
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static Future<void> _removeIfExists(File file) async {
    if (await file.exists()) await file.delete();
  }

  static bool _validPng(Uint8List bytes) {
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length < 24) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return false;
    }
    // IHDR stores unsigned big-endian dimensions at offsets 16 and 20.
    final data = ByteData.sublistView(bytes);
    final width = data.getUint32(16);
    final height = data.getUint32(20);
    return width > 0 &&
        height > 0 &&
        width <= _maxDimension &&
        height <= _maxDimension &&
        width * height <= _maxPixels;
  }
}
