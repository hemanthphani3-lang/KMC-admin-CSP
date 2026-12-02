import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'staff_database.g.dart';

class CachedAssignments extends Table {
  TextColumn get assignmentId => text()();
  TextColumn get userId => text()();
  TextColumn get reportId => text()();
  TextColumn get trackingNumber => text()();
  TextColumn get assignmentStatus => text()();
  TextColumn get reportStatus => text()();
  TextColumn get priority => text()();
  TextColumn get description => text().nullable()();
  TextColumn get landmarkText => text().nullable()();
  TextColumn get instructions => text().nullable()();
  RealColumn get targetLat => real().nullable()();
  RealColumn get targetLng => real().nullable()();
  RealColumn get locationAccuracyM => real().nullable()();
  TextColumn get wardLabel => text().nullable()();
  TextColumn get categoryName => text().nullable()();
  IntColumn get assignmentVersion => integer()();
  IntColumn get reportVersion => integer()();
  IntColumn get reworkCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get dueAt => dateTime().nullable()();
  DateTimeColumn get syncedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {assignmentId};
}

class CachedTaskChecklists extends Table {
  TextColumn get id => text()();
  TextColumn get assignmentId => text()();
  TextColumn get stepCode => text()();
  TextColumn get stepLabelEn => text()();
  TextColumn get stepLabelTe => text()();
  BoolColumn get isRequired => boolean().withDefault(const Constant(true))();
  BoolColumn get isCompleted => boolean().withDefault(const Constant(false))();
  TextColumn get notes => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class PendingMediaUploads extends Table {
  TextColumn get localId => text()();
  TextColumn get userId => text()();
  TextColumn get assignmentId => text()();
  TextColumn get reportId => text()();
  TextColumn get evidencePhase => text()();
  TextColumn get localFilePath => text()();
  TextColumn get mimeType => text()();
  IntColumn get byteSize => integer()();
  TextColumn get sha256Hash => text()();
  RealColumn get capturedLat => real().nullable()();
  RealColumn get capturedLng => real().nullable()();
  RealColumn get capturedAccuracyM => real().nullable()();
  DateTimeColumn get deviceCapturedAt => dateTime()();
  TextColumn get remoteStoragePath => text().nullable()();
  TextColumn get uploadState => text().withDefault(const Constant('queued'))();
  IntColumn get retryCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextRetryAt => dateTime()();
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column> get primaryKey => {localId};
}

class PendingActions extends Table {
  TextColumn get clientOperationId => text()();
  TextColumn get userId => text()();
  TextColumn get operationType => text()();
  TextColumn get assignmentId => text()();
  TextColumn get reportId => text()();
  IntColumn get expectedAssignmentVersion => integer()();
  TextColumn get payloadJson => text()();
  TextColumn get syncState => text().withDefault(const Constant('queued'))();
  IntColumn get retryCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextRetryAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column> get primaryKey => {clientOperationId};
}

@DriftDatabase(
  tables: [
    CachedAssignments,
    CachedTaskChecklists,
    PendingMediaUploads,
    PendingActions,
  ],
)
class StaffDatabase extends _$StaffDatabase {
  StaffDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (migrator, from, to) async {
          if (from < 2) {
            await migrator.addColumn(cachedAssignments, cachedAssignments.targetLat);
            await migrator.addColumn(cachedAssignments, cachedAssignments.targetLng);
            await migrator.addColumn(cachedAssignments, cachedAssignments.locationAccuracyM);
            await migrator.addColumn(cachedAssignments, cachedAssignments.wardLabel);
            await migrator.addColumn(cachedAssignments, cachedAssignments.categoryName);
          }
        },
      );

  Future<List<CachedAssignment>> getAssignmentsForUser(String userId) {
    return (select(cachedAssignments)
          ..where((t) => t.userId.equals(userId))
          ..orderBy([(t) => OrderingTerm.desc(t.syncedAt)]))
        .get();
  }

  Future<void> replaceAssignments(
    String userId,
    List<CachedAssignmentsCompanion> assignments,
    List<CachedTaskChecklistsCompanion> checklists,
  ) async {
    await transaction(() async {
      await (delete(cachedAssignments)..where((t) => t.userId.equals(userId))).go();
      await batch((b) {
        b.insertAllOnConflictUpdate(cachedAssignments, assignments);
        b.insertAllOnConflictUpdate(cachedTaskChecklists, checklists);
      });
    });
  }

  Future<List<CachedTaskChecklist>> getChecklistForAssignment(String assignmentId) {
    return (select(cachedTaskChecklists)..where((t) => t.assignmentId.equals(assignmentId))).get();
  }

  Future<void> toggleChecklistItem(String checklistId, bool completed) {
    return (update(cachedTaskChecklists)..where((t) => t.id.equals(checklistId)))
        .write(CachedTaskChecklistsCompanion(isCompleted: Value(completed)));
  }

  Future<void> enqueueMediaUpload(PendingMediaUploadsCompanion row) {
    return into(pendingMediaUploads).insertOnConflictUpdate(row);
  }

  Future<List<PendingMediaUpload>> getPendingMediaForAssignment(String assignmentId) {
    return (select(pendingMediaUploads)..where((t) => t.assignmentId.equals(assignmentId))).get();
  }

  Future<List<PendingMediaUpload>> getAllUnsyncedMediaForUser(String userId) {
    return (select(pendingMediaUploads)
          ..where((t) => t.userId.equals(userId) & t.uploadState.isNotIn(['synced'])))
        .get();
  }

  Future<void> enqueueAction(PendingActionsCompanion row) {
    return into(pendingActions).insertOnConflictUpdate(row);
  }

  Future<List<PendingAction>> getAllPendingActionsForUser(String userId) {
    return (select(pendingActions)
          ..where((t) => t.userId.equals(userId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
  }

  Future<int> countUnsyncedOperationsForUser(String userId) async {
    final actions = await (select(pendingActions)
          ..where((t) => t.userId.equals(userId) & t.syncState.isIn(['queued', 'retrying', 'uploading'])))
        .get();
    final media = await (select(pendingMediaUploads)
          ..where((t) => t.userId.equals(userId) & t.uploadState.isIn(['queued', 'retrying', 'uploading'])))
        .get();
    return actions.length + media.length;
  }

  Future<void> updateCachedAssignmentState({
    required String assignmentId,
    required String assignmentStatus,
    required String reportStatus,
    required int newAssignmentVersion,
  }) {
    return (update(cachedAssignments)..where((t) => t.assignmentId.equals(assignmentId))).write(
      CachedAssignmentsCompanion(
        assignmentStatus: Value(assignmentStatus),
        reportStatus: Value(reportStatus),
        assignmentVersion: Value(newAssignmentVersion),
      ),
    );
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'kmc_staff_offline.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
