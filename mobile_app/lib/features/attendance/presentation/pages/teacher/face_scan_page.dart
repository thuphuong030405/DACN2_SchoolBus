import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../students/data/services/face_embedding_helper.dart';
import '../../../../students/data/services/mobile_facenet_service.dart';

import 'package:mobile_app/core/offline/offline_store.dart';

enum _NoticeType { success, warning, error, info }

class _ScanNotice {
  final _NoticeType type;
  final String title;
  final String? subtitle;
  final double? percent;

  const _ScanNotice({
    required this.type,
    required this.title,
    this.subtitle,
    this.percent,
  });
}

class FaceScanPage extends StatefulWidget {
  final String tripId;
  final String routeName;
  final String stopName;
  final ValueNotifier<String>? directionNotifier;

  const FaceScanPage({
    super.key,
    this.tripId = 'd8db7cc2-4dc4-448d-ad6b-7b8dddd48270',
    this.routeName = 'Tuyến 05',
    this.stopName = '12 Lê Duẩn',
    this.directionNotifier,
  });

  @override
  State<FaceScanPage> createState() => _FaceScanPageState();
}

class _FaceScanPageState extends State<FaceScanPage>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;

  CameraController? _cameraController;
  List<CameraDescription>? _cameras;
  int _selectedCameraIndex = 0;
  bool _isCameraInitialized = false;
  bool _isFlashOn = false;
  bool _isScanning = true;
  bool _isProcessingAI = false;
  _ScanNotice? _notice;
  Timer? _noticeTimer;
  bool _busy = false;

  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      performanceMode: FaceDetectorMode.fast,
      enableLandmarks: true,
      enableClassification: false,
    ),
  );

  final MobileFaceNetService _faceNetService = MobileFaceNetService();

  Map<String, dynamic>? _scannedStudent;

  late AnimationController _animationController;
  late Animation<double> _scanAnimation;

  late final ValueNotifier<String> _direction =
      widget.directionNotifier ?? ValueNotifier<String>('PICKUP');
  bool get _isDropoff => _direction.value == 'DROPOFF';

  @override
  void initState() {
    super.initState();
    _initAnimation();
    _initCamera();
    _direction.addListener(_onDirectionChanged);
    _faceNetService
        .loadModel()
        .catchError((e) => debugPrint('🔴 Lỗi nạp model: $e'));
  }

  void _initAnimation() {
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    _scanAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );
  }

  void _onDirectionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _initCamera([int? cameraIndex]) async {
    try {
      OfflineStore.roster(
        tripId: widget.tripId,
        name: 'face',
        fetch: _fetchFaceRoster,
      ).catchError((_) => []);

      _cameras ??= await availableCameras();
      if (_cameras != null && _cameras!.isNotEmpty) {
        if (cameraIndex != null) {
          _selectedCameraIndex = cameraIndex % _cameras!.length;
        } else {
          final frontIdx = _cameras!.indexWhere(
            (cam) => cam.lensDirection == CameraLensDirection.front,
          );
          _selectedCameraIndex = frontIdx >= 0 ? frontIdx : 0;
        }

        await _stopLiveFaceDetection();
        await _cameraController?.dispose();

        final camera = _cameras![_selectedCameraIndex];
        _cameraController = CameraController(
          camera,
          ResolutionPreset.medium,
          enableAudio: false,
          imageFormatGroup: ImageFormatGroup.nv21,
        );

        await _cameraController!.initialize();
        _isFlashOn = false;

        if (mounted) {
          setState(() => _isCameraInitialized = true);
          _startLiveFaceDetection();
        }
      }
    } catch (e) {
      debugPrint('Lỗi khởi tạo Camera: $e');
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras == null || _cameras!.length < 2 || _isProcessingAI) return;
    setState(() => _isCameraInitialized = false);
    await _initCamera(_selectedCameraIndex + 1);
  }

  Future<void> _toggleFlash() async {
    final cam = _cameraController;
    if (cam == null || !cam.value.isInitialized) return;
    try {
      final nextState = !_isFlashOn;
      await cam.setFlashMode(nextState ? FlashMode.torch : FlashMode.off);
      if (mounted) setState(() => _isFlashOn = nextState);
    } catch (e) {
      debugPrint('Camera hiện tại không hỗ trợ đèn flash: $e');
    }
  }

  InputImage? _inputImageFromCameraImage(CameraImage image) {
    if (_cameraController == null) return null;

    final sensorOrientation = _cameraController!.description.sensorOrientation;
    final InputImageRotation? rotation =
        InputImageRotationValue.fromRawValue(sensorOrientation);
    if (rotation == null) return null;

    final InputImageFormat? format =
        InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) return null;

    if (image.planes.isEmpty) return null;

    return InputImage.fromBytes(
      bytes: image.planes[0].bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes[0].bytesPerRow,
      ),
    );
  }

  void _startLiveFaceDetection() {
    final cam = _cameraController;
    if (cam == null || !cam.value.isInitialized) return;
    if (cam.value.isStreamingImages) return;
    _busy = false;

    cam.startImageStream((CameraImage image) async {
      if (!_isScanning || _busy || !mounted) return;
      _busy = true;

      try {
        final inputImage = _inputImageFromCameraImage(image);
        if (inputImage == null) {
          _busy = false;
          return;
        }

        final faces = await _faceDetector.processImage(inputImage);
        if (faces.isEmpty || !mounted) {
          _busy = false;
          return;
        }

        setState(() => _isProcessingAI = true);
        await _stopLiveFaceDetection();
        if (!mounted) return;

        final XFile pic = await _cameraController!.takePicture();
        await _processMobileFaceNetMatching(pic.path, faces.first);
      } catch (e) {
        debugPrint('Lỗi ML Kit: $e');
        _busy = false;
        if (mounted) {
          setState(() => _isProcessingAI = false);
          _startLiveFaceDetection();
        }
      }
    });
  }

  Future<dynamic> _fetchFaceRoster() async {
    return await _supabase.from('attendance').select('''
      attendance_id,
      status,
      students!inner (
        student_id,
        student_code,
        full_name,
        class_name,
        avatar_url,
        face_embeddings (
          embedding_data,
          is_active,
          model_name
        )
      )
    ''').eq('trip_id', widget.tripId);
  }

  Future<void> _processMobileFaceNetMatching(
      String imagePath, Face face) async {
    try {
      final List<double> liveEmbedding =
          await _faceNetService.extractEmbedding(imagePath, face);
      final String mode = _isDropoff ? 'DROPOFF' : 'PICKUP';

      if (liveEmbedding.isEmpty) {
        if (mounted) setState(() => _isProcessingAI = false);
        _startLiveFaceDetection();
        return;
      }

      final List listData = await OfflineStore.roster(
        tripId: widget.tripId,
        name: 'face',
        preferCache: true,
        fetch: _fetchFaceRoster,
      );

      if (!mounted || _scannedStudent != null) return;

      if (listData.isEmpty) {
        _showNotice(const _ScanNotice(
          type: _NoticeType.info,
          title: 'Chưa có danh sách học sinh',
          subtitle: 'Chuyến xe này chưa có dữ liệu điểm danh',
        ));
        if (mounted) {
          setState(() {
            _isScanning = false;
            _isProcessingAI = false;
          });
        }
        return;
      }

      Map<String, dynamic>? bestMatch;
      double highestSimilarity = -1.0;

      for (var record in listData) {
        final studentData = record['students'] as Map<String, dynamic>;
        final String studentName = studentData['full_name'] ?? 'Học sinh';
        final embeddingsList =
            (studentData['face_embeddings'] as List<dynamic>?)
                ?.where((e) =>
                    e['is_active'] != false &&
                    e['model_name'] == MobileFaceNetService.modelName)
                .toList();

        if (embeddingsList != null && embeddingsList.isNotEmpty) {
          double similarity = -1.0;
          for (final emb in embeddingsList) {
            final raw = emb['embedding_data'];
            if (raw == null) continue;
            try {
              final dbEmbedding = FaceEmbeddingHelper.bytesToFloat32List(raw);
              final s = FaceEmbeddingHelper.calculateCosineSimilarity(
                  liveEmbedding, dbEmbedding);
              if (s > similarity) similarity = s;
            } catch (e) {
              debugPrint('❌ Lỗi giải mã vector của $studentName: $e');
            }
          }

          if (similarity >= 0 && similarity > highestSimilarity) {
            highestSimilarity = similarity;
            bestMatch = {
              'attendance_id': record['attendance_id'],
              'status': record['status'],
              'student_data': studentData,
              'similarity': similarity,
            };
          }
        }
      }

      final double matchPercent = (highestSimilarity * 100).clamp(0.0, 100.0);
      const double matchingThreshold = 0.65;

      if (bestMatch != null && highestSimilarity >= matchingThreshold) {
        final String currentStatus = bestMatch['status'];
        final studentData = bestMatch['student_data'] as Map<String, dynamic>;
        final String studentName = studentData['full_name'] ?? 'Học sinh';

        String? blockMsg;
        if (mode == 'DROPOFF') {
          if (currentStatus == 'ALIGHTED') {
            blockMsg = 'Đã xuống xe trước đó';
          } else if (currentStatus == 'ABSENT') {
            blockMsg = 'Học sinh nghỉ phép, không có trên xe';
          } else if (currentStatus != 'BOARDED') {
            blockMsg = 'Chưa lên xe, không thể điểm danh xuống xe';
          }
        } else {
          if (currentStatus == 'BOARDED') {
            blockMsg = 'Đã lên xe trước đó';
          } else if (currentStatus == 'ALIGHTED') {
            blockMsg = 'Đã xuống xe, chuyến của em đã hoàn tất';
          } else if (currentStatus == 'ABSENT') {
            blockMsg = 'Học sinh nghỉ phép hôm nay';
          }
        }

        if (blockMsg != null) {
          _showNotice(_ScanNotice(
            type: _NoticeType.warning,
            title: studentName,
            subtitle: blockMsg,
            percent: matchPercent,
          ));
          await Future.delayed(const Duration(seconds: 2));
          if (mounted) {
            setState(() => _isProcessingAI = false);
            _startLiveFaceDetection();
          }
          return;
        }

        final checkInTime = DateTime.now();
        if (mounted) {
          setState(() {
            _noticeTimer?.cancel();
            _notice = null;

            _isScanning = false;
            _isProcessingAI = false;
            _scannedStudent = {
              'attendance_id': bestMatch!['attendance_id'],
              'name': studentName,
              'class': studentData['class_name'] ?? '',
              'avatar_url': studentData['avatar_url'],
              'time':
                  "${checkInTime.hour.toString().padLeft(2, '0')}:${checkInTime.minute.toString().padLeft(2, '0')}",
              'confidence': "${matchPercent.toStringAsFixed(1)}%",
              'similarity_score': highestSimilarity,
              'stop': widget.stopName,
              'mode': mode,
              'check_in_time': DateTime.now().toUtc().toIso8601String(),
            };
          });
          _showSuccessBottomSheet();
        }
      } else {
        _showNotice(_ScanNotice(
          type: _NoticeType.error,
          title: 'Không nhận diện được',
          subtitle: 'Khuôn mặt chưa khớp với học sinh nào trong chuyến',
          percent: highestSimilarity > 0 ? matchPercent : null,
        ));
        await Future.delayed(const Duration(seconds: 2));
        if (mounted) {
          setState(() => _isProcessingAI = false);
          _startLiveFaceDetection();
        }
      }
    } catch (e) {
      debugPrint('Lỗi so sánh AI: $e');
      if (mounted) setState(() => _isProcessingAI = false);
    } finally {
      try {
        final file = File(imagePath);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  void _showNotice(
    _ScanNotice n, {
    Duration duration = const Duration(seconds: 2),
  }) {
    if (!mounted) return;
    _noticeTimer?.cancel();
    setState(() => _notice = n);
    _noticeTimer = Timer(duration, () {
      if (mounted) setState(() => _notice = null);
    });
  }

  Widget _buildNoticeCard(_ScanNotice n) {
    final (Color main, Color soft, IconData icon) = switch (n.type) {
      _NoticeType.success => (
          const Color(0xFF15803D),
          const Color(0xFFDCFCE7),
          Icons.check_circle_rounded
        ),
      _NoticeType.warning => (
          const Color(0xFFB45309),
          const Color(0xFFFEF3C7),
          Icons.info_rounded
        ),
      _NoticeType.error => (
          const Color(0xFFB91C1C),
          const Color(0xFFFEE2E2),
          Icons.cancel_rounded
        ),
      _NoticeType.info => (
          const Color(0xFF1D4ED8),
          const Color(0xFFDBEAFE),
          Icons.info_outline_rounded
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: soft, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.24),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: soft, shape: BoxShape.circle),
            child: Icon(icon, color: main, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  n.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14.5,
                    color: Color(0xFF0F172A),
                  ),
                ),
                if (n.subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    n.subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                  ),
                ],
              ],
            ),
          ),
          if (n.percent != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: soft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '${n.percent!.toStringAsFixed(1)}%',
                style: TextStyle(
                  color: main,
                  fontWeight: FontWeight.w800,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmAndScanNext() async {
    if (_scannedStudent == null) return;

    try {
      final String attendanceId = _scannedStudent!['attendance_id'];
      final String checkInTimeRaw = _scannedStudent!['check_in_time'];
      final double confidenceScore =
          _scannedStudent!['similarity_score'] ?? 0.95;

      final bool dropoff = _scannedStudent!['mode'] == 'DROPOFF';
      final double conf = double.parse(
        confidenceScore.clamp(0.0, 1.0).toStringAsFixed(4),
      );

      final values = <String, dynamic>{
        'status': dropoff ? 'ALIGHTED' : 'BOARDED',
        'detection_method': 'AI',
        'ai_confidence': conf,
        if (dropoff)
          'check_out_time': checkInTimeRaw
        else
          'check_in_time': checkInTimeRaw,
        'recorded_by': _supabase.auth.currentUser?.id,
      };

      await OfflineStore.patchWhere(
          'roster_', 'attendance_id', attendanceId, values);
      await SyncService.enqueueUpdate(
        table: 'attendance',
        values: values,
        matchColumn: 'attendance_id',
        matchValue: attendanceId,
      );
      SyncService.flush();

      setState(() {
        _scannedStudent = null;
        _isScanning = true;
        _isProcessingAI = false;
      });

      _startLiveFaceDetection();
    } catch (e) {
      debugPrint('Lỗi ghi nhận điểm danh: $e');
    }
  }

  Future<void> _stopLiveFaceDetection() async {
    if (_cameraController != null &&
        _cameraController!.value.isStreamingImages) {
      try {
        await _cameraController!.stopImageStream();
      } catch (e) {
        debugPrint('Lỗi ngắt camera stream: $e');
      }
    }
  }

  void _showSuccessBottomSheet() {
    showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(28),
              topRight: Radius.circular(28),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: const Color(0xFFDBEAFE),
                    backgroundImage: _scannedStudent!['avatar_url'] != null
                        ? NetworkImage(_scannedStudent!['avatar_url'])
                        : null,
                    child: _scannedStudent!['avatar_url'] == null
                        ? Text(
                            _getInitials(_scannedStudent!['name']),
                            style: const TextStyle(
                              color: Color(0xFF1D4ED8),
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _scannedStudent!['name'],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16.5,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_scannedStudent!['class']} · ${_scannedStudent!['stop']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF64748B),
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDCFCE7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Khớp ${_scannedStudent!['confidence']}',
                      style: const TextStyle(
                        color: Color(0xFF15803D),
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDF4),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFBBF7D0)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle_rounded,
                        color: Color(0xFF16A34A), size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_scannedStudent!['mode'] == 'DROPOFF' ? 'Xác nhận xuống xe' : 'Xác nhận lên xe'} lúc ${_scannedStudent!['time']}',
                        style: const TextStyle(
                          color: Color(0xFF166534),
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    _confirmAndScanNext();
                  },
                  icon: const Icon(Icons.camera_alt_rounded,
                      color: Colors.white, size: 19),
                  label: const Text(
                    'Quét học sinh tiếp theo',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    Navigator.pop(context);
                  },
                  icon: const Icon(Icons.front_hand_outlined,
                      size: 16, color: Color(0xFF334155)),
                  label: const Text(
                    'Không đúng? Chọn thủ công',
                    style: TextStyle(
                      color: Color(0xFF334155),
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _modeButton({
    required String value,
    required IconData icon,
    required String label,
    required Color activeColor,
  }) {
    final selected = _direction.value == value;
    final locked = _isProcessingAI || _scannedStudent != null;
    return Expanded(
      child: GestureDetector(
        onTap: locked ? null : () => _direction.value = value,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          decoration: BoxDecoration(
            color: selected ? activeColor : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: activeColor.withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? Colors.white : Colors.white60,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? Colors.white : Colors.white70,
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _faceNetService.close();
    _faceDetector.close();
    _animationController.dispose();
    _cameraController?.dispose();
    _direction.removeListener(_onDirectionChanged);
    _noticeTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;

    return Scaffold(
      backgroundColor: const Color(0xFF091124),
      body: SafeArea(
        child: Column(
          children: [
            // 1. TOP BAR
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14)),
                    ),
                    child: IconButton(
                      icon: const Icon(Icons.arrow_back_ios_new_rounded,
                          color: Colors.white, size: 19),
                      onPressed: () => Navigator.pop(context),
                      tooltip: 'Quay lại',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _isDropoff
                              ? 'Quét mặt xuống xe'
                              : 'Quét mặt lên xe',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${widget.stopName} · ${widget.routeName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.72),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 2. THANH CHUYỂN CHẾ ĐỘ LÊN XE / XUỐNG XE
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xFF16223B),
                borderRadius: BorderRadius.circular(16),
                border:
                    Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Row(
                children: [
                  _modeButton(
                    value: 'PICKUP',
                    icon: Icons.login_rounded,
                    label: 'LÊN XE',
                    activeColor: const Color(0xFF2563EB),
                  ),
                  _modeButton(
                    value: 'DROPOFF',
                    icon: Icons.logout_rounded,
                    label: 'XUỐNG XE',
                    activeColor: const Color(0xFFDC2626),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 8),

            // 3. KHUNG CAMERA
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                width: screenWidth - 32,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  color: const Color(0xFF16223B),
                  border: Border.all(
                    color: _scannedStudent != null
                        ? const Color(0xFF22C55E)
                        : (_isProcessingAI
                            ? const Color(0xFF3B82F6)
                            : Colors.white.withValues(alpha: 0.14)),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.4),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _isCameraInitialized && _cameraController != null
                          ? FittedBox(
                              fit: BoxFit.cover,
                              child: SizedBox(
                                width: _cameraController!
                                        .value.previewSize?.height ??
                                    screenWidth,
                                height: _cameraController!
                                        .value.previewSize?.width ??
                                    500,
                                child: CameraPreview(_cameraController!),
                              ),
                            )
                          : const Center(
                              child: CircularProgressIndicator(
                                  color: Color(0xFF3B82F6)),
                            ),

                      AnimatedBuilder(
                        animation: _scanAnimation,
                        builder: (context, _) {
                          return CustomPaint(
                            painter: ScannerOverlayPainter(
                              isSuccess: _scannedStudent != null,
                              scanProgress: _scanAnimation.value,
                              isScanning: _isScanning,
                            ),
                          );
                        },
                      ),

                      // Thông báo trạng thái nhận diện
                      Positioned(
                        top: 14,
                        left: 14,
                        right: 14,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 250),
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0, -0.3),
                                end: Offset.zero,
                              ).animate(anim),
                              child: child,
                            ),
                          ),
                          child: _notice == null
                              ? const SizedBox.shrink(key: ValueKey('no-notice'))
                              : KeyedSubtree(
                                  key: ValueKey(identityHashCode(_notice)),
                                  child: _buildNoticeCard(_notice!),
                                ),
                        ),
                      ),

                      // Thanh công cụ dưới camera: Badge AI + Đổi camera + Flash
                      Positioned(
                        bottom: 14,
                        left: 14,
                        right: 14,
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 7),
                              decoration: BoxDecoration(
                                color: const Color(0xFF091124)
                                    .withValues(alpha: 0.78),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                    color:
                                        Colors.white.withValues(alpha: 0.15)),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.auto_awesome_rounded,
                                      color: Color(0xFF4ADE80), size: 15),
                                  SizedBox(width: 6),
                                  Text(
                                    'AI MobileFaceNet',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            if ((_cameras?.length ?? 0) > 1) ...[
                              _cameraActionBtn(
                                icon: Icons.cameraswitch_rounded,
                                onTap: _switchCamera,
                                tooltip: 'Đổi camera',
                              ),
                              const SizedBox(width: 8),
                            ],
                            _cameraActionBtn(
                              icon: _isFlashOn
                                  ? Icons.flash_on_rounded
                                  : Icons.flash_off_rounded,
                              isActive: _isFlashOn,
                              onTap: _toggleFlash,
                              tooltip: 'Đèn flash',
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // 4. THẺ HƯỚNG DẪN PHÍA DƯỚI KHUNG CAMERA (KHÔNG CÒN THANH TIẾN ĐỘ)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF16223B),
                borderRadius: BorderRadius.circular(20),
                border:
                    Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: _isProcessingAI
                          ? const Color(0xFF2563EB).withValues(alpha: 0.25)
                          : const Color(0xFF10B981).withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: _isProcessingAI
                        ? const Padding(
                            padding: EdgeInsets.all(8.0),
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Color(0xFF60A5FA),
                            ),
                          )
                        : const Icon(
                            Icons.face_retouching_natural_rounded,
                            color: Color(0xFF34D399),
                            size: 20,
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isProcessingAI
                              ? 'Đang nhận diện khuôn mặt...'
                              : 'Đưa khuôn mặt vào khung oval',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _isDropoff
                              ? 'Hệ thống tự động ghi nhận học sinh xuống xe'
                              : 'Hệ thống tự động ghi nhận học sinh lên xe',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.65),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cameraActionBtn({
    required IconData icon,
    required VoidCallback onTap,
    required String tooltip,
    bool isActive = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: isActive
            ? const Color(0xFFFACC15)
            : const Color(0xFF091124).withValues(alpha: 0.78),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: isActive
                    ? const Color(0xFFFACC15)
                    : Colors.white.withValues(alpha: 0.18),
              ),
            ),
            child: Icon(
              icon,
              color: isActive ? const Color(0xFF0F172A) : Colors.white,
              size: 18,
            ),
          ),
        ),
      ),
    );
  }

  String _getInitials(String name) {
    final parts = name.trim().split(' ');
    if (parts.length >= 2) {
      return '${parts[parts.length - 2][0]}${parts.last[0]}'.toUpperCase();
    } else if (parts.isNotEmpty) {
      return parts.first.substring(0, 1).toUpperCase();
    }
    return 'HS';
  }
}

