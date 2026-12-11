import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'emergency_alert_modal.dart';
import 'trip_success_modal.dart';

import 'package:mobile_app/features/trips/data/repositories/active_trip_query.dart';
import 'package:mobile_app/core/offline/offline_store.dart';

enum _ToastType { success, error, info }

class TeacherAttendancePage extends StatefulWidget {
  final ValueNotifier<bool>? reloadNotifier;
  final ValueNotifier<String>? directionNotifier;

  const TeacherAttendancePage({
    super.key,
    this.reloadNotifier,
    this.directionNotifier,
  });

  @override
  State<TeacherAttendancePage> createState() => _TeacherAttendancePageState();
}

class _TeacherAttendancePageState extends State<TeacherAttendancePage> {
  static const Color primaryColor = Color(0xFF2563EB);
  static const Color primaryDark = Color(0xFF1E3A8A);

  final _supabase = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();

  bool _isLoading = true;
  List _attendanceList = [];
  int _selectedFilterIndex = 0;
  String _searchQuery = '';

  String? _activeTripId;
  String _routeName = 'Tuyến 05';
  String _licensePlate = '43B-123.45';
  String _tripType = 'Đón sáng';
  String _tripStartTime = '--:--';
  String _tripDistance = '-- km';

  // Mode điểm danh: 'PICKUP' (Lên xe tại nhà) | 'DROPOFF' (Xuống xe tại trường)
  String _directionMode = 'PICKUP';

  @override
  void initState() {
    super.initState();
    _directionMode = widget.directionNotifier?.value ?? 'PICKUP';
    _fetchAttendanceData();
    widget.reloadNotifier?.addListener(_onReloadTriggered);
    widget.directionNotifier?.addListener(_onDirectionChanged);
  }

  @override
  void dispose() {
    _searchController.dispose();
    widget.reloadNotifier?.removeListener(_onReloadTriggered);
    widget.directionNotifier?.removeListener(_onDirectionChanged);
    super.dispose();
  }

  void _onDirectionChanged() {
    final v = widget.directionNotifier!.value;
    if (mounted && v != _directionMode) setState(() => _directionMode = v);
  }

  void _setDirection(String mode) {
    setState(() => _directionMode = mode);
    widget.directionNotifier?.value = mode;
  }

  void _onReloadTriggered() {
    if (mounted) {
      _fetchAttendanceData();
    }
  }

