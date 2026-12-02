import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import '../../core/network/supabase_api_client.dart';
import '../../core/providers.dart';
import '../../data/local/citizen_database.dart';
import 'report_draft_service.dart';

class ReportWasteScreen extends ConsumerStatefulWidget {
  const ReportWasteScreen({super.key, this.existingDraft});

  final DraftReport? existingDraft;

  @override
  ConsumerState<ReportWasteScreen> createState() => _ReportWasteScreenState();
}

class _ReportWasteScreenState extends ConsumerState<ReportWasteScreen> {
  final _descCtrl = TextEditingController();
  final _landmarkCtrl = TextEditingController();
  final _picker = ImagePicker();

  List<Map<String, dynamic>> _categories = [];
  String? _selectedCategoryId;
  String? _localId;
  String? _idempotencyKey;
  String? _uploadedStoragePath;

  double? _origLat;
  double? _origLng;
  double? _currLat;
  double? _currLng;
  double? _accuracyM;
  String _locationSource = 'gps';
  String? _gpsMessage;
  bool _poorAccuracy = false;

  ProcessedPhotoResult? _photo;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initFromDraftAndCategories();
  }

  Future<void> _initFromDraftAndCategories() async {
    final d = widget.existingDraft;
    if (d != null) {
      _localId = d.localId;
      _idempotencyKey = d.idempotencyKey;
      _selectedCategoryId = d.categoryId;
      _descCtrl.text = d.description;
      _landmarkCtrl.text = d.landmarkText;
      _origLat = d.originalLat;
      _origLng = d.originalLng;
      _currLat = d.currentLat;
      _currLng = d.currentLng;
      _accuracyM = d.locationAccuracyM;
      _locationSource = d.locationSource;
      _uploadedStoragePath = d.uploadedStoragePath;
      if (d.localPhotoPath != null && d.photoSha256 != null && d.photoByteSize != null) {
        _photo = ProcessedPhotoResult(
          filePath: d.localPhotoPath!,
          mimeType: d.photoMimeType ?? 'image/jpeg',
          byteSize: d.photoByteSize!,
          sha256Hash: d.photoSha256!,
        );
      }
    }

    final db = ref.read(citizenDatabaseProvider);
    final api = ref.read(supabaseApiProvider);
    List<Map<String, dynamic>> resolvedCategories = const [];
    try {
      final cats = await api.fetchCategories();
      if (cats.isNotEmpty) {
        await db.cacheCategoriesFromJson(cats);
        resolvedCategories = cats;
      }
    } catch (_) {
      // Fall back to cached categories below when offline or transiently unreachable.
    }
    if (resolvedCategories.isEmpty) {
      final cached = await db.getAllCategories();
      resolvedCategories = cached
          .map((c) => {
                'id': c.id,
                'code': c.code,
                'name_en': c.nameEn,
                'name_te': c.nameTe,
              })
          .toList();
    }
    if (mounted) {
      setState(() {
        _categories = resolvedCategories;
        if (_selectedCategoryId != null &&
            !_categories.any((c) => c['id'] == _selectedCategoryId)) {
          _selectedCategoryId = null;
        }
      });
    }
  }

  ReportDraftService _draftService() => ReportDraftService(
        ref.read(citizenDatabaseProvider),
        ref.read(supabaseApiProvider),
      );

  Future<void> _captureGps() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await _draftService().acquireGpsLocation();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _gpsMessage = res.message;
      _poorAccuracy = res.poorAccuracy;
      if (res.available) {
        _origLat ??= res.latitude;
        _origLng ??= res.longitude;
        _currLat = res.latitude;
        _currLng = res.longitude;
        _accuracyM = res.accuracyMeters;
        _locationSource = 'gps';
      }
    });
    await _autosaveDraft();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    setState(() => _error = null);
    try {
      final picked = await _picker.pickImage(source: source);
      if (picked == null) return;
      setState(() => _busy = true);
      final prepared = await _draftService().prepareImageFile(picked.path);
      if (!mounted) return;
      setState(() {
        _photo = prepared;
        _uploadedStoragePath = null;
        _busy = false;
      });
      await _autosaveDraft();
    } on ApiFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<DraftReport?> _autosaveDraft({String draftStatus = 'editing', String? lastError}) async {
    final userId = ref.read(citizenAuthProvider).session?.userId;
    if (userId == null) return null;
    final saved = await _draftService().saveDraft(
      userId: userId,
      existingLocalId: _localId,
      existingIdempotencyKey: _idempotencyKey,
      categoryId: _selectedCategoryId,
      description: _descCtrl.text,
      landmarkText: _landmarkCtrl.text,
      originalLat: _origLat,
      originalLng: _origLng,
      currentLat: _currLat,
      currentLng: _currLng,
      accuracyM: _accuracyM,
      locationSource: _locationSource,
      photo: _photo,
      uploadedStoragePath: _uploadedStoragePath,
      draftStatus: draftStatus,
      lastError: lastError,
    );
    _localId = saved.localId;
    _idempotencyKey = saved.idempotencyKey;
    return saved;
  }

  Future<void> _openManualPin() async {
    final updated = await context.push<Map<String, dynamic>>(
      '/location-picker',
      extra: {
        'lat': _currLat ?? 16.9891,
        'lng': _currLng ?? 82.2475,
      },
    );
    if (updated != null && mounted) {
      setState(() {
        _origLat ??= updated['lat'] as double;
        _origLng ??= updated['lng'] as double;
        _currLat = updated['lat'] as double;
        _currLng = updated['lng'] as double;
        _locationSource = 'manual_pin';
        _gpsMessage = 'Manual map pin set by citizen.';
      });
      await _autosaveDraft();
    }
  }

  Future<void> _submitReport() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final draft = await _autosaveDraft(draftStatus: 'queued_submission');
      if (draft == null) throw ApiFailure(code: 'UNAUTHENTICATED', message: 'Sign in required.');
      final res = await _draftService().submitDraft(draft);
      if (!mounted) return;
      final tracking = res['tracking_number'] as String? ?? 'Submitted';
      final outOfJur = res['out_of_jurisdiction'] == true;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Complaint Submitted'),
          content: Text(
            'Tracking Number: $tracking\n'
            '${outOfJur ? 'Note: Coordinates are outside confirmed ward polygons and flagged for municipal triage.' : 'Queued for municipal ward verification.'}',
          ),
          actions: [
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                context.go('/my-reports');
              },
              child: const Text('View My Reports'),
            ),
          ],
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);

    return Scaffold(
      appBar: AppBar(title: Text(s.reportWaste)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_error != null)
            Card(
              color: Colors.red.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_error!, style: TextStyle(color: Colors.red.shade900)),
              ),
            ),
          const SizedBox(height: 8),
          if (_categories.isEmpty) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF8E1),
                border: Border.all(color: const Color(0xFFFFB300)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Color(0xFFE65100)),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Waste categories are not loaded from KMC server yet. Check connection or tap Retry.',
                      style: TextStyle(fontSize: 12.5, color: Color(0xFF4E342E)),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      final db = ref.read(citizenDatabaseProvider);
                      final api = ref.read(supabaseApiProvider);
                      List<Map<String, dynamic>> resolved = const [];
                      try {
                        final cats = await api.fetchCategories();
                        if (cats.isNotEmpty) {
                          await db.cacheCategoriesFromJson(cats);
                          resolved = cats;
                        }
                      } catch (_) {}
                      if (resolved.isEmpty) {
                        final cached = await db.getAllCategories();
                        resolved = cached
                            .map((c) => {
                                  'id': c.id,
                                  'code': c.code,
                                  'name_en': c.nameEn,
                                  'name_te': c.nameTe,
                                })
                            .toList();
                      }
                      if (mounted) {
                        setState(() => _categories = resolved);
                      }
                    },
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ],
          Builder(
            builder: (context) {
              final validCategoryId =
                  _categories.any((c) => c['id'] == _selectedCategoryId)
                      ? _selectedCategoryId
                      : null;
              return DropdownButtonFormField<String>(
                key: ValueKey('waste_cat_${_categories.length}_$validCategoryId'),
                initialValue: validCategoryId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Waste Category',
                  border: OutlineInputBorder(),
                ),
                items: _categories
                    .where((c) => c['id'] is String && c['name_en'] is String)
                    .map(
                      (c) => DropdownMenuItem<String>(
                        value: c['id'] as String,
                        child: Text(
                          s.isTelugu
                              ? (c['name_te'] as String? ?? c['name_en'] as String)
                              : (c['name_en'] as String),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: _categories.isEmpty
                    ? null
                    : (v) {
                        setState(() => _selectedCategoryId = v);
                        _autosaveDraft();
                      },
              );
            },
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy ? null : () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Camera'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy ? null : () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Gallery'),
                ),
              ),
            ],
          ),
          if (_photo != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(File(_photo!.filePath), height: 180, fit: BoxFit.cover),
            ),
            Text(
              'Compressed JPEG: ${(_photo!.byteSize / 1024).toStringAsFixed(0)} KB',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _currLat != null
                        ? 'Location: ${_currLat!.toStringAsFixed(5)}, ${_currLng!.toStringAsFixed(5)} ($_locationSource)'
                        : 'Location not captured yet',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (_accuracyM != null)
                    Text(
                      'Accuracy: ±${_accuracyM!.toStringAsFixed(1)} m',
                      style: TextStyle(
                        fontSize: 12,
                        color: _poorAccuracy ? Colors.orange.shade800 : Colors.black54,
                      ),
                    ),
                  if (_gpsMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(_gpsMessage!, style: const TextStyle(fontSize: 12)),
                    ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          onPressed: _busy ? null : _captureGps,
                          icon: const Icon(Icons.my_location),
                          label: Text(s.captureGps),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          onPressed: _busy ? null : _openManualPin,
                          icon: const Icon(Icons.edit_location_alt_outlined),
                          label: Text(s.adjustPinManually),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _landmarkCtrl,
            decoration: const InputDecoration(
              labelText: 'Nearby Landmark (Optional)',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => _autosaveDraft(),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _descCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Description (Optional)',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => _autosaveDraft(),
          ),
          const SizedBox(height: 20),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _busy ? null : _submitReport,
            child: _busy ? const CircularProgressIndicator() : Text(s.submitReport),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _busy
                ? null
                : () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await _autosaveDraft(draftStatus: 'editing');
                    if (mounted) {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('Offline draft saved safely.')),
                      );
                    }
                  },
            child: Text(s.saveDraft),
          ),
        ],
      ),
    );
  }
}