class ScannerOverlayPainter extends CustomPainter {
  final bool isSuccess;
  final double scanProgress;
  final bool isScanning;

  ScannerOverlayPainter({
    required this.isSuccess,
    required this.scanProgress,
    required this.isScanning,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.47);
    final ovalWidth = size.width * 0.60;
    final ovalHeight = size.height * 0.52;
    final ovalRect = Rect.fromCenter(
      center: center,
      width: ovalWidth,
      height: ovalHeight,
    );

    final Path backgroundPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final Path ovalPath = Path()..addOval(ovalRect);

    final Path overlayPath = Path.combine(
      PathOperation.difference,
      backgroundPath,
      ovalPath,
    );

    final paintOverlay = Paint()
      ..color = Colors.black.withValues(alpha: 0.42)
      ..style = PaintingStyle.fill;

    canvas.drawPath(overlayPath, paintOverlay);

    final paintBorder = Paint()
      ..color = isSuccess ? const Color(0xFF22C55E) : const Color(0xFF10B981)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2;
    canvas.drawOval(ovalRect, paintBorder);

    if (isScanning && !isSuccess) {
      final laserY = ovalRect.top + (ovalRect.height * scanProgress);
      final laserPaint = Paint()
        ..color = const Color(0xFF38BDF8)
        ..strokeWidth = 3.0;

      canvas.drawLine(
        Offset(ovalRect.left + 16, laserY),
        Offset(ovalRect.right - 16, laserY),
        laserPaint,
      );
    }

    final paintCorner = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    final marginX = ovalWidth * 0.72;
    final marginY = ovalHeight * 0.62;
    const cornerLength = 24.0;

    // Top-Left
    canvas.drawLine(
      Offset(center.dx - marginX, center.dy - marginY + cornerLength),
      Offset(center.dx - marginX, center.dy - marginY),
      paintCorner,
    );
    canvas.drawLine(
      Offset(center.dx - marginX, center.dy - marginY),
      Offset(center.dx - marginX + cornerLength, center.dy - marginY),
      paintCorner,
    );

    // Top-Right
    canvas.drawLine(
      Offset(center.dx + marginX - cornerLength, center.dy - marginY),
      Offset(center.dx + marginX, center.dy - marginY),
      paintCorner,
    );
    canvas.drawLine(
      Offset(center.dx + marginX, center.dy - marginY),
      Offset(center.dx + marginX, center.dy - marginY + cornerLength),
      paintCorner,
    );

    // Bottom-Left
    canvas.drawLine(
      Offset(center.dx - marginX, center.dy + marginY - cornerLength),
      Offset(center.dx - marginX, center.dy + marginY),
      paintCorner,
    );
    canvas.drawLine(
      Offset(center.dx - marginX, center.dy + marginY),
      Offset(center.dx - marginX + cornerLength, center.dy + marginY),
      paintCorner,
    );

    // Bottom-Right
    canvas.drawLine(
      Offset(center.dx + marginX - cornerLength, center.dy + marginY),
      Offset(center.dx + marginX, center.dy + marginY),
      paintCorner,
    );
    canvas.drawLine(
      Offset(center.dx + marginX, center.dy + marginY),
      Offset(center.dx + marginX, center.dy + marginY - cornerLength),
      paintCorner,
    );
  }

  @override
  bool shouldRepaint(covariant ScannerOverlayPainter oldDelegate) {
    return oldDelegate.scanProgress != scanProgress ||
        oldDelegate.isSuccess != isSuccess ||
        oldDelegate.isScanning != isScanning;
  }
}