  void _showToast({
    required _ToastType type,
    required String title,
    String? subtitle,
    Duration duration = const Duration(seconds: 3),
  }) {
    if (!mounted) return;

    final (
      Color bg,
      Color border,
      Color accent,
      Color titleC,
      Color subC,
      IconData icon
    ) = switch (type) {
      _ToastType.success => (
          const Color(0xFFDCFCE7),
          const Color(0xFF16A34A),
          const Color(0xFF16A34A),
          const Color(0xFF14532D),
          const Color(0xFF166534),
          Icons.check_circle_rounded,
        ),
      _ToastType.error => (
          const Color(0xFFFEE2E2),
          const Color(0xFFDC2626),
          const Color(0xFFDC2626),
          const Color(0xFF7F1D1D),
          const Color(0xFF991B1B),
          Icons.cancel_rounded,
        ),
      _ToastType.info => (
          const Color(0xFFDBEAFE),
          const Color(0xFF2563EB),
          const Color(0xFF2563EB),
          const Color(0xFF1E3A8A),
          const Color(0xFF1D4ED8),
          Icons.info_rounded,
        ),
    };

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.transparent,
          elevation: 0,
          padding: EdgeInsets.zero,
          duration: duration,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          content: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: border, width: 2),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.35),
                  blurRadius: 18,
                  spreadRadius: 1,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration:
                      BoxDecoration(color: accent, shape: BoxShape.circle),
                  child: Icon(icon, color: Colors.white, size: 26),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: titleC,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: subC,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
  }

  String _friendlyDbError(PostgrestException e) {
    switch (e.code) {
      case '42501':
        return 'Bạn không có quyền cập nhật điểm danh của học sinh này';
      case '23514':
        return 'Không hợp lệ với quy tắc điểm danh (ví dụ: xuống xe khi chưa lên xe)';
      default:
        return e.message;
    }
  }

  // 1. LẤY DỮ LIỆU ĐIỂM DANH THỰC TẾ TỪ SUPABASE
  Future<void> _fetchAttendanceData() async {
    setState(() => _isLoading = true);
    try {
      final tripRes = await ActiveTripQuery.forCurrentTeacher(_supabase);

      if (tripRes == null) {
        debugPrint('Không tìm thấy chuyến xe nào đang hoạt động!');
        if (mounted) {
          setState(() {
            _attendanceList = [];
            _activeTripId = null;
            _isLoading = false;
          });
        }
        return;
      }

      final String tripId = tripRes['trip_id'];
      final routeObj = tripRes['routes'] as Map<String, dynamic>?;
      final busObj = tripRes['buses'] as Map<String, dynamic>?;

      _activeTripId = tripId;
      _routeName = routeObj?['route_name'] ?? 'Tuyến 05';
      _licensePlate = busObj?['license_plate'] ?? '43B-123.45';
      _tripType = tripRes['trip_type'] == 'MORNING' ? 'Đón sáng' : 'Trả chiều';

      final rawStart = tripRes['start_at'];
      if (rawStart != null) {
        final dt = DateTime.parse(rawStart.toString()).toLocal();
        _tripStartTime = '${dt.hour}:${dt.minute.toString().padLeft(2, '0')}';
      }

      final rawDist = routeObj?['distance_km'];
      if (rawDist != null) {
        _tripDistance = '${rawDist.toString().replaceAll('.', ',')} km';
      }

      final response = await OfflineStore.roster(
        tripId: tripId,
        name: 'list',
        fetch: () async => await _supabase
            .from('attendance')
            .select('''
            attendance_id,
            status,
            detection_method,
            ai_confidence,
            check_in_time,
            check_in_stop_id,
            route_stops!attendance_check_in_stop_id_fkey ( stop_name, address ),
            students!inner (
              student_id,
              full_name,
              class_name
            )
          ''')
            .eq('trip_id', tripId),
      );

      final List loadedData = [];

      for (var item in response) {
        final student = item['students'] as Map<String, dynamic>?;
        final stopObj =
            item['route_stops!attendance_check_in_stop_id_fkey']
                    as Map<String, dynamic>? ??
                item['route_stops'] as Map<String, dynamic>?;

        final String name = student?['full_name']?.toString() ?? 'Chưa rõ';
        final String status = item['status']?.toString() ?? 'PENDING';
        final String method = item['detection_method']?.toString() ?? 'MANUAL';
        final double? confidence = item['ai_confidence'] != null
            ? (item['ai_confidence'] as num).toDouble()
            : null;

        String stopLocation =
            stopObj?['stop_name'] ?? stopObj?['address'] ?? '';
        if (stopLocation.isEmpty) {
          stopLocation = _getDefaultStopName(name);
        }

        String statusTag = '';
        if (status == 'ABSENT') {
          statusTag = 'Nghỉ phép';
        } else if (status == 'ALIGHTED') {
          statusTag = 'Đã vào lớp';
        } else if (status == 'BOARDED') {
          if (item['check_in_time'] != null) {
            final time =
                DateTime.parse(item['check_in_time'].toString()).toLocal();
            final formattedTime =
                "${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}";
            statusTag = formattedTime;
          }
          if (method == 'AI' && confidence != null) {
            statusTag = statusTag.isEmpty
                ? 'AI ${(confidence * 100).toInt()}%'
                : '$statusTag · AI ${(confidence * 100).toInt()}%';
          } else if (method == 'MANUAL') {
            statusTag =
                statusTag.isEmpty ? 'Thủ công' : '$statusTag · Thủ công';
          }
        } else {
          statusTag = 'Chưa lên xe';
        }

        loadedData.add({
          'attendance_id': item['attendance_id'],
          'student_id': student?['student_id'],
          'name': name,
          'stop': stopLocation,
          'statusTag': statusTag,
          'isAi': method == 'AI' && confidence != null,
          'raw_status': status,
          'avatarBg': _getAvatarBg(name),
          'avatarTextColor': _getAvatarTextColor(name),
        });
      }

      loadedData.sort((a, b) {
        if (a['raw_status'] == b['raw_status']) {
          return a['name'].compareTo(b['name']);
        }
        if (a['raw_status'] == 'PENDING') return -1;
        if (b['raw_status'] == 'PENDING') return 1;
        if (a['raw_status'] == 'BOARDED') return -1;
        return 1;
      });

      if (mounted) {
        setState(() {
          _attendanceList = loadedData;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Lỗi tải dữ liệu: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // 2. ĐIỂM DANH THỦ CÔNG TỨC THÌ (KHÔNG LOAD LẠI TOÀN TRANG)
  Future<void> _markAttendanceManual(Map<String, dynamic> item) async {
    final attendanceId = item['attendance_id'];
    final bool pickup = _directionMode == 'PICKUP';
    final String name = '${item['name']}';
    final nowLocal = DateTime.now();
    final nowUtc = nowLocal.toUtc().toIso8601String();
    final newStatus = pickup ? 'BOARDED' : 'ALIGHTED';
    final formattedTime =
        "${nowLocal.hour.toString().padLeft(2, '0')}:${nowLocal.minute.toString().padLeft(2, '0')}";

    // Lưu bản sao trạng thái cũ để khôi phục nếu lưu lỗi
    final previousStatus = item['raw_status'];
    final previousStatusTag = item['statusTag'];
    final previousIsAi = item['isAi'];

    // 1. Cập nhật giao diện NGAY LẬP TỨC (không bật _isLoading)
    setState(() {
      item['raw_status'] = newStatus;
      item['isAi'] = false;
      item['statusTag'] = pickup
          ? '$formattedTime · Thủ công'
          : 'Đã vào lớp';
    });

    try {
      final values = <String, dynamic>{
        'status': newStatus,
        'detection_method': 'MANUAL',
        'ai_confidence': null,
        if (pickup) 'check_in_time': nowUtc else 'check_out_time': nowUtc,
        'recorded_by': _supabase.auth.currentUser?.id,
      };

      await OfflineStore.patchWhere(
          'roster_', 'attendance_id', attendanceId, values);
      await SyncService.enqueueUpdate(
        table: 'attendance',
        values: values,
        matchColumn: 'attendance_id',
        matchValue: '$attendanceId',
      );
      SyncService.flush();

      _showToast(
        type: _ToastType.success,
        title: name,
        subtitle: pickup
            ? 'Đã điểm danh LÊN XE'
            : 'Đã điểm danh XUỐNG XE (vào trường)',
      );
    } on PostgrestException catch (e) {
      // Hoàn tác lại UI nếu DB từ chối
      if (mounted) {
        setState(() {
          item['raw_status'] = previousStatus;
          item['statusTag'] = previousStatusTag;
          item['isAi'] = previousIsAi;
        });
      }
      _showToast(
        type: _ToastType.error,
        title: 'Cập nhật thất bại',
        subtitle: _friendlyDbError(e),
        duration: const Duration(seconds: 4),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          item['raw_status'] = previousStatus;
          item['statusTag'] = previousStatusTag;
          item['isAi'] = previousIsAi;
        });
      }
      _showToast(
        type: _ToastType.error,
        title: 'Cập nhật thất bại',
        subtitle: '$e',
        duration: const Duration(seconds: 4),
      );
    }
  }

  // 3. HÀM ĐỐI SOÁT & CHỐT CHUYẾN XE (SAFE CROSS-CHECK)
  Future<void> _checkAndFinishTrip() async {
    if (_activeTripId == null) return;

    try {
      final remainingStudents = _attendanceList
          .where((item) => item['raw_status'] == 'BOARDED')
          .toList()
          .cast();

      final alightedCount =
          _attendanceList.where((e) => e['raw_status'] == 'ALIGHTED').length;
      final absentCount =
          _attendanceList.where((e) => e['raw_status'] == 'ABSENT').length;

      if (remainingStudents.isNotEmpty) {
        showGeneralDialog(
          context: context,
          barrierDismissible: false,
          pageBuilder: (context, animation, secondaryAnimation) {
            return EmergencyAlertModal(
              remainingStudents: remainingStudents,
              onManualCheck: () {
                Navigator.pop(context);
                _setDirection('DROPOFF');
              },
              onConfirmClear: () async {
                Navigator.pop(context);
                await _completeTripAndShowSuccess(alightedCount, absentCount);
              },
            );
          },
        );
      } else {
        await _completeTripAndShowSuccess(alightedCount, absentCount);
      }
    } catch (e) {
      debugPrint('Lỗi chốt chuyến: $e');
    }
  }

  Future<void> _completeTripAndShowSuccess(
      int alightedCount, int absentCount) async {
    final nowTime = DateTime.now();
    final formattedEndTime =
        "${nowTime.hour}:${nowTime.minute.toString().padLeft(2, '0')}";

    final skippedText = absentCount == 0
        ? '0 điểm · đi đủ lộ trình'
        : '$absentCount điểm (bé nghỉ phép)';

    try {
      await _supabase
          .from('trips')
          .update({'status': 'COMPLETED'}).eq('trip_id', _activeTripId!);
    } catch (_) {
      await SyncService.enqueueUpdate(
        table: 'trips',
        values: {'status': 'COMPLETED'},
        matchColumn: 'trip_id',
        matchValue: _activeTripId!,
      );
      await SyncService.flush();
    }

    await OfflineStore.patchWhere(
        'today_trips_', 'trip_id', _activeTripId, {'status': 'COMPLETED'});
    await OfflineStore.removePrefix('active_trip_');

    if (mounted) {
      showGeneralDialog(
        context: context,
        barrierDismissible: false,
        pageBuilder: (context, animation, secondaryAnimation) {
          return TripSuccessModal(
            alightedCount: alightedCount,
            absentCount: absentCount,
            startTime: _tripStartTime,
            endTime: formattedEndTime,
            distance: _tripDistance,
            skippedStopsInfo: skippedText,
            onGoHome: () async {
              Navigator.pop(context);
              setState(() {
                _activeTripId = null;
                _attendanceList = [];
              });
              await _fetchAttendanceData();
            },
          );
        },
      );
    }
  }

  Color _getAvatarBg(String name) {
    final hash = name.hashCode.abs() % 4;
    switch (hash) {
      case 0:
        return const Color(0xFFDBEAFE);
      case 1:
        return const Color(0xFFFEF08A);
      case 2:
        return const Color(0xFFFEE2E2);
      default:
        return const Color(0xFFDCFCE7);
    }
  }

  Color _getAvatarTextColor(String name) {
    final hash = name.hashCode.abs() % 4;
    switch (hash) {
      case 0:
        return const Color(0xFF1D4ED8);
      case 1:
        return const Color(0xFFA16207);
      case 2:
        return const Color(0xFFB91C1C);
      default:
        return const Color(0xFF15803D);
    }
  }

  String _getDefaultStopName(String name) {
    final hash = name.hashCode.abs() % 5;
    const stops = [
      '12 Lê Duẩn',
      '88 Hàm Nghi',
      '23 Ông Ích Khiêm',
      '61 Điện Biên Phủ',
      '102 Hoàng Diệu'
    ];
    return stops[hash];
  }

  @override
  Widget build(BuildContext context) {
    if (!_isLoading && _activeTripId == null) {
      return _buildNotStartedView();
    }

    final query = _searchQuery.trim().toLowerCase();

    final filteredList = _attendanceList.where((item) {
      final status = item['raw_status'];
      bool matchTab = true;
      if (_selectedFilterIndex == 1) {
        matchTab = status == 'BOARDED' || status == 'ALIGHTED';
      } else if (_selectedFilterIndex == 2) {
        matchTab = status == 'PENDING';
      } else if (_selectedFilterIndex == 3) {
        matchTab = status == 'ABSENT';
      }

      if (!matchTab) return false;
      if (query.isEmpty) return true;

      final name = (item['name'] ?? '').toString().toLowerCase();
      final stop = (item['stop'] ?? '').toString().toLowerCase();
      return name.contains(query) || stop.contains(query);
    }).toList();

    final boardedCount =
        _attendanceList.where((e) => e['raw_status'] == 'BOARDED').length;
    final alightedCount =
        _attendanceList.where((e) => e['raw_status'] == 'ALIGHTED').length;
    final pendingCount =
        _attendanceList.where((e) => e['raw_status'] == 'PENDING').length;
    final absentCount =
        _attendanceList.where((e) => e['raw_status'] == 'ABSENT').length;
    final totalCount = _attendanceList.length;

    final currentCompleted = _directionMode == 'PICKUP'
        ? (boardedCount + alightedCount)
        : alightedCount;

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FC),
      body: Column(
        children: [
          _buildHeader(),

          // THANH CHUYỂN ĐỔI 2 CHIỀU: LÊN XE <-> XUỐNG XE
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xFFE2E8F0),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _buildDirectionTab(
                      mode: 'PICKUP',
                      icon: Icons.login_rounded,
                      label: 'LÊN XE (Tại nhà)',
                      activeColor: primaryColor,
                    ),
                  ),
                  Expanded(
                    child: _buildDirectionTab(
                      mode: 'DROPOFF',
                      icon: Icons.logout_rounded,
                      label: 'XUỐNG XE (Tại trường)',
                      activeColor: const Color(0xFFDC2626),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Ô TÌM KIẾM NHANH + CHIP LỌC TRẠNG THÁI
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                Container(
                  height: 42,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFDCE6F7)),
                  ),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: Color(0xFF0F172A),
                    ),
                    decoration: InputDecoration(
                      hintText: 'Tìm tên học sinh hoặc điểm đón...',
                      hintStyle: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF94A3B8),
                      ),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 20,
                        color: Color(0xFF64748B),
                      ),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : null,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildFilterChip('Tất cả', totalCount, 0),
                      _buildFilterChip(
                        _directionMode == 'PICKUP' ? 'Đã lên' : 'Đã vào lớp',
                        _directionMode == 'PICKUP'
                            ? (boardedCount + alightedCount)
                            : alightedCount,
                        1,
                      ),
                      _buildFilterChip('Chưa lên', pendingCount, 2),
                      _buildFilterChip('Nghỉ', absentCount, 3),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // DANH SÁCH HỌC SINH
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _fetchAttendanceData,
                    child: filteredList.isEmpty
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: const [
                              SizedBox(height: 80),
                              Icon(Icons.person_search_rounded,
                                  size: 48, color: Color(0xFF94A3B8)),
                              SizedBox(height: 10),
                              Center(
                                child: Text(
                                  'Không có học sinh nào phù hợp',
                                  style: TextStyle(
                                    color: Color(0xFF64748B),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            // Chừa khoảng đệm dưới 145px để nút Camera & Chatbot không đè lên học sinh cuối
                            padding: const EdgeInsets.fromLTRB(16, 2, 16, 145),
                            itemCount: filteredList.length,
                            itemBuilder: (context, index) {
                              return _buildStudentCard(filteredList[index]);
                            },
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildDirectionTab({
    required String mode,
    required IconData icon,
    required String label,
    required Color activeColor,
  }) {
    final bool selected = _directionMode == mode;
    return GestureDetector(
      onTap: () => _setDirection(mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 6,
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
              color: selected ? activeColor : const Color(0xFF64748B),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? activeColor : const Color(0xFF64748B),
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  fontSize: 12.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotStartedView() {
    final topPadding = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FC),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(20, topPadding + 18, 20, 24),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [primaryDark, primaryColor],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Điểm danh học sinh',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Bấm "Bắt đầu chuyến" tại tab Chuyến xe để mở danh sách điểm danh.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _fetchAttendanceData,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 32),
                children: [
                  const SizedBox(height: 90),
                  Center(
                    child: Container(
                      width: 86,
                      height: 86,
                      decoration: const BoxDecoration(
                        color: Color(0xFFDBEAFE),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.directions_bus_rounded,
                        size: 44,
                        color: primaryColor,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Chuyến xe chưa bắt đầu',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Khi nhà trường đã phân công chuyến cho bạn, vào tab Chuyến xe và bấm "Bắt đầu chuyến" để bắt đầu điểm danh.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    final topPadding = MediaQuery.of(context).padding.top;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, topPadding + 14, 16, 22),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [primaryDark, primaryColor],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(30)),
        boxShadow: [
          BoxShadow(
            color: Color(0x261E3A8A),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _tripType,
                        style: const TextStyle(
                          color: Color(0xFFFDE047),
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _licensePlate,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Điểm danh học sinh',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _routeName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // NÚT CHỐT CHUYẾN
          Container(
            height: 40,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: const LinearGradient(
                colors: [Color(0xFFEF4444), Color(0xFFDC2626)],
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: ElevatedButton.icon(
              onPressed: _checkAndFinishTrip,
              icon: const Icon(Icons.verified_rounded,
                  color: Colors.white, size: 16),
              label: const Text(
                'CHỐT CHUYẾN',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 12,
                  letterSpacing: 0.3,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, int count, int index) {
    final isSelected = _selectedFilterIndex == index;
    return Padding(
      padding: const EdgeInsets.only(right: 8.0),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => setState(() => _selectedFilterIndex = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: isSelected ? primaryColor : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected ? primaryColor : const Color(0xFFDCE6F7),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: isSelected ? Colors.white : const Color(0xFF334155),
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(width: 5),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: isSelected
                      ? Colors.white.withValues(alpha: 0.22)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: isSelected ? Colors.white : const Color(0xFF475569),
                    fontWeight: FontWeight.w800,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStudentCard(Map<String, dynamic> student) {
    final String name = student['name'];
    final String stop = student['stop'] ?? '';
    final String statusTag = student['statusTag'] ?? '';
    final bool isAi = student['isAi'] == true;
    final String initials = _getInitials(name);
    final String rawStatus = student['raw_status'];
    final Color avatarBg = student['avatarBg'];
    final Color avatarTextColor = student['avatarTextColor'];

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F5)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1E3A8A).withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: avatarBg,
            child: Text(
              initials,
              style: TextStyle(
                color: avatarTextColor,
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14.5,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    const Icon(Icons.location_on_outlined,
                        size: 13, color: Color(0xFF64748B)),
                    const SizedBox(width: 3),
                    Expanded(
                      child: Text(
                        stop,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                if (statusTag.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (isAi)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Icon(Icons.auto_awesome_rounded,
                              size: 12, color: primaryColor),
                        ),
                      Text(
                        statusTag,
                        style: TextStyle(
                          color: isAi ? primaryColor : const Color(0xFF94A3B8),
                          fontSize: 11.5,
                          fontWeight:
                              isAi ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          _buildStatusBadge(student, rawStatus),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(Map<String, dynamic> student, String rawStatus) {
    bool needAction = (_directionMode == 'PICKUP' && rawStatus == 'PENDING') ||
        (_directionMode == 'DROPOFF' && rawStatus == 'BOARDED');

    if (needAction) {
      final bool isPickup = _directionMode == 'PICKUP';
      return ElevatedButton.icon(
        onPressed: () => _markAttendanceManual(student),
        icon: Icon(
          isPickup ? Icons.how_to_reg_rounded : Icons.logout_rounded,
          size: 15,
        ),
        label: Text(
          isPickup ? 'Lên xe' : 'Xuống xe',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor:
              isPickup ? const Color(0xFFEFF6FF) : const Color(0xFFFEF2F2),
          foregroundColor:
              isPickup ? primaryColor : const Color(0xFFDC2626),
          elevation: 0,
          side: BorderSide(
            color: isPickup
                ? const Color(0xFF93C5FD)
                : const Color(0xFFFCA5A5),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    }

    Color bgColor;
    Color textColor;
    IconData statusIcon;
    String statusText;

    if (rawStatus == 'ALIGHTED') {
      bgColor = const Color(0xFFDCFCE7);
      textColor = const Color(0xFF15803D);
      statusIcon = Icons.check_circle_rounded;
      statusText = 'Đã vào lớp';
    } else if (rawStatus == 'BOARDED') {
      bgColor = const Color(0xFFFEF9C3);
      textColor = const Color(0xFFA16207);
      statusIcon = Icons.directions_bus_rounded;
      statusText = 'Đã lên xe';
    } else if (rawStatus == 'ABSENT') {
      bgColor = const Color(0xFFF1F5F9);
      textColor = const Color(0xFF475569);
      statusIcon = Icons.event_busy_rounded;
      statusText = 'Nghỉ phép';
    } else {
      bgColor = const Color(0xFFF8FAFC);
      textColor = const Color(0xFF64748B);
      statusIcon = Icons.schedule_rounded;
      statusText = 'Chưa lên xe';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(statusIcon, size: 13, color: textColor),
          const SizedBox(width: 4),
          Text(
            statusText,
            style: TextStyle(
              color: textColor,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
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
    return '';
  }
}