import 'package:flutter/material.dart';
import 'package:mobile_app/features/home/presentation/pages/driver/driver_dashboard_page.dart';
import 'package:mobile_app/features/trips/presentation/pages/driver/driver_trip_history_page.dart';
import 'package:mobile_app/features/profile/presentation/pages/driver/driver_profile_page.dart';

class DriverShell extends StatefulWidget {
  const DriverShell({super.key});

  @override
  State<DriverShell> createState() => _DriverShellState();
}

class _DriverShellState extends State<DriverShell> {
  int _index = 0;

  static const _pages = [
    DriverDashboardPage(),     // Tab 0: Chuyến xe được phân công hôm nay
    DriverTripHistoryPage(),   // Tab 1: Lịch sử chuyến đã hoàn thành
    DriverProfilePage(),       // Tab 2: Hồ sơ cá nhân & đổi mật khẩu
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _index, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFFFEF08A), // Vàng nhạt School Bus
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.directions_bus_outlined),
            selectedIcon: Icon(Icons.directions_bus_rounded, color: Color(0xFF1D4ED8)),
            label: 'Chuyến hôm nay',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_rounded),
            selectedIcon: Icon(Icons.history_rounded, color: Color(0xFF1D4ED8)),
            label: 'Lịch sử',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded, color: Color(0xFF1D4ED8)),
            label: 'Cá nhân',
          ),
        ],
      ),
    );
  }
}