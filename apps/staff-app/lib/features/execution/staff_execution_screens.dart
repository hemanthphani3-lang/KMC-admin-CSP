import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/network/staff_api_client.dart';
import '../../core/providers.dart';
import '../../data/local/staff_database.dart';
import '../sync/staff_sync_engine.dart';

class TaskChecklistScreen extends ConsumerStatefulWidget {
  const TaskChecklistScreen({super.key, required this.task});
  final CachedAssignment task;

  @override
  ConsumerState<TaskChecklistScreen> createState() => _TaskChecklistScreenState();
}

class _TaskChecklistScreenState extends ConsumerState<TaskChecklistScreen> {
  List<CachedTaskChecklist> _items = [];
  String? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await ref
        .read(staffDatabaseProvider)
        .getChecklistForAssignment(widget.task.assignmentId);
    if (mounted) setState(() => _items = rows);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(staffStringsProvider);
    final userId = ref.read(staffAuthProvider).session?.userId ?? '';

    return Scaffold(
      appBar: AppBar(title: const Text('Task Checklist')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_status!, style: const TextStyle(color: Colors.teal)),
            ),
          if (_items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No checklist steps cached for this assignment.'),
            ),
          ..._items.map(
            (item) => CheckboxListTile(
              value: item.isCompleted,
              title: Text(s.isTelugu ? item.stepLabelTe : item.stepLabelEn),
              subtitle: Text(item.isRequired ? 'Required step' : 'Optional'),
              onChanged: (val) async {
                await ref
                    .read(staffDatabaseProvider)
                    .toggleChecklistItem(item.id, val ?? false);
                await _load();
              },
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _items.isEmpty
                ? null
                : () async {
                    final engine = StaffSyncEngine(
                      ref.read(staffDatabaseProvider),
                      ref.read(staffApiProvider),
                    );
                    await engine.queueChecklistSync(
                      userId: userId,
                      task: widget.task,
                      items: _items,
                    );
                    setState(() => _status = 'Checklist state queued for synchronization.');
                  },
            child: const Text('Save & Queue Checklist'),
          ),
        ],
      ),
    );
  }
}

class EvidenceCaptureScreen extends ConsumerStatefulWidget {
  const EvidenceCaptureScreen({super.key, required this.task});
  final CachedAssignment task;

  @override
  ConsumerState<EvidenceCaptureScreen> createState() => _EvidenceCaptureScreenState();
}

class _EvidenceCaptureScreenState extends ConsumerState<EvidenceCaptureScreen> {
  final _picker = ImagePicker();
  String _phase = 'before';
  List<PendingMediaUpload> _captured = [];
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await ref
        .read(staffDatabaseProvider)
        .getPendingMediaForAssignment(widget.task.assignmentId);
    if (mounted) setState(() => _captured = rows);
  }

  Future<void> _capture(ImageSource source) async {
    final userId = ref.read(staffAuthProvider).session?.userId;
    if (userId == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picked = await _picker.pickImage(source: source);
      if (picked == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }

      double? lat;
      double? lng;
      double? acc;
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 6),
          ),
        );
        lat = pos.latitude;
        lng = pos.longitude;
        acc = pos.accuracy;
      } catch (_) {}

      final engine = StaffSyncEngine(
        ref.read(staffDatabaseProvider),
        ref.read(staffApiProvider),
      );
      await engine.captureEvidenceLocally(
        userId: userId,
        assignmentId: widget.task.assignmentId,
        reportId: widget.task.reportId,
        evidencePhase: _phase,
        sourcePath: picked.path,
        lat: lat,
        lng: lng,
        accuracyM: acc,
      );
      await _load();
    } on StaffApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Before / After Evidence Capture')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          DropdownButtonFormField<String>(
            initialValue: _phase,
            decoration: const InputDecoration(
              labelText: 'Evidence Phase',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'before', child: Text('BEFORE Cleanup')),
              DropdownMenuItem(value: 'during', child: Text('DURING Cleanup')),
              DropdownMenuItem(value: 'after', child: Text('AFTER Cleanup')),
              DropdownMenuItem(value: 'rework_after', child: Text('REWORK AFTER')),
            ],
            onChanged: (v) => setState(() => _phase = v ?? 'before'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy ? null : () => _capture(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt),
                  label: const Text('Camera'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy ? null : () => _capture(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library),
                  label: const Text('Gallery'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ..._captured.map(
            (m) => Card(
              child: ListTile(
                leading: File(m.localFilePath).existsSync()
                    ? Image.file(File(m.localFilePath), width: 48, height: 48, fit: BoxFit.cover)
                    : const Icon(Icons.image_not_supported),
                title: Text('${m.evidencePhase.toUpperCase()} (${(m.byteSize / 1024).toStringAsFixed(0)} KB)'),
                subtitle: Text('Sync State: ${m.uploadState}'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CompletionSubmitScreen extends ConsumerStatefulWidget {
  const CompletionSubmitScreen({super.key, required this.task});
  final CachedAssignment task;

  @override
  ConsumerState<CompletionSubmitScreen> createState() => _CompletionSubmitScreenState();
}

class _CompletionSubmitScreenState extends ConsumerState<CompletionSubmitScreen> {
  final _notesCtrl = TextEditingController();
  bool _busy = false;
  String? _msg;

  Future<void> _submitCompletion() async {
    final userId = ref.read(staffAuthProvider).session?.userId;
    if (userId == null) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    final engine = StaffSyncEngine(
      ref.read(staffDatabaseProvider),
      ref.read(staffApiProvider),
    );
    try {
      await engine.queueCompletionSubmission(
        userId: userId,
        task: widget.task,
        completionNotes: _notesCtrl.text,
      );
      final summary = await engine.syncAll(userId);
      if (mounted) {
        setState(() {
          _busy = false;
          _msg = summary.rejectedStaleCount > 0
              ? summary.messages.join('\n')
              : summary.syncedCount > 0
                  ? 'Completion submitted for supervisor verification (Staff cannot self-resolve).'
                  : 'Completion saved in offline queue (Pending Synchronization).';
        });
      }
    } on StaffApiError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _msg = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(staffStringsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Submit Completion')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Note: Submitting completion sends evidence for supervisor review. Workers cannot mark reports as resolved.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 14),
            if (_msg != null)
              Card(
                color: Colors.amber.shade50,
                child: Padding(padding: const EdgeInsets.all(12), child: Text(_msg!)),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _notesCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Completion Notes',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _busy ? null : _submitCompletion,
              child: _busy ? const CircularProgressIndicator() : Text(s.submitCompletion),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => context.push('/pending-sync'),
              child: Text(s.pendingSync),
            ),
          ],
        ),
      ),
    );
  }
}
