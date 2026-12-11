import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:mobile_app/features/authentication/domain/entities/app_user.dart';
import 'package:mobile_app/features/authentication/presentation/providers/auth_providers.dart';
import 'package:mobile_app/features/authentication/presentation/pages/login_page.dart';
import 'package:mobile_app/features/trips/domain/entities/teacher_trip.dart';
import 'package:mobile_app/features/trips/presentation/providers/trip_provider.dart';

class TeacherHomePage extends ConsumerStatefulWidget {
  final AppUser user;
  final ValueNotifier<int>? refreshNotifier;
  final VoidCallback? onTripStarted;

  const TeacherHomePage({
    super.key,
    required this.user,
    this.refreshNotifier,
    this.onTripStarted,
  });

  static const Color primaryColor = Color(0xFF2563EB);
  static const Color primaryDark = Color(0xFF1E3A8A);

  @override
  ConsumerState<TeacherHomePage> createState() => _TeacherHomePageState();
}

class _TeacherHomePageState extends ConsumerState<TeacherHomePage> {
  bool isLoggingOut = false;
  String? _startingTripId; // chuyến đang được bấm "Bắt đầu"

  @override
  void initState() {
    super.initState();
    widget.refreshNotifier?.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.refreshNotifier?.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => ref.invalidate(teacherTodayTripsProvider);

  String _formatTodayDate() {
    final now = DateTime.now();
    return 'Ngày ${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
  }

  // =========================================================
  // BẮT ĐẦU CHUYẾN
  // =========================================================

  Future<void> _startTrip(TeacherTrip trip) async {
    if (_startingTripId != null) return;
    setState(() => _startingTripId = trip.tripId);

    try {
      final updated = await Supabase.instance.client
          .from('trips')
          .update({'status': 'IN_PROGRESS'})
          .eq('trip_id', trip.tripId)
          .eq('status', 'SCHEDULED') // chỉ bắt đầu được chuyến chưa chạy
          .select('trip_id');

      if (updated.isEmpty) {
        throw Exception(
          'Không bắt đầu được chuyến (không có quyền hoặc chuyến đã thay đổi).',
        );
      }

      ref.invalidate(teacherTodayTripsProvider);
      widget.onTripStarted?.call();

      _showMessage('Đã bắt đầu chuyến ${trip.title} • ${trip.routeName}',
          isError: false);
    } on PostgrestException catch (e) {
      _showMessage('Bắt đầu chuyến thất bại: ${e.message}', isError: true);
    } catch (e) {
      _showMessage(e.toString().replaceFirst('Exception: ', ''),
          isError: true);
    } finally {
      if (mounted) setState(() => _startingTripId = null);
    }
  }

  void _showMessage(String text, {required bool isError}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          backgroundColor:
              isError ? Colors.red.shade600 : Colors.green.shade600,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // =========================================================
  // ĐĂNG XUẤT
  // =========================================================

  Future<void> logout() async {
    if (isLoggingOut) return;

    setState(() => isLoggingOut = true);

    try {
      await Supabase.instance.client.auth.signOut();

      if (!mounted) return;

      ref.invalidate(currentUserProvider);

      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginPage()),
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đăng xuất thất bại: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => isLoggingOut = false);
    }
  }

  // =========================================================
  // BUILD
  // =========================================================

