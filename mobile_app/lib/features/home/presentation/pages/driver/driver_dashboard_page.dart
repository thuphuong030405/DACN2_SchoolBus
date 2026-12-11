import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

typedef TripRow = Map<String, dynamic>;

class DriverDashboardPage extends StatefulWidget {
  const DriverDashboardPage({super.key});

  @override
  State<DriverDashboardPage> createState() => _DriverDashboardPageState();
}

class _DriverDashboardPageState extends State<DriverDashboardPage> {
  final _supabase = Supabase.instance.client;
  late Future<List<TripRow>> _tripsFuture;
  String _driverName = 'Tài xế';

  Timer? _gpsTimer;
  String? _activeGpsTripId;
  bool _isTrackingGps = false;
  String _gpsStatusText = 'Chưa kích hoạt GPS';

  @override
  void initState() {
    super.initState();
    _tripsFuture = _loadTodayAssignedTrips();
  }

  @override
  void dispose() {
    _gpsTimer?.cancel();
    super.dispose();
  }

  Future<List<TripRow>> _loadTodayAssignedTrips() async {
    final currentUser = _supabase.auth.currentUser;
    final userId = currentUser?.id;
    if (userId == null) return [];

    final driverRow = await _supabase
        .from('drivers')
        .select('driver_id, users(full_name)')
        .eq('user_id', userId)
        .maybeSingle();

    final actualDriverId = driverRow?['driver_id'];
    final userObj = driverRow?['users'] as Map<String, dynamic>?;
    final fetchedName = (userObj?['full_name'] ??
            currentUser?.userMetadata?['full_name'] ??
            '')
        .toString()
        .trim();

    if (mounted) {
      setState(() {
        _driverName = fetchedName.isNotEmpty ? fetchedName : 'Tài xế';
      });
    }

    if (actualDriverId == null) return [];

    final today = DateTime.now().toIso8601String().split('T').first;

    final data = await _supabase
        .from('trips')
        .select('''
          trip_id, trip_date, trip_type, status, start_at, end_at,
          buses(bus_code, license_plate, vehicle_model, capacity),
          routes(route_id, route_code, route_name, description, route_stops(stop_id, stop_name, address, stop_order, estimated_time, is_active)),
          teachers(teacher_id, teacher_code, users(full_name, phone))
        ''')
        .eq('driver_id', actualDriverId)
        .eq('trip_date', today)
        .order('start_at', ascending: true);

    final trips = List<TripRow>.from(data);

    // Tự động bật/tắt phát GPS theo chuyến đang chạy (IN_PROGRESS)
    final inProgressTrip = trips.cast<TripRow?>().firstWhere(
          (t) => (t?['status'] ?? '').toString().toUpperCase() == 'IN_PROGRESS',
          orElse: () => null,
        );

    if (inProgressTrip != null) {
      _startGpsTracking(inProgressTrip['trip_id'].toString());
    } else {
      _stopGpsTracking();
    }

    return trips;
  }

  // =========================================================
  // DỊCH VỤ PHÁT TỌA ĐỘ GPS THỰC LÊN SUPABASE (MỖI 5 GIÂY)
  // =========================================================

