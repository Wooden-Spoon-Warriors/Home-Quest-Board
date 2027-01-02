import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';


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

const _updateParchment = Color(0xFFE8D4AA);
const _updatePaper = Color(0xFFF2E4C3);
const _updateInk = Color(0xFF392719);
const _updateTimber = Color(0xFF654329);
const _updateBrass = Color(0xFFB18A4E);
const _updateForest = Color(0xFF34452F);
const _updateButtonStyle = ButtonStyle(
  backgroundColor: WidgetStatePropertyAll(_updateForest),
  foregroundColor: WidgetStatePropertyAll(_updatePaper),
  shape: WidgetStatePropertyAll(RoundedRectangleBorder(
    borderRadius: BorderRadius.zero,
    side: BorderSide(color: _updateBrass),
  )),
);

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
        backgroundColor: _updateParchment,
        title: const Text('A GUILD UPDATE IS AVAILABLE', style: TextStyle(color: _updateInk, fontWeight: FontWeight.bold)),
        content: Text('Build $build is ready to install. Your family data and login will be kept.', style: const TextStyle(color: _updateInk)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('LATER', style: TextStyle(color: _updateTimber))),
          ElevatedButton(style: _updateButtonStyle, onPressed: () async {
            Navigator.pop(dialogContext);
            await _downloadAndInstall(context, url);
          }, child: const Text('DOWNLOAD UPDATE')),
        ],
      ),
    );
  }

  static Future<void> _downloadAndInstall(BuildContext context, String url) async {
    double progress = 0;
    bool determinate = false;
    final dialogState = <StateSetter>[];
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(builder: (dialogContext, setDialogState) {
        if (dialogState.isEmpty) dialogState.add(setDialogState);
        return AlertDialog(
          backgroundColor: _updateParchment,
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(
              value: determinate ? progress : null,
              color: _updateForest,
              backgroundColor: _updateBrass,
            ),
            const SizedBox(height: 14),
            Text(determinate ? 'Downloading update… ${(progress * 100).round()}%' : 'Connecting to the guild…',
                style: const TextStyle(color: _updateInk)),
          ]),
        );
      }),
    );
    try {
      final client = http.Client();
      final request = http.Request('GET', Uri.parse(url));
      final streamed = await client.send(request).timeout(const Duration(minutes: 3));
      if (streamed.statusCode != 200) throw Exception('APK download failed (${streamed.statusCode}).');
      final total = streamed.contentLength;
      final bytes = <int>[];
      await for (final chunk in streamed.stream) {
        bytes.addAll(chunk);
        if (total != null && total > 0 && context.mounted && dialogState.isNotEmpty) {
          progress = bytes.length / total;
          determinate = true;
          dialogState.first(() {});
        }
      }
      if (bytes.isEmpty) throw Exception('The downloaded APK was empty.');
      final directory = await getApplicationSupportDirectory();
      final apkFile = File('${directory.path}/family-guild-update.apk');
      await apkFile.writeAsBytes(bytes, flush: true);
      client.close();
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
      final result = await OpenFilex.open(apkFile.path, type: 'application/vnd.android.package-archive');
      if (result.type != ResultType.done && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Android could not open the installer: ${result.message}')),
        );
      }
    } catch (error) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Update download failed: $error')),
        );
      }
    }
  }
}