import 'dart:typed_data';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/network/staff_api_client.dart';
import '../../data/local/staff_database.dart';

const int kMaxEvidenceBytes = 5 * 1024 * 1024;

({double lat, double lng})? parsePostGisPoint(dynamic raw) {
  if (raw == null) return null;
  if (raw is Map<String, dynamic>) {
    final coords = raw['coordinates'];
    if (coords is List && coords.length >= 2) {
      final lng = (coords[0] as num?)?.toDouble();
      final lat = (coords[1] as num?)?.toDouble();
      if (lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180) {
        return (lat: lat, lng: lng);
      }
    }
  }
  if (raw is String && raw.length >= 42) {
    final hex = raw.trim();
    if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex) || hex.length.isOdd) return null;
    try {
      final bytes = Uint8List(hex.length ~/ 2);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      }
      final data = ByteData.sublistView(bytes);
      final endian = bytes[0] == 1 ? Endian.little : Endian.big;
      final type = data.getUint32(1, endian);
      final hasSrid = (type & 0x20000000) != 0;
      final offset = hasSrid ? 9 : 5;
      if (bytes.length < offset + 16) return null;
      final lng = data.getFloat64(offset, endian);
      final lat = data.getFloat64(offset + 8, endian);
      if (lat.isFinite && lng.isFinite && lat.abs() <= 90 && lng.abs() <= 180) {
        return (lat: lat, lng: lng);
      }
    } catch (_) {
      return null;
    }
  }
  return null;
}

class SyncSummary {
  const SyncSummary({
    required this.syncedCount,
    required this.rejectedStaleCount,
    required this.conflictCount,
    required this.transientFailureCount,
    this.messages = const [],
  });

  final int syncedCount;
  final int rejectedStaleCount;
  final int conflictCount;
  final int transientFailureCount;
  final List<String> messages;
}

class StaffSyncEngine {
  StaffSyncEngine(this._db, this._api);

  final StaffDatabase _db;
  final StaffApiClient _api;
  final _uuid = const Uuid();

  static int backoffSecondsForAttempt(int retryCount) {
    final exp = 30 * pow(2, retryCount).toInt();
    return min(exp, 900);
  }