  Future<void> _startGpsTracking(String tripId) async {
    if (_activeGpsTripId == tripId && _gpsTimer != null && _gpsTimer!.isActive) {
      return;
    }

    _gpsTimer?.cancel();
    _activeGpsTripId = tripId;

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) {
        setState(() {
          _isTrackingGps = false;
          _gpsStatusText = 'Vui lòng bật GPS trên thiết bị';
        });
      }
      return;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      if (mounted) {
        setState(() {
          _isTrackingGps = false;
          _gpsStatusText = 'Chưa cấp quyền vị trí GPS';
        });
      }
      return;
    }

    // Gửi ngay lần đầu tiên
    await _pushCurrentLocation(tripId);

    // Lặp lại mỗi 5 giây
    _gpsTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _pushCurrentLocation(tripId);
    });
  }

  Future<void> _pushCurrentLocation(String tripId) async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );

      final speedKmh = pos.speed >= 0 ? (pos.speed * 3.6) : 0.0;
      final heading = (pos.heading >= 0 && pos.heading < 360) ? pos.heading : 0.0;

      await _supabase.from('gps_locations').insert({
        'trip_id': tripId,
        'latitude': pos.latitude,
        'longitude': pos.longitude,
        'speed': double.parse(speedKmh.toStringAsFixed(1)),
        'heading': double.parse(heading.toStringAsFixed(1)),
        'accuracy': double.parse(pos.accuracy.toStringAsFixed(1)),
        'recorded_at': DateTime.now().toUtc().toIso8601String(),
      });

      if (mounted) {
        setState(() {
          _isTrackingGps = true;
          _gpsStatusText =
              'Đang phát GPS (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})';
        });
      }
    } catch (e) {
      debugPrint('Lỗi gửi GPS: $e');
      if (mounted) {
        setState(() {
          _isTrackingGps = false;
          _gpsStatusText = 'Mất tín hiệu GPS tạm thời';
        });
      }
    }
  }

  void _stopGpsTracking() {
    _gpsTimer?.cancel();
    _gpsTimer = null;
    _activeGpsTripId = null;
    if (mounted) {
      setState(() {
        _isTrackingGps = false;
        _gpsStatusText = 'Chưa kích hoạt GPS';
      });
    }
  }

  void _refreshTrips() {
    setState(() {
      _tripsFuture = _loadTodayAssignedTrips();
    });
  }

  String _formatTime(dynamic isoString) {
    if (isoString == null) return '--:--';
    final dt = DateTime.tryParse(isoString.toString())?.toLocal();
    if (dt == null) return isoString.toString();
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  String _formatTodayDate() {
    final now = DateTime.now();
    return 'Ngày ${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
  }

  Future<void> _callTeacher(String? phone) async {
    if (phone == null || phone.isEmpty) return;
    final uri = Uri.parse('tel:$phone');
    if (await canLaunchUrl(uri)) await launchUrl(uri);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FC),
      body: FutureBuilder<List<TripRow>>(
        future: _tripsFuture,
        builder: (context, snapshot) {
          final trips = snapshot.data ?? [];

          return RefreshIndicator(
            onRefresh: () async => _refreshTrips(),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(20, 52, 20, 26),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFF1E3A8A), Color(0xFF2563EB)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    margin: const EdgeInsets.only(bottom: 10),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: Colors.white.withValues(alpha: 0.22),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.account_circle_rounded,
                                          color: Color(0xFFFACC15),
                                          size: 16,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            'Tài xế: $_driverName',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Text(
                                    'Lịch chạy hôm nay',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 23,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _formatTodayDate(),
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.85),
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Container(
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: IconButton(
                                onPressed: _refreshTrips,
                                icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                                tooltip: 'Làm mới lịch chạy',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _headerStat(
                                Icons.directions_bus_filled_rounded,
                                '${trips.length}',
                                'Tổng chuyến',
                              ),
                              Container(
                                width: 1,
                                height: 28,
                                color: Colors.white.withValues(alpha: 0.25),
                              ),
                              _headerStat(
                                Icons.play_circle_fill_rounded,
                                '${trips.where((t) => t['status'] == 'IN_PROGRESS').length}',
                                'Đang chạy',
                              ),
                              Container(
                                width: 1,
                                height: 28,
                                color: Colors.white.withValues(alpha: 0.25),
                              ),
                              _headerStat(
                                Icons.check_circle_rounded,
                                '${trips.where((t) => t['status'] == 'COMPLETED').length}',
                                'Hoàn thành',
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (snapshot.connectionState == ConnectionState.waiting)
                  const SliverFillRemaining(
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (snapshot.hasError)
                  SliverFillRemaining(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text('Không tải được lịch chạy: ${snapshot.error}'),
                      ),
                    ),
                  )
                else if (trips.isEmpty)
                  SliverFillRemaining(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: const BoxDecoration(
                              color: Color(0xFFEFF6FF),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.event_available_rounded,
                              size: 42,
                              color: Color(0xFF1D4ED8),
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Hôm nay chưa có chuyến được phân công',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Kéo xuống để cập nhật lịch chạy mới nhất',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
                    sliver: SliverList.separated(
                      itemCount: trips.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 16),
                      itemBuilder: (context, i) => _buildTripCard(trips[i]),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _headerStat(IconData icon, String value, String label) {
    return Row(
      children: [
        Icon(icon, color: const Color(0xFFFACC15), size: 20),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 16,
              ),
            ),
            Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTripCard(TripRow trip) {
    final bus = trip['buses'] ?? {};
    final route = trip['routes'] ?? {};
    final teacherObj = trip['teachers'] ?? {};
    final teacherUser = teacherObj['users'] ?? {};
    final status = (trip['status'] ?? 'SCHEDULED').toString().toUpperCase();

    final List stops = (List.from(route['route_stops'] ?? []))
        .where((s) => s['is_active'] != false)
        .toList()
      ..sort((a, b) => (a['stop_order'] ?? 0).compareTo(b['stop_order'] ?? 0));

    final isMorning = (trip['trip_type'] ?? '').toString().toUpperCase() == 'MORNING';

    Color statusBg;
    Color statusFg;
    String statusText;
    switch (status) {
      case 'IN_PROGRESS':
        statusBg = const Color(0xFFDCFCE7);
        statusFg = const Color(0xFF15803D);
        statusText = 'Đang chạy';
        break;
      case 'COMPLETED':
        statusBg = const Color(0xFFE0E7FF);
        statusFg = const Color(0xFF4338CA);
        statusText = 'Hoàn thành';
        break;
      case 'CANCELLED':
        statusBg = const Color(0xFFFEE2E2);
        statusFg = const Color(0xFFB91C1C);
        statusText = 'Đã hủy';
        break;
      default:
        statusBg = const Color(0xFFF1F5F9);
        statusFg = const Color(0xFF475569);
        statusText = 'Chờ khởi hành';
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFDCE6F7)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1E3A8A).withValues(alpha: 0.07),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: isMorning ? const Color(0xFFFEF9C3) : const Color(0xFFDBEAFE),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isMorning ? Icons.wb_sunny_rounded : Icons.nights_stay_rounded,
                        size: 14,
                        color: isMorning ? const Color(0xFFB45309) : const Color(0xFF1D4ED8),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        isMorning ? 'Đón sáng' : 'Trả chiều',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          color: isMorning ? const Color(0xFFB45309) : const Color(0xFF1D4ED8),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: statusBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    statusText,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      color: statusFg,
                    ),
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E3A8A),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    bus['license_plate'] ?? 'Chưa gán',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Hiển thị trạng thái phát GPS trực tiếp khi chuyến đang chạy
                if (status == 'IN_PROGRESS') ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: _isTrackingGps
                          ? const Color(0xFFECFDF5)
                          : const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _isTrackingGps
                            ? const Color(0xFFA7F3D0)
                            : const Color(0xFFFDE68A),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _isTrackingGps
                              ? Icons.gps_fixed_rounded
                              : Icons.gps_not_fixed_rounded,
                          size: 16,
                          color: _isTrackingGps
                              ? const Color(0xFF059669)
                              : const Color(0xFFD97706),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _gpsStatusText,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: _isTrackingGps
                                  ? const Color(0xFF065F46)
                                  : const Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            route['route_name'] ?? 'Tuyến đường chưa đặt tên',
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          if (bus['vehicle_model'] != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              '${bus['vehicle_model']} • ${bus['capacity'] ?? '--'} chỗ',
                              style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFBFDBFE)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.access_time_filled_rounded,
                              size: 15, color: Color(0xFF1D4ED8)),
                          const SizedBox(width: 5),
                          Text(
                            '${_formatTime(trip['start_at'])} - ${_formatTime(trip['end_at'])}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                              color: Color(0xFF1D4ED8),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        radius: 20,
                        backgroundColor: Color(0xFFDBEAFE),
                        child: Icon(Icons.school_rounded, color: Color(0xFF1D4ED8), size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Giáo viên phụ trách',
                              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              teacherUser['full_name'] ?? 'Chưa phân công giáo viên',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14.5,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (teacherUser['phone'] != null)
                        IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFF16A34A),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => _callTeacher(teacherUser['phone']),
                          icon: const Icon(Icons.call_rounded, size: 18),
                          tooltip: 'Gọi giáo viên',
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Icon(Icons.route_rounded, size: 18, color: Color(0xFF1D4ED8)),
                    const SizedBox(width: 6),
                    Text(
                      'Lộ trình điểm dừng (${stops.length} trạm)',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ...List.generate(stops.length, (idx) {
                  final stop = stops[idx];
                  final isFirst = idx == 0;
                  final isLast = idx == stops.length - 1;
                  final estRaw = (stop['estimated_time'] ?? '').toString();
                  final estFormatted = estRaw.length >= 5 ? estRaw.substring(0, 5) : estRaw;

                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 28,
                          child: Column(
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: isFirst
                                      ? const Color(0xFF16A34A)
                                      : (isLast
                                          ? const Color(0xFFDC2626)
                                          : const Color(0xFF1D4ED8)),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '${stop['stop_order'] ?? idx + 1}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              if (!isLast)
                                Expanded(
                                  child: Container(
                                    width: 2,
                                    color: const Color(0xFFCBD5E1),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(bottom: isLast ? 0 : 14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        stop['stop_name'] ?? 'Điểm dừng',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                      if (stop['address'] != null)
                                        Text(
                                          stop['address'],
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (estFormatted.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      estFormatted,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 11.5,
                                        color: Color(0xFF1D4ED8),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}