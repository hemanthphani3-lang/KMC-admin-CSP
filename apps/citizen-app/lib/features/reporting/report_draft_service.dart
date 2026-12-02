import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/network/supabase_api_client.dart';
import '../../data/local/citizen_database.dart';

const int kMaxReportImageBytes = 5 * 1024 * 1024;
const double kPoorGpsAccuracyThresholdM = 50.0;

class GpsFixResult {
  GpsFixResult({
    required this.available,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
    this.permissionDenied = false,
    this.poorAccuracy = false,
    this.message,
  });

  final bool available;
  final double? latitude;
  final double? longitude;
  final double? accuracyMeters;
  final bool permissionDenied;
  final bool poorAccuracy;
  final String? message;
}

class ProcessedPhotoResult {
  ProcessedPhotoResult({
    required this.filePath,
    required this.mimeType,
    required this.byteSize,
    required this.sha256Hash,
  });

  final String filePath;
  final String mimeType;
  final int byteSize;
  final String sha256Hash;
}

class ReportDraftService {
  ReportDraftService(this._db, this._api);

  final CitizenDatabase _db;
  final SupabaseApiClient _api;
  final _uuid = const Uuid();

  Future<GpsFixResult> acquireGpsLocation() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return GpsFixResult(
        available: false,
        message: 'Device GPS is turned off. Enter location manually or adjust the pin.',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return GpsFixResult(
        available: false,
        permissionDenied: true,
        message: 'Location permission denied. Place the map pin manually.',
      );
    }

    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      return GpsFixResult(
        available: true,
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: pos.accuracy,
        poorAccuracy: pos.accuracy > kPoorGpsAccuracyThresholdM,
        message: pos.accuracy > kPoorGpsAccuracyThresholdM
            ? 'Low GPS accuracy (±${pos.accuracy.toStringAsFixed(0)}m). Verify pin position.'
            : null,
      );
    } catch (_) {
      return GpsFixResult(
        available: false,
        message: 'Unable to obtain GPS fix. Adjust the pin manually.',
      );
    }
  }

  Future<ProcessedPhotoResult> prepareImageFile(String sourcePath) async {
    final ext = p.extension(sourcePath).toLowerCase();
    if (ext != '.jpg' && ext != '.jpeg' && ext != '.png' && ext != '.webp') {
      throw ApiFailure(
        code: 'UNSUPPORTED_IMAGE_FORMAT',
        message: 'Only JPEG, PNG, and WebP photos are supported.',
      );
    }

    final docsDir = await getApplicationDocumentsDirectory();
    final targetPath = p.join(docsDir.path, 'draft_photo_${_uuid.v4()}.jpg');
    final compressed = await FlutterImageCompress.compressAndGetFile(
      sourcePath,
      targetPath,
      minWidth: 1280,
      minHeight: 1280,
      quality: 75,
      format: CompressFormat.jpeg,
    );

    final outFile = File(compressed?.path ?? sourcePath);
    final bytes = await outFile.readAsBytes();
    if (bytes.isEmpty || bytes.length > kMaxReportImageBytes) {
      throw ApiFailure(
        code: 'EXCESSIVE_IMAGE_SIZE',
        message: 'Photo exceeds maximum 5 MB limit after compression.',
      );
    }

    final hash = sha256.convert(bytes).toString();
    return ProcessedPhotoResult(
      filePath: outFile.path,
      mimeType: 'image/jpeg',
      byteSize: bytes.length,
      sha256Hash: hash,
    );
  }

  Future<DraftReport> saveDraft({
    required String userId,
    String? existingLocalId,
    String? existingIdempotencyKey,
    String? categoryId,
    String? description,
    String? landmarkText,
    double? originalLat,
    double? originalLng,
    double? currentLat,
    double? currentLng,
    double? accuracyM,
    String locationSource = 'gps',
    ProcessedPhotoResult? photo,
    String? uploadedStoragePath,
    String draftStatus = 'editing',
    String? lastError,
  }) async {
    final localId = existingLocalId ?? _uuid.v4();
    final idempotencyKey = existingIdempotencyKey ?? _uuid.v4();
    final now = DateTime.now().toUtc();

    final entry = DraftReportsCompanion(
      localId: Value(localId),
      userId: Value(userId),
      idempotencyKey: Value(idempotencyKey),
      categoryId: Value(categoryId),
      description: Value(description ?? ''),
      landmarkText: Value(landmarkText ?? ''),
      originalLat: Value(originalLat),
      originalLng: Value(originalLng),
      currentLat: Value(currentLat),
      currentLng: Value(currentLng),
      locationAccuracyM: Value(accuracyM),
      locationSource: Value(locationSource),
      localPhotoPath: Value(photo?.filePath),
      photoMimeType: Value(photo?.mimeType),
      photoByteSize: Value(photo?.byteSize),
      photoSha256: Value(photo?.sha256Hash),
      uploadedStoragePath: Value(uploadedStoragePath),
      draftStatus: Value(draftStatus),
      lastError: Value(lastError),
      updatedAt: Value(now),
    );

    await _db.upsertDraft(entry);
    final list = await _db.getPendingDraftsForUser(userId);
    return list.firstWhere((d) => d.localId == localId);
  }

  /// Submits draft idempotently: uploads media if not yet uploaded, preserves draft if interrupted,
  /// and retries with identical idempotencyKey to prevent duplicate complaints.
  Future<Map<String, dynamic>> submitDraft(DraftReport draft) async {
    if (draft.categoryId == null ||
        draft.currentLat == null ||
        draft.currentLng == null) {
      throw ApiFailure(
        code: 'VALIDATION_ERROR',
        message: 'Category and map location are required before submitting.',
      );
    }

    var storagePath = draft.uploadedStoragePath;
    var photoByteSize = draft.photoByteSize;
    var photoSha256 = draft.photoSha256;
    if (draft.localPhotoPath != null) {
      final file = File(draft.localPhotoPath!);
      if (storagePath == null || photoByteSize == null || photoSha256 == null) {
        if (!await file.exists()) {
          throw ApiFailure(
            code: 'MISSING_LOCAL_PHOTO',
            message: 'Saved draft photo no longer exists on device. Please capture again.',
          );
        }
        final bytes = await file.readAsBytes();
        photoByteSize ??= bytes.length;
        photoSha256 ??= sha256.convert(bytes).toString();
      }
      if (storagePath == null) {
        await _db.updateDraftFields(
          draft.localId,
          DraftReportsCompanion(
            draftStatus: const Value('uploading_media'),
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );

        storagePath = await _api.uploadReportPhoto(
          draftReportId: draft.localId,
          file: file,
          mimeType: draft.photoMimeType ?? 'image/jpeg',
          byteSize: photoByteSize,
          sha256Hash: photoSha256,
        );

        // Persist uploadedStoragePath immediately so interrupted submission never re-uploads
        await _db.updateDraftFields(
          draft.localId,
          DraftReportsCompanion(
            uploadedStoragePath: Value(storagePath),
            photoByteSize: Value(photoByteSize),
            photoSha256: Value(photoSha256),
            draftStatus: const Value('submitting_report'),
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
      }
    }

    try {
      final res = await _api.callEdgeFunction('submit-citizen-report', {
        'idempotencyKey': draft.idempotencyKey,
        'categoryId': draft.categoryId,
        'description': draft.description.isNotEmpty ? draft.description : null,
        'landmarkText': draft.landmarkText.isNotEmpty ? draft.landmarkText : null,
        'originalLocation': {
          'latitude': draft.originalLat ?? draft.currentLat,
          'longitude': draft.originalLng ?? draft.currentLng,
        },
        'currentLocation': {
          'latitude': draft.currentLat,
          'longitude': draft.currentLng,
        },
        'locationAccuracyM': draft.locationAccuracyM,
        'locationSource': draft.locationSource,
        'mediaPaths': storagePath != null
            ? [
                {
                  'storagePath': storagePath,
                  'mimeType': draft.photoMimeType ?? 'image/jpeg',
                  'byteSize': photoByteSize,
                  'sha256Hash': photoSha256,
                }
              ]
            : [],
      });

      await _db.updateDraftFields(
        draft.localId,
        DraftReportsCompanion(
          draftStatus: const Value('submitted'),
          trackingNumber: Value(res['tracking_number'] as String?),
          lastError: const Value(null),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
      return res;
    } on ApiFailure catch (e) {
      await _db.updateDraftFields(
        draft.localId,
        DraftReportsCompanion(
          draftStatus: const Value('failed_retryable'),
          lastError: Value(e.message),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
      rethrow;
    }
  }
}
