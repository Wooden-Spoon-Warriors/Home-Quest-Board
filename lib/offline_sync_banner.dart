import 'dart:async';

import 'package:flutter/material.dart';

import 'offline_store.dart';

class OfflineSyncBanner extends StatefulWidget {
  final String userId;
  final String familyId;
  const OfflineSyncBanner({super.key, required this.userId, required this.familyId});

  @override
  State<OfflineSyncBanner> createState() => _OfflineSyncBannerState();
}

class _OfflineSyncBannerState extends State<OfflineSyncBanner> {
  Timer? _timer;
  int _pending = 0;
  int _conflicts = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _refresh());
  }

  @override
  void didUpdateWidget(covariant OfflineSyncBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId || oldWidget.familyId != widget.familyId) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final summary = await OfflineStore.instance.queueSummary(widget.userId, widget.familyId);
    if (!mounted) return;
    setState(() {
      _pending = summary['pending'] ?? 0;
      _conflicts = summary['conflicts'] ?? 0;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _conflicts > 0
        ? '$_conflicts change(s) need review — another device changed the same information.'
        : _pending > 0
            ? '$_pending change(s) waiting to sync when internet returns.'
            : 'All changes synced. Your latest data is saved on this device.';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFE9D9B5),
          border: Border.all(color: const Color(0xFF80613A)),
        ),
        child: Row(children: [
          Icon(_conflicts > 0 ? Icons.warning_amber : _pending > 0 ? Icons.sync : Icons.cloud_done,
              color: const Color(0xFF60452B), size: 19),
          const SizedBox(width: 8),
          Expanded(child: Text(text,
              style: const TextStyle(color: Color(0xFF39291D), fontSize: 12))),
        ]),
      ),
    );
  }
}
