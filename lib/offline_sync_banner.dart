import 'dart:async';

import 'package:flutter/material.dart';

import 'offline_store.dart';

class OfflineSyncBanner extends StatefulWidget {
  final String userId;
  final String familyId;
  final Future<void> Function()? onResolved;
  const OfflineSyncBanner({super.key, required this.userId, required this.familyId, this.onResolved});

  @override
  State<OfflineSyncBanner> createState() => _OfflineSyncBannerState();
}

class _OfflineSyncBannerState extends State<OfflineSyncBanner> {
  Timer? _timer;
  int _pending = 0;
  int _conflicts = 0;
  int _errors = 0;
  List<Map<String, dynamic>> _issues = [];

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
    final store = OfflineStore.instance;
    final summary = await store.queueSummary(widget.userId, widget.familyId);
    final issues = await store.queueIssues(widget.userId, widget.familyId);
    if (!mounted) return;
    setState(() {
      _pending = summary['pending'] ?? 0;
      _conflicts = summary['conflicts'] ?? 0;
      _errors = summary['errors'] ?? 0;
      _issues = issues;
    });
  }

  Future<void> _resolve(String queueId, {required bool keepLocal}) async {
    await OfflineStore.instance.resolveIssue(
      widget.userId, widget.familyId, queueId, keepLocal: keepLocal);
    await OfflineStore.instance.syncPending(widget.userId, widget.familyId);
    await widget.onResolved?.call();
    await _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasIssues = _conflicts + _errors > 0;
    final text = hasIssues
        ? '${_conflicts + _errors} change(s) need attention. Choose which version to keep below.'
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
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(hasIssues ? Icons.warning_amber : _pending > 0 ? Icons.sync : Icons.cloud_done,
                color: const Color(0xFF60452B), size: 19),
            const SizedBox(width: 8),
            Expanded(child: Text(text,
                style: const TextStyle(color: Color(0xFF39291D), fontSize: 12))),
            if (_pending > 0) TextButton(
              onPressed: () async {
                await OfflineStore.instance.syncPending(widget.userId, widget.familyId);
                await widget.onResolved?.call();
                await _refresh();
              },
              child: const Text('SYNC NOW'),
            ),
          ]),
          for (final issue in _issues) Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                '${issue['table']} • ${issue['operation']} • ${issue['status'] == 'error' ? 'Sync failed or permission was denied' : 'Changed elsewhere'}',
                style: const TextStyle(color: Color(0xFF39291D), fontSize: 11),
              ),
              Wrap(spacing: 8, children: [
                TextButton(
                  onPressed: () => _resolve(issue['queue_id'].toString(), keepLocal: true),
                  child: const Text('KEEP MY VERSION'),
                ),
                TextButton(
                  onPressed: () => _resolve(issue['queue_id'].toString(), keepLocal: false),
                  child: const Text('USE SERVER VERSION'),
                ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}
