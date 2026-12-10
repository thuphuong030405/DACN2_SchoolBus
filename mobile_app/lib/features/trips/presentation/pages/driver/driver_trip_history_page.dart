import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef HistoryRow = Map<String, dynamic>;

class DriverTripHistoryPage extends StatefulWidget {
  const DriverTripHistoryPage({super.key});

  @override
  State<DriverTripHistoryPage> createState() => _DriverTripHistoryPageState();
}

class _DriverTripHistoryPageState extends State<DriverTripHistoryPage> {
  final _supabase = Supabase.instance.client;
  late Future<List<HistoryRow>> _historyFuture;

  @override
  void initState() {
    super.initState();
    _historyFuture = _fetchHistory();
  }

  Future<List<HistoryRow>> _fetchHistory() async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return [];

    final driverRow = await _supabase
        .from('drivers')
        .select('driver_id')
        .eq('user_id', userId)
        .maybeSingle();

    final actualDriverId = driverRow?['driver_id'];
    if (actualDriverId == null) return [];

    final res = await _supabase
        .from('trips')
        .select('''
          trip_id, trip_date, trip_type, start_at, end_at, status,
          buses(license_plate, vehicle_model),
          routes(route_name, route_code),
          teachers(users(full_name))
        ''')
        .eq('driver_id', actualDriverId)
        .eq('status', 'COMPLETED')
        .order('trip_date', ascending: false)
        .limit(50);

    return List<HistoryRow>.from(res);
  }

  void _refreshHistory() {
    setState(() {
      _historyFuture = _fetchHistory();
    });
  }

  String _formatTime(dynamic isoString) {
    if (isoString == null) return '--:--';
    final dt = DateTime.tryParse(isoString.toString())?.toLocal();
    if (dt == null) return isoString.toString();
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  String _formatDate(dynamic dateStr) {
    if (dateStr == null) return '--/--/----';
    final parts = dateStr.toString().split('-');
    if (parts.length == 3) return '${parts[2]}/${parts[1]}/${parts[0]}';
    return dateStr.toString();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FC),
      body: FutureBuilder<List<HistoryRow>>(
        future: _historyFuture,
        builder: (context, snapshot) {
          final items = snapshot.data ?? [];
          final morningCount = items
              .where((e) => (e['trip_type'] ?? '').toString().toUpperCase() == 'MORNING')
              .length;
          final afternoonCount = items.length - morningCount;

          return RefreshIndicator(
            onRefresh: () async => _refreshHistory(),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                // Header Gradient đồng bộ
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
                          children: [
                            const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Lịch sử chuyến xe',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 23,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                SizedBox(height: 4),
                                Text(
                                  'Danh sách các chuyến đã hoàn thành',
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: IconButton(
                                onPressed: _refreshHistory,
                                icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                                tooltip: 'Làm mới',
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
                              _statBadge(Icons.verified_rounded, '${items.length}', 'Đã chạy'),
                              Container(
                                  width: 1,
                                  height: 28,
                                  color: Colors.white.withValues(alpha: 0.25)),
                              _statBadge(
                                  Icons.wb_sunny_rounded, '$morningCount', 'Chuyến sáng'),
                              Container(
                                  width: 1,
                                  height: 28,
                                  color: Colors.white.withValues(alpha: 0.25)),
                              _statBadge(
                                  Icons.nights_stay_rounded, '$afternoonCount', 'Chuyến chiều'),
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
                        child: Text('Lỗi tải lịch sử: ${snapshot.error}'),
                      ),
                    ),
                  )
                else if (items.isEmpty)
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
                              Icons.history_toggle_off_rounded,
                              size: 42,
                              color: Color(0xFF1D4ED8),
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Chưa có chuyến xe nào hoàn thành',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Các chuyến hoàn thành sẽ tự động lưu tại đây',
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
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, i) {
                        final trip = items[i];
                        final routeName =
                            trip['routes']?['route_name'] ?? 'Tuyến xe buýt';
                        final plate = trip['buses']?['license_plate'] ?? '--';
                        final teacher =
                            trip['teachers']?['users']?['full_name'] ?? 'Không rõ';
                        final isMorning =
                            (trip['trip_type'] ?? '').toString().toUpperCase() ==
                                'MORNING';

                        return Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFFDCE6F7)),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF1E3A8A).withValues(alpha: 0.05),
                                blurRadius: 14,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: isMorning
                                          ? const Color(0xFFFEF9C3)
                                          : const Color(0xFFDBEAFE),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      isMorning ? 'Đón sáng' : 'Trả chiều',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 11.5,
                                        color: isMorning
                                            ? const Color(0xFFB45309)
                                            : const Color(0xFF1D4ED8),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _formatDate(trip['trip_date']),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  const Spacer(),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 9, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFDCFCE7),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.check_circle_rounded,
                                            size: 13, color: Color(0xFF15803D)),
                                        SizedBox(width: 4),
                                        Text(
                                          'Hoàn thành',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 11.5,
                                            color: Color(0xFF15803D),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      routeName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 16.5,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      plate,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12.5,
                                        color: Color(0xFF1E3A8A),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 20),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.school_outlined,
                                          size: 16, color: Color(0xFF64748B)),
                                      const SizedBox(width: 6),
                                      Text(
                                        'GV: $teacher',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Row(
                                    children: [
                                      const Icon(Icons.schedule_rounded,
                                          size: 15, color: Color(0xFF1D4ED8)),
                                      const SizedBox(width: 4),
                                      Text(
                                        '${_formatTime(trip['start_at'])} - ${_formatTime(trip['end_at'])}',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF1D4ED8),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _statBadge(IconData icon, String value, String label) {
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
}