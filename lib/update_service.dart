import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'main.dart';

class AppUpdateChecker extends StatefulWidget {
  final Widget child;
  const AppUpdateChecker({super.key, required this.child});
  @override
  State<AppUpdateChecker> createState() => _AppUpdateCheckerState();
}

class _AppUpdateCheckerState extends State<AppUpdateChecker> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppUpdateService.check(context);
    });
  }
  @override
  Widget build(BuildContext context) => widget.child;
}

class AppUpdateService {
  static const _releaseApi = 'https://api.github.com/repos/Wooden-Spoon-Warriors/Home-Quest-Board/releases/latest';

  static Future<void> check(BuildContext context, {bool manual = false}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final info = await PackageInfo.fromPlatform();
      final response = await http.get(Uri.parse(_releaseApi), headers: {
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      }).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw Exception('GitHub Releases returned ${response.statusCode}.');
      final release = jsonDecode(response.body) as Map<String, dynamic>;
      final tag = (release['tag_name'] ?? '').toString();
      final match = RegExp(r'^family-guild-build-(\d+)$').firstMatch(tag);
      final latestBuild = int.tryParse(match?.group(1) ?? '');
      final installedBuild = int.tryParse(info.buildNumber) ?? 0;
      final assets = (release['assets'] as List<dynamic>? ?? []);
      Map<String, dynamic>? apk;
      for (final item in assets) {
        final asset = Map<String, dynamic>.from(item as Map);
        if ((asset['name'] ?? '').toString().toLowerCase().endsWith('.apk')) { apk = asset; break; }
      }
      if (latestBuild == null || apk == null || apk['browser_download_url'] == null) {
        throw Exception('The latest release does not contain a downloadable APK.');
      }
      if (latestBuild <= installedBuild) {
        if (manual && context.mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('The Family Guild is up to date.')));
        return;
      }
      if (context.mounted) await _showUpdateDialog(context, latestBuild, apk['browser_download_url'].toString());
    } catch (error) {
      if (manual && context.mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Update check failed: $error')));
    }
  }

  static Future<void> _showUpdateDialog(BuildContext context, int build, String url) async {
    await showDialog<void>(
      context: context, barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: parchment,
        title: const Text('A GUILD UPDATE IS AVAILABLE', style: TextStyle(color: ink, fontWeight: FontWeight.bold)),
        content: Text('Build $build is ready to install. Your family data and login will be kept.', style: const TextStyle(color: ink)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('LATER', style: TextStyle(color: timber))),
          ElevatedButton(style: guildButtonStyle, onPressed: () async {
            Navigator.pop(dialogContext);
            await _downloadAndInstall(context, url);
          }, child: const Text('DOWNLOAD UPDATE')),
        ],
      ),
    );
  }

  static Future<void> _downloadAndInstall(BuildContext context, String url) async {
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const AlertDialog(
      backgroundColor: parchment, content: Row(children: [
        CircularProgressIndicator(color: forest), SizedBox(width: 18),
        Expanded(child: Text('Downloading the guild update…', style: TextStyle(color: ink))),
      ])));
    try {
      final response = await http.get(Uri.parse(url)).timeout(const Duration(minutes: 3));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) throw Exception('APK download failed (${response.statusCode}).');
      final directory = await getApplicationSupportDirectory();
      final apkFile = File('${directory.path}/family-guild-update.apk');
      await apkFile.writeAsBytes(response.bodyBytes, flush: true);
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
      final result = await OpenFilex.open(apkFile.path, type: 'application/vnd.android.package-archive');
      if (result.type != ResultType.done && context.mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Android could not open the installer: ${result.message}')));
    } catch (error) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Update download failed: $error')));
      }
    }
  }
}