  @override
  Widget build(BuildContext context) {
    final tripsAsync = ref.watch(teacherTodayTripsProvider);
    final trips = tripsAsync.value ?? [];

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FC),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(teacherTodayTripsProvider.future),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: _buildHeader(trips),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 130),
              sliver: SliverToBoxAdapter(
                child: tripsAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 60),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (e, _) => _buildErrorBanner(),
                  data: _buildTripsContent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTripsContent(List<TeacherTrip> trips) {
    final current = trips.where((t) => t.isInProgress).toList();
    final scheduled = trips.where((t) => t.isScheduled).toList()
      ..sort((a, b) => a.startAt.compareTo(b.startAt));
    final completed = trips
        .where((t) => !t.isInProgress && !t.isScheduled)
        .toList()
      ..sort((a, b) => b.startAt.compareTo(a.startAt));

    final TeacherTrip? pendingStart =
        current.isEmpty && scheduled.isNotEmpty ? scheduled.first : null;
    final upcoming =
        pendingStart == null ? scheduled : scheduled.skip(1).toList();

    final TeacherTrip? lastCompleted =
        current.isEmpty && pendingStart == null && completed.isNotEmpty
            ? completed.first
            : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(
          lastCompleted != null ? 'Chuyến xe vừa hoàn thành' : 'Chuyến xe hiện tại',
          icon: lastCompleted != null
              ? Icons.verified_rounded
              : Icons.directions_bus_filled_rounded,
        ),
        const SizedBox(height: 12),
        if (current.isNotEmpty)
          ...current.map(_buildCurrentTripCard)
        else if (pendingStart != null)
          _buildPendingTripCard(pendingStart)
        else if (lastCompleted != null)
          _buildCompletedTripCard(lastCompleted)
        else
          _buildEmptyCard(
            icon: Icons.event_available_rounded,
            title: 'Chưa có chuyến được phân công',
            subtitle: 'Hôm nay bạn chưa có lịch đưa đón học sinh.',
          ),
        const SizedBox(height: 24),
        _buildSectionTitle('Chuyến xe sắp tới', icon: Icons.schedule_rounded),
        const SizedBox(height: 12),
        if (upcoming.isEmpty)
          _buildEmptyCard(
            icon: Icons.check_circle_outline_rounded,
            title: 'Không còn chuyến xe nào hôm nay',
            subtitle: 'Tất cả lịch trình trong ngày đã được hiển thị.',
          )
        else
          ...upcoming.map(
            (t) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _buildUpcomingTripCard(t),
            ),
          ),
      ],
    );
  }

  // =========================================================
  // HEADER (GRADIENT TRÀN VIỀN ĐỒNG BỘ APP)
  // =========================================================

  Widget _buildHeader(List<TeacherTrip> trips) {
    final topPadding = MediaQuery.of(context).padding.top;
    final inProgressCount = trips.where((t) => t.isInProgress).length;
    final scheduledCount = trips.where((t) => t.isScheduled).length;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, topPadding + 16, 20, 24),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [TeacherHomePage.primaryDark, TeacherHomePage.primaryColor],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
        boxShadow: [
          BoxShadow(
            color: Color(0x261E3A8A),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFFFACC15),
                    width: 2,
                  ),
                ),
                child: const CircleAvatar(
                  radius: 25,
                  backgroundColor: Colors.white,
                  child: Icon(
                    Icons.school_rounded,
                    size: 28,
                    color: TeacherHomePage.primaryColor,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Xin chào,',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.85),
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            'Giáo viên',
                            style: TextStyle(
                              color: Color(0xFFFDE047),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.user.fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatTodayDate(),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.8),
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.2),
                  ),
                ),
                child: IconButton(
                  onPressed: _refresh,
                  icon: const Icon(
                    Icons.notifications_none_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                  tooltip: 'Thông báo & Làm mới',
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
                  '$inProgressCount',
                  'Đang chạy',
                ),
                Container(
                  width: 1,
                  height: 28,
                  color: Colors.white.withValues(alpha: 0.25),
                ),
                _headerStat(
                  Icons.schedule_rounded,
                  '$scheduledCount',
                  'Chờ chạy',
                ),
              ],
            ),
          ),
        ],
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
                color: Colors.white.withValues(alpha: 0.82),
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      ],
    );
  }

  // =========================================================
  // ERROR / EMPTY / SECTION TITLE
  // =========================================================

  Widget _buildErrorBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.orange.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.wifi_off_rounded, color: Colors.orange.shade800),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Không tải được dữ liệu',
                    style: TextStyle(
                        fontWeight: FontWeight.bold, color: Colors.black87)),
                SizedBox(height: 3),
                Text('Kiểm tra kết nối mạng rồi kéo xuống để tải lại.',
                    style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
          TextButton(
            onPressed: () => ref.invalidate(teacherTodayTripsProvider),
            child: const Text('Thử lại'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: const Color(0xFF64748B), size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                    color: Color(0xFF334155),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(String title, {required IconData icon}) {
    return Row(
      children: [
        Icon(icon, size: 20, color: TeacherHomePage.primaryColor),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 17.5,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }

  // =========================================================
  // CHUYẾN CHƯA BẮT ĐẦU
  // =========================================================

  Widget _buildPendingTripCard(TeacherTrip trip) {
    final starting = _startingTripId == trip.tripId;
    final isMorning = trip.tripType.toUpperCase() == 'MORNING';

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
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
          // Thanh badge trên cùng của thẻ
          Container(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 11),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Row(
              children: [
                _buildShiftBadge(isMorning, trip.title),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF7ED),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'Chưa bắt đầu',
                    style: TextStyle(
                      color: Color(0xFFC2410C),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Spacer(),
                _buildLicenseBadge(trip.licensePlate),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  trip.routeName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17.5,
                    color: Color(0xFF0F172A),
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    children: [
                      _buildInfoRow(Icons.directions_bus_outlined,
                          'Biển số xe', trip.licensePlate),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Divider(height: 1, color: Color(0xFFE2E8F0)),
                      ),
                      _buildInfoRow(Icons.access_time_filled_rounded,
                          'Thời gian dự kiến', trip.timeRange),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  height: 50,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: const LinearGradient(
                      colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF2563EB).withValues(alpha: 0.32),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ElevatedButton.icon(
                    onPressed: starting ? null : () => _startTrip(trip),
                    icon: starting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 25),
                    label: Text(
                      starting ? 'Đang bắt đầu...' : 'Bắt đầu chuyến',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 15.5),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      foregroundColor: Colors.white,
                      disabledForegroundColor: Colors.white70,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(Icons.info_outline_rounded,
                        size: 15, color: Colors.grey.shade500),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Bấm "Bắt đầu chuyến" để mở danh sách điểm danh học sinh.',
                        style: TextStyle(
                            color: Colors.grey.shade600, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================
  // CHUYẾN ĐANG CHẠY
  // =========================================================

  Widget _buildCurrentTripCard(TeacherTrip trip) {
    final isMorning = trip.tripType.toUpperCase() == 'MORNING';

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFBBF7D0), width: 1.4),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF16A34A).withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 11),
            decoration: const BoxDecoration(
              color: Color(0xFFF0FDF4),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Row(
              children: [
                _buildShiftBadge(isMorning, trip.title),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 8, color: Color(0xFF16A34A)),
                      SizedBox(width: 5),
                      Text(
                        'Đang chạy',
                        style: TextStyle(
                          color: Color(0xFF15803D),
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                _buildLicenseBadge(trip.licensePlate),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  trip.routeName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17.5,
                    color: Color(0xFF0F172A),
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 14),
                _buildInfoRow(Icons.access_time_filled_rounded, 'Thời gian',
                    trip.timeRange),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Tiến độ điểm danh',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1E3A8A),
                            ),
                          ),
                          Text(
                            '${trip.attendedStudents}/${trip.totalStudents} học sinh',
                            style: const TextStyle(
                              color: TeacherHomePage.primaryColor,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: LinearProgressIndicator(
                          value: trip.progress,
                          minHeight: 10,
                          backgroundColor: Colors.white,
                          valueColor: const AlwaysStoppedAnimation(
                              TeacherHomePage.primaryColor),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        trip.remainingStudents == 0
                            ? 'Đã điểm danh đủ tất cả học sinh.'
                            : 'Còn ${trip.remainingStudents} học sinh chưa được điểm danh.',
                        style: const TextStyle(
                          color: Color(0xFF475569),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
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
    );
  }
  // =========================================================
  // CHUYẾN ĐÃ HOÀN THÀNH TRONG NGÀY
  // =========================================================

  Widget _buildCompletedTripCard(TeacherTrip trip) {
    final isMorning = trip.tripType.toUpperCase() == 'MORNING';

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFBFDBFE), width: 1.4),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1E3A8A).withValues(alpha: 0.06),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 11),
            decoration: const BoxDecoration(
              color: Color(0xFFEFF6FF),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Row(
              children: [
                _buildShiftBadge(isMorning, trip.title),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_rounded,
                          size: 13, color: Color(0xFF16A34A)),
                      SizedBox(width: 5),
                      Text(
                        'Đã hoàn thành',
                        style: TextStyle(
                          color: Color(0xFF15803D),
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                _buildLicenseBadge(trip.licensePlate),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  trip.routeName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17.5,
                    color: Color(0xFF0F172A),
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    children: [
                      _buildInfoRow(Icons.directions_bus_outlined,
                          'Biển số xe', trip.licensePlate),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Divider(height: 1, color: Color(0xFFE2E8F0)),
                      ),
                      _buildInfoRow(Icons.access_time_filled_rounded,
                          'Khung giờ chạy', trip.timeRange),
                      if (trip.totalStudents > 0) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Divider(height: 1, color: Color(0xFFE2E8F0)),
                        ),
                        _buildInfoRow(
                          Icons.how_to_reg_rounded,
                          'Kết quả điểm danh',
                          '${trip.attendedStudents}/${trip.totalStudents} học sinh',
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFBBF7D0)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.verified_user_rounded,
                          size: 16, color: Color(0xFF16A34A)),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Chuyến xe đã được đối soát và chốt an toàn trong ngày.',
                          style: TextStyle(
                            color: Color(0xFF166534),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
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
    );
  }

  Widget _buildShiftBadge(bool isMorning, String label) {
    return Container(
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
            color:
                isMorning ? const Color(0xFFB45309) : const Color(0xFF1D4ED8),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 12,
              color:
                  isMorning ? const Color(0xFFB45309) : const Color(0xFF1D4ED8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLicenseBadge(String licensePlate) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: TeacherHomePage.primaryDark,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        licensePlate,
        style: const TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 12.5,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 18, color: TeacherHomePage.primaryColor),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              color: Color(0xFF64748B),
              fontSize: 13.5,
            ),
          ),
        ),
        Text(
          value,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
            color: Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }

  // =========================================================
  // UPCOMING TRIP CARD
  // =========================================================

  Widget _buildUpcomingTripCard(TeacherTrip trip) {
    final isMorning = trip.tripType.toUpperCase() == 'MORNING';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFDCE6F7)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1E3A8A).withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isMorning
                  ? const Color(0xFFFEF9C3)
                  : const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              isMorning ? Icons.wb_sunny_rounded : Icons.nights_stay_rounded,
              color: isMorning
                  ? const Color(0xFFB45309)
                  : TeacherHomePage.primaryColor,
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      trip.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        trip.licensePlate,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  trip.routeName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF475569),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.access_time_rounded,
                        size: 13.5, color: TeacherHomePage.primaryColor),
                    const SizedBox(width: 4),
                    Text(
                      trip.timeRange,
                      style: const TextStyle(
                        color: TeacherHomePage.primaryColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
        ],
      ),
    );
  }
}