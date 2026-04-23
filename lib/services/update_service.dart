import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../config/api_config.dart';

/// Service for checking and applying app updates
class UpdateService {
  static final UpdateService _instance = UpdateService._internal();
  factory UpdateService() => _instance;
  UpdateService._internal();

  // Current app version (should match pubspec.yaml)
  static const String currentVersion = '2.1.9';
  static const int buildNumber = 1;

  /// Check for updates from server
  Future<UpdateInfo?> checkForUpdates() async {
    try {
      final platform = _getPlatform();
      final response = await http.get(
        Uri.parse(
          '${ApiConfig.baseUrl}/update/check?version=$currentVersion&build=$buildNumber&platform=$platform',
        ),
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return UpdateInfo.fromJson(data);
        }
      }
    } catch (e) {
      print('[UpdateService] Error checking for updates: $e');
    }
    return null;
  }

  /// Get current platform string
  String _getPlatform() {
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    return 'windows';
  }

  /// Download and install update
  Future<bool> downloadAndInstall(String downloadUrl, {
    Function(double)? onProgress,
  }) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final fileName = downloadUrl.split('/').last;
      final filePath = '${tempDir.path}/$fileName';

      print('[UpdateService] Downloading update to: $filePath');

      // Download file with progress
      final request = http.Request('GET', Uri.parse(downloadUrl));
      final response = await http.Client().send(request);

      final contentLength = response.contentLength ?? 0;
      int receivedBytes = 0;
      final bytes = <int>[];

      await for (final chunk in response.stream) {
        bytes.addAll(chunk);
        receivedBytes += chunk.length;
        if (contentLength > 0 && onProgress != null) {
          onProgress(receivedBytes / contentLength);
        }
      }

      // Write to file
      final file = File(filePath);
      await file.writeAsBytes(bytes);

      print('[UpdateService] Download complete: $filePath');

      // Launch installer based on platform
      if (Platform.isWindows) {
        await Process.start(filePath, [], runInShell: true);
        exit(0); // Close app to allow installer to run
      } else if (Platform.isMacOS) {
        // Open DMG file
        await Process.run('open', [filePath]);
        exit(0);
      } else if (Platform.isLinux) {
        // Make AppImage executable and run
        await Process.run('chmod', ['+x', filePath]);
        await Process.start(filePath, [], runInShell: true);
        exit(0);
      }

      return true;
    } catch (e) {
      print('[UpdateService] Error downloading update: $e');
      return false;
    }
  }

  /// Open download URL in browser (alternative method)
  Future<void> openDownloadUrl(String url) async {
    try {
      if (Platform.isWindows) {
        await Process.run('start', [url], runInShell: true);
      } else if (Platform.isMacOS) {
        await Process.run('open', [url]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [url]);
      }
    } catch (e) {
      print('[UpdateService] Error opening download URL: $e');
    }
  }
}

/// Update information from server
class UpdateInfo {
  final bool hasUpdate;
  final bool forceUpdate;
  final String currentVersion;
  final String latestVersion;
  final int latestBuild;
  final String downloadUrl;
  final String releaseNotes;
  final String fileSize;
  final String releaseDate;

  UpdateInfo({
    required this.hasUpdate,
    required this.forceUpdate,
    required this.currentVersion,
    required this.latestVersion,
    required this.latestBuild,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.fileSize,
    required this.releaseDate,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> json) {
    return UpdateInfo(
      hasUpdate: json['has_update'] ?? false,
      forceUpdate: json['force_update'] ?? false,
      currentVersion: json['current_version'] ?? '1.0.0',
      latestVersion: json['latest_version'] ?? '1.0.0',
      latestBuild: json['latest_build'] ?? 1,
      downloadUrl: json['download_url'] ?? '',
      releaseNotes: json['release_notes'] ?? '',
      fileSize: json['file_size'] ?? '',
      releaseDate: json['release_date'] ?? '',
    );
  }
}
