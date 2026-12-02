import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'citizen_database.g.dart';

class DraftReports extends Table {
  TextColumn get localId => text()();
  TextColumn get userId => text()();
  TextColumn get idempotencyKey => text()();
  TextColumn get categoryId => text().nullable()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get landmarkText => text().withDefault(const Constant(''))();
  RealColumn get originalLat => real().nullable()();
  RealColumn get originalLng => real().nullable()();
  RealColumn get currentLat => real().nullable()();
  RealColumn get currentLng => real().nullable()();
  RealColumn get locationAccuracyM => real().nullable()();
  TextColumn get locationSource => text().withDefault(const Constant('gps'))();
  TextColumn get localPhotoPath => text().nullable()();
  TextColumn get photoMimeType => text().nullable()();
  IntColumn get photoByteSize => integer().nullable()();
  TextColumn get photoSha256 => text().nullable()();
  TextColumn get uploadedStoragePath => text().nullable()();
  TextColumn get draftStatus => text().withDefault(const Constant('editing'))();
  TextColumn get lastError => text().nullable()();
  TextColumn get trackingNumber => text().nullable()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {localId};
}

class CachedReports extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get trackingNumber => text()();
  TextColumn get status => text()();
  TextColumn get priority => text()();
  TextColumn get categoryNameEn => text()();
  TextColumn get categoryNameTe => text()();
  TextColumn get description => text().nullable()();
  TextColumn get wardLabel => text().nullable()();
  BoolColumn get geographyConfirmed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get submittedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(1))();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedCategories extends Table {
  TextColumn get id => text()();
  TextColumn get code => text()();
  TextColumn get nameEn => text()();
  TextColumn get nameTe => text()();
  TextColumn get defaultPriority => text()();
  BoolColumn get requiresPhoto => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [DraftReports, CachedReports, CachedCategories])
class CitizenDatabase extends _$CitizenDatabase {
  CitizenDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 1;

  Future<List<DraftReport>> getPendingDraftsForUser(String userId) {
    return (select(draftReports)
          ..where((t) => t.userId.equals(userId) & t.draftStatus.isNotIn(['submitted']))
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .get();
  }

  Future<void> upsertDraft(DraftReportsCompanion entry) {
    return into(draftReports).insertOnConflictUpdate(entry);
  }

  Future<void> updateDraftFields(String localId, DraftReportsCompanion patch) {
    return (update(draftReports)..where((t) => t.localId.equals(localId))).write(patch);
  }

  Future<void> deleteDraft(String localId) {
    return (delete(draftReports)..where((t) => t.localId.equals(localId))).go();
  }

  Future<List<CachedReport>> getCachedReportsForUser(String userId) {
    return (select(cachedReports)
          ..where((t) => t.userId.equals(userId))
          ..orderBy([(t) => OrderingTerm.desc(t.submittedAt)]))
        .get();
  }

  Future<void> replaceCachedReports(String userId, List<CachedReportsCompanion> rows) async {
    await transaction(() async {
      await (delete(cachedReports)..where((t) => t.userId.equals(userId))).go();
      await batch((b) => b.insertAllOnConflictUpdate(cachedReports, rows));
    });
  }

  Future<void> replaceCategories(List<CachedCategoriesCompanion> rows) async {
    await transaction(() async {
      await delete(cachedCategories).go();
      await batch((b) => b.insertAllOnConflictUpdate(cachedCategories, rows));
    });
  }

  Future<List<CachedCategory>> getAllCategories() => select(cachedCategories).get();

  Future<void> cacheCategoriesFromJson(List<Map<String, dynamic>> rows) async {
    final entries = rows
        .where(
          (c) =>
              c['id'] is String &&
              c['code'] is String &&
              c['name_en'] is String,
        )
        .map(
          (c) => CachedCategoriesCompanion.insert(
            id: c['id'] as String,
            code: c['code'] as String,
            nameEn: c['name_en'] as String,
            nameTe: (c['name_te'] as String?) ?? (c['name_en'] as String),
            defaultPriority: (c['default_priority'] as String?) ?? 'medium',
            requiresPhoto: Value((c['requires_photo'] as bool?) ?? true),
          ),
        )
        .toList();
    if (entries.isNotEmpty) {
      await replaceCategories(entries);
    }
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'kmc_citizen_local.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