class LocationPickerScreen extends StatefulWidget {
  const LocationPickerScreen({super.key, required this.initialLat, required this.initialLng});

  final double initialLat;
  final double initialLng;

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  late final TextEditingController _latCtrl;
  late final TextEditingController _lngCtrl;
  late LatLng _pin;
  String? _err;

  @override
  void initState() {
    super.initState();
    _pin = LatLng(widget.initialLat, widget.initialLng);
    _latCtrl = TextEditingController(text: widget.initialLat.toStringAsFixed(6));
    _lngCtrl = TextEditingController(text: widget.initialLng.toStringAsFixed(6));
  }

  @override
  Widget build(BuildContext context) {
    final isTestBinding = WidgetsBinding.instance.runtimeType.toString().contains('Test');
    return Scaffold(
      appBar: AppBar(title: const Text('Location & Map Pin Adjustment')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 220,
                  child: FlutterMap(
                    options: MapOptions(
                      initialCenter: _pin,
                      initialZoom: 15.0,
                      onTap: (_, point) {
                        setState(() {
                          _pin = point;
                          _latCtrl.text = point.latitude.toStringAsFixed(6);
                          _lngCtrl.text = point.longitude.toStringAsFixed(6);
                          _err = null;
                        });
                      },
                    ),
                    children: [
                      if (!isTestBinding)
                        TileLayer(
                          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'org.kmc.cleancity.citizen',
                        ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: _pin,
                            width: 40,
                            height: 40,
                            child: const Icon(Icons.location_on, color: Color(0xFFB91C1C), size: 38),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Container(
                  color: const Color(0xFFF8FAFC),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: const Text(
                    'Tap anywhere on the map to reposition the pin. Original GPS stays in location history.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (_err != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_err!, style: const TextStyle(color: Colors.red)),
            ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _latCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: const InputDecoration(labelText: 'Latitude'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _lngCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: const InputDecoration(labelText: 'Longitude'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () {
              final lat = double.tryParse(_latCtrl.text.trim());
              final lng = double.tryParse(_lngCtrl.text.trim());
              if (lat == null || lng == null || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
                setState(() => _err = 'Enter valid WGS 84 latitude (-90..90) and longitude (-180..180).');
                return;
              }
              context.pop({'lat': lat, 'lng': lng});
            },
            child: const Text('Confirm Pin Location'),
          ),
        ],
      ),
    );
  }
}