  Future<void> refreshTasksFromServer(String userId) async {
    final rows = await _api.fetchAssignedTasks();
    final now = DateTime.now().toUtc();
    final assigns = <CachedAssignmentsCompanion>[];
    final checks = <CachedTaskChecklistsCompanion>[];

    for (final row in rows) {
      final isRpcRow = row.containsKey('assignment_id');
      final report = (row['waste_reports'] as Map<String, dynamic>?) ?? {};
      final aid = (isRpcRow ? row['assignment_id'] : row['id']) as String;
      final coords = isRpcRow
          ? (row['target_lat'] != null && row['target_lng'] != null
              ? (
                  lat: (row['target_lat'] as num).toDouble(),
                  lng: (row['target_lng'] as num).toDouble(),
                )
              : null)
          : parsePostGisPoint(report['current_location']);

      final wardObj = (report['wards'] as Map<String, dynamic>?);
      final wardCode = (isRpcRow ? row['ward_code'] : wardObj?['ward_code']) as String?;
      final wardName = (isRpcRow ? row['ward_name_en'] : wardObj?['ward_name_en']) as String?;
      final wardLabel = [wardCode, wardName].where((s) => s != null && s.isNotEmpty).join(' — ');
      final catName = (isRpcRow
          ? row['category_name_en']
          : (report['waste_categories'] as Map<String, dynamic>?)?['name_en']) as String?;
      final accuracyRaw = isRpcRow ? row['location_accuracy_m'] : report['location_accuracy_m'];

      assigns.add(
        CachedAssignmentsCompanion(
          assignmentId: Value(aid),
          userId: Value(userId),
          reportId: Value(row['report_id'] as String),
          trackingNumber: Value(
            ((isRpcRow ? row['tracking_number'] : report['tracking_number']) as String?) ?? aid,
          ),
          assignmentStatus: Value(
            ((isRpcRow ? row['assignment_status'] : row['status']) as String?) ?? 'active',
          ),
          reportStatus: Value(
            ((isRpcRow ? row['report_status'] : report['status']) as String?) ?? 'assigned',
          ),
          priority: Value((row['priority'] as String?) ?? 'medium'),
          description: Value(
            (isRpcRow ? row['description'] : report['description']) as String?,
          ),
          landmarkText: Value(
            (isRpcRow ? row['landmark_text'] : report['landmark_text']) as String?,
          ),
          instructions: Value(row['instructions'] as String?),
          targetLat: Value(coords?.lat),
          targetLng: Value(coords?.lng),
          locationAccuracyM: Value((accuracyRaw as num?)?.toDouble()),
          wardLabel: Value(wardLabel.isEmpty ? null : wardLabel),
          categoryName: Value(catName),
          assignmentVersion: Value(
            ((isRpcRow ? row['assignment_version'] : row['version']) as int?) ?? 1,
          ),
          reportVersion: Value(
            ((isRpcRow ? row['report_version'] : report['version']) as int?) ?? 1,
          ),
          reworkCount: Value(
            ((isRpcRow ? row['rework_count'] : report['rework_count']) as int?) ?? 0,
          ),
          dueAt: Value(row['due_at'] != null ? DateTime.parse(row['due_at'] as String) : null),
          syncedAt: Value(now),
        ),
      );

      final clRaw = isRpcRow ? row['checklists'] : row['task_checklists'];
      final cl = (clRaw as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      for (final item in cl) {
        checks.add(
          CachedTaskChecklistsCompanion(
            id: Value(item['id'] as String),
            assignmentId: Value(aid),
            stepCode: Value(item['step_code'] as String),
            stepLabelEn: Value(item['step_label_en'] as String),
            stepLabelTe: Value(item['step_label_te'] as String),
            isRequired: Value(item['is_required'] == true),
            isCompleted: Value(item['is_completed'] == true),
            notes: Value(item['notes'] as String?),
          ),
        );
      }
    }
    await _db.replaceAssignments(userId, assigns, checks);
  }

  Future<PendingMediaUpload> captureEvidenceLocally({
    required String userId,
    required String assignmentId,
    required String reportId,
    required String evidencePhase,
    required String sourcePath,
    double? lat,
    double? lng,
    double? accuracyM,
  }) async {
    final ext = p.extension(sourcePath).toLowerCase();
    if (ext != '.jpg' && ext != '.jpeg' && ext != '.png' && ext != '.webp') {
      throw StaffApiError(
        code: 'VALIDATION_ERROR',
        message: 'Only JPEG, PNG, or WebP evidence images are permitted.',
        isPermanentRejection: true,
      );
    }

    final dir = await getApplicationDocumentsDirectory();
    final target = p.join(dir.path, 'evidence_${_uuid.v4()}.jpg');
    final compressed = await FlutterImageCompress.compressAndGetFile(
      sourcePath,
      target,
      minWidth: 1280,
      minHeight: 1280,
      quality: 75,
      format: CompressFormat.jpeg,
    );
    final outFile = File(compressed?.path ?? sourcePath);
    final bytes = await outFile.readAsBytes();
    if (bytes.isEmpty || bytes.length > kMaxEvidenceBytes) {
      throw StaffApiError(
        code: 'VALIDATION_ERROR',
        message: 'Evidence image exceeds 5 MB limit.',
        isPermanentRejection: true,
      );
    }

    final hash = sha256.convert(bytes).toString();
    final now = DateTime.now().toUtc();
    final localId = _uuid.v4();
    await _db.enqueueMediaUpload(
      PendingMediaUploadsCompanion(
        localId: Value(localId),
        userId: Value(userId),
        assignmentId: Value(assignmentId),
        reportId: Value(reportId),
        evidencePhase: Value(evidencePhase),
        localFilePath: Value(outFile.path),
        mimeType: const Value('image/jpeg'),
        byteSize: Value(bytes.length),
        sha256Hash: Value(hash),
        capturedLat: Value(lat),
        capturedLng: Value(lng),
        capturedAccuracyM: Value(accuracyM),
        deviceCapturedAt: Value(now),
        uploadState: const Value('queued'),
        nextRetryAt: Value(now),
      ),
    );
    final list = await _db.getPendingMediaForAssignment(assignmentId);
    return list.firstWhere((e) => e.localId == localId);
  }

  Future<void> queueStartAssignment({
    required String userId,
    required CachedAssignment task,
    String? notes,
  }) async {
    final now = DateTime.now().toUtc();
    await _db.enqueueAction(
      PendingActionsCompanion(
        clientOperationId: Value(_uuid.v4()),
        userId: Value(userId),
        operationType: const Value('start_assignment'),
        assignmentId: Value(task.assignmentId),
        reportId: Value(task.reportId),
        expectedAssignmentVersion: Value(task.assignmentVersion),
        payloadJson: Value(jsonEncode({'notes': notes ?? 'Started onsite'})),
        syncState: const Value('queued'),
        nextRetryAt: Value(now),
        createdAt: Value(now),
      ),
    );
    await _db.updateCachedAssignmentState(
      assignmentId: task.assignmentId,
      assignmentStatus: 'in_progress',
      reportStatus: 'in_progress',
      newAssignmentVersion: task.assignmentVersion,
    );
  }

  Future<void> queueChecklistSync({
    required String userId,
    required CachedAssignment task,
    required List<CachedTaskChecklist> items,
  }) async {
    final now = DateTime.now().toUtc();
    await _db.enqueueAction(
      PendingActionsCompanion(
        clientOperationId: Value(_uuid.v4()),
        userId: Value(userId),
        operationType: const Value('submit_checklist'),
        assignmentId: Value(task.assignmentId),
        reportId: Value(task.reportId),
        expectedAssignmentVersion: Value(task.assignmentVersion),
        payloadJson: Value(
          jsonEncode({
            'checklistUpdates': items
                .map((i) => {
                      'checklistId': i.id,
                      'isCompleted': i.isCompleted,
                      if (i.notes != null) 'notes': i.notes,
                    })
                .toList(),
          }),
        ),
        syncState: const Value('queued'),
        nextRetryAt: Value(now),
        createdAt: Value(now),
      ),
    );
  }

  Future<void> queueCompletionSubmission({
    required String userId,
    required CachedAssignment task,
    required String completionNotes,
  }) async {
    final evidence = await _db.getPendingMediaForAssignment(task.assignmentId);
    final hasBefore = evidence.any((e) => e.evidencePhase == 'before');
    final hasAfter = evidence.any(
      (e) => e.evidencePhase == 'after' || e.evidencePhase == 'rework_after',
    );
    final checklists = await _db.getChecklistForAssignment(task.assignmentId);
    final missingReq = checklists.any((c) => c.isRequired && !c.isCompleted);

    if (!hasBefore || !hasAfter || missingReq) {
      throw StaffApiError(
        code: 'VALIDATION_ERROR',
        message: 'Before & after photos plus all required checklist steps are mandatory before submission.',
        isPermanentRejection: true,
      );
    }

    final now = DateTime.now().toUtc();
    await _db.enqueueAction(
      PendingActionsCompanion(
        clientOperationId: Value(_uuid.v4()),
        userId: Value(userId),
        operationType: const Value('submit_cleanup'),
        assignmentId: Value(task.assignmentId),
        reportId: Value(task.reportId),
        expectedAssignmentVersion: Value(task.assignmentVersion),
        payloadJson: Value(jsonEncode({'notes': completionNotes.trim()})),
        syncState: const Value('queued'),
        nextRetryAt: Value(now),
        createdAt: Value(now),
      ),
    );
    await _db.updateCachedAssignmentState(
      assignmentId: task.assignmentId,
      assignmentStatus: 'completed_pending_review',
      reportStatus: 'awaiting_verification',
      newAssignmentVersion: task.assignmentVersion,
    );
  }

  /// Processes queued media uploads first, then ordered pending actions with optimistic locking,
  /// exponential backoff, and explicit stale-assignment rejection.
  Future<SyncSummary> syncAll(String userId, {bool forceIgnoreBackoff = false}) async {
    final now = DateTime.now().toUtc();
    final installId = await _api.getOrCreateDeviceInstallId();
    var synced = 0;
    var stale = 0;
    var conflict = 0;
    var transient = 0;
    final messages = <String>[];

    // 1. Upload queued media
    final mediaList = await _db.getAllUnsyncedMediaForUser(userId);
    for (final m in mediaList) {
      if (m.uploadState == 'rejected_stale' || m.uploadState == 'conflict') continue;
      if (!forceIgnoreBackoff && m.nextRetryAt.isAfter(now)) continue;

      try {
        var remotePath = m.remoteStoragePath;
        if (remotePath == null) {
          final file = File(m.localFilePath);
          if (!await file.exists()) {
            await (_db.update(_db.pendingMediaUploads)..where((t) => t.localId.equals(m.localId))).write(
              const PendingMediaUploadsCompanion(
                uploadState: Value('conflict'),
                lastError: Value('Local evidence file missing on device'),
              ),
            );
            conflict++;
            continue;
          }
          remotePath = await _api.uploadEvidencePhoto(
            assignmentId: m.assignmentId,
            evidencePhase: m.evidencePhase,
            file: file,
            mimeType: m.mimeType,
            byteSize: m.byteSize,
            sha256Hash: m.sha256Hash,
          );
          await (_db.update(_db.pendingMediaUploads)..where((t) => t.localId.equals(m.localId))).write(
            PendingMediaUploadsCompanion(remoteStoragePath: Value(remotePath)),
          );
        }

        final cached = (await _db.getAssignmentsForUser(userId))
            .where((a) => a.assignmentId == m.assignmentId)
            .firstOrNull;
        final expectedVer = cached?.assignmentVersion ?? 1;

        final syncRes = await _api.callEdgeFunction('sync-staff-operation', {
          'clientOperationId': m.localId,
          'deviceInstallationId': installId,
          'operationType': 'upload_evidence_meta',
          'assignmentId': m.assignmentId,
          'reportId': m.reportId,
          'expectedAssignmentVersion': expectedVer,
          'clientTimestamp': m.deviceCapturedAt.toIso8601String(),
          'evidenceItems': [
            {
              'evidencePhase': m.evidencePhase,
              'storagePath': remotePath,
              'mimeType': m.mimeType,
              'byteSize': m.byteSize,
              'sha256Hash': m.sha256Hash,
              if (m.capturedLat != null && m.capturedLng != null)
                'capturedLocation': {'latitude': m.capturedLat, 'longitude': m.capturedLng},
              if (m.capturedAccuracyM != null) 'capturedAccuracyM': m.capturedAccuracyM,
              'deviceCapturedAt': m.deviceCapturedAt.toIso8601String(),
            }
          ],
        });

        final newVer = syncRes['assignment_version'] as int?;
        if (cached != null && newVer != null) {
          await _db.updateCachedAssignmentState(
            assignmentId: cached.assignmentId,
            assignmentStatus: cached.assignmentStatus,
            reportStatus: (syncRes['report_status'] as String?) ?? cached.reportStatus,
            newAssignmentVersion: newVer,
          );
        }

        await (_db.update(_db.pendingMediaUploads)..where((t) => t.localId.equals(m.localId))).write(
          const PendingMediaUploadsCompanion(uploadState: Value('synced'), lastError: Value(null)),
        );
        synced++;
      } on StaffApiError catch (e) {
        if (e.code == 'STALE_ASSIGNMENT') {
          stale++;
          messages.add(e.message);
          await (_db.update(_db.pendingMediaUploads)..where((t) => t.localId.equals(m.localId))).write(
            PendingMediaUploadsCompanion(
              uploadState: const Value('rejected_stale'),
              lastError: Value(e.message),
            ),
          );
        } else if (e.isPermanentRejection) {
          conflict++;
          messages.add(e.message);
          await (_db.update(_db.pendingMediaUploads)..where((t) => t.localId.equals(m.localId))).write(
            PendingMediaUploadsCompanion(
              uploadState: const Value('conflict'),
              lastError: Value(e.message),
            ),
          );
        } else {
          transient++;
          final nextAttempt = m.retryCount + 1;
          await (_db.update(_db.pendingMediaUploads)..where((t) => t.localId.equals(m.localId))).write(
            PendingMediaUploadsCompanion(
              uploadState: const Value('retrying'),
              retryCount: Value(nextAttempt),
              nextRetryAt: Value(now.add(Duration(seconds: backoffSecondsForAttempt(nextAttempt)))),
              lastError: Value(e.message),
            ),
          );
        }
      }
    }

    // 2. Execute queued actions in chronological order
    final actions = await _db.getAllPendingActionsForUser(userId);
    for (final act in actions) {
      if (act.syncState == 'synced' || act.syncState == 'rejected_stale' || act.syncState == 'conflict') {
        continue;
      }
      if (!forceIgnoreBackoff && act.nextRetryAt.isAfter(now)) continue;

      final payload = jsonDecode(act.payloadJson) as Map<String, dynamic>;
      final cached = (await _db.getAssignmentsForUser(userId))
          .where((a) => a.assignmentId == act.assignmentId)
          .firstOrNull;
      final expectedVer = cached?.assignmentVersion ?? act.expectedAssignmentVersion;

      try {
        final res = await _api.callEdgeFunction('sync-staff-operation', {
          'clientOperationId': act.clientOperationId,
          'deviceInstallationId': installId,
          'operationType': act.operationType,
          'assignmentId': act.assignmentId,
          'reportId': act.reportId,
          'expectedAssignmentVersion': expectedVer,
          'clientTimestamp': act.createdAt.toIso8601String(),
          if (payload['notes'] != null) 'notes': payload['notes'],
          if (payload['checklistUpdates'] != null) 'checklistUpdates': payload['checklistUpdates'],
        });

        final newVer = res['assignment_version'] as int?;
        if (cached != null && newVer != null) {
          await _db.updateCachedAssignmentState(
            assignmentId: cached.assignmentId,
            assignmentStatus: act.operationType == 'submit_cleanup'
                ? 'completed_pending_review'
                : act.operationType == 'start_assignment'
                    ? 'in_progress'
                    : cached.assignmentStatus,
            reportStatus: (res['report_status'] as String?) ?? cached.reportStatus,
            newAssignmentVersion: newVer,
          );
        }

        await (_db.update(_db.pendingActions)
              ..where((t) => t.clientOperationId.equals(act.clientOperationId)))
            .write(
          const PendingActionsCompanion(syncState: Value('synced'), lastError: Value(null)),
        );
        synced++;
      } on StaffApiError catch (e) {
        if (e.code == 'STALE_ASSIGNMENT') {
          stale++;
          messages.add(e.message);
          await (_db.update(_db.pendingActions)
                ..where((t) => t.clientOperationId.equals(act.clientOperationId)))
              .write(
            PendingActionsCompanion(
              syncState: const Value('rejected_stale'),
              lastError: Value(e.message),
            ),
          );
        } else if (e.isPermanentRejection) {
          conflict++;
          messages.add(e.message);
          await (_db.update(_db.pendingActions)
                ..where((t) => t.clientOperationId.equals(act.clientOperationId)))
              .write(
            PendingActionsCompanion(
              syncState: const Value('conflict'),
              lastError: Value(e.message),
            ),
          );
        } else {
          transient++;
          final nextRetry = act.retryCount + 1;
          await (_db.update(_db.pendingActions)
                ..where((t) => t.clientOperationId.equals(act.clientOperationId)))
              .write(
            PendingActionsCompanion(
              syncState: const Value('retrying'),
              retryCount: Value(nextRetry),
              nextRetryAt: Value(now.add(Duration(seconds: backoffSecondsForAttempt(nextRetry)))),
              lastError: Value(e.message),
            ),
          );
        }
      }
    }

    return SyncSummary(
      syncedCount: synced,
      rejectedStaleCount: stale,
      conflictCount: conflict,
      transientFailureCount: transient,
      messages: messages,
    );
  }
}
