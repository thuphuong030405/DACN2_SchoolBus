import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/network/supabase_client.dart';
import 'core/offline/offline_store.dart'; // THÊM: chứa SyncService

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SupabaseService.init();

  SyncService.start();

  runApp(
    const ProviderScope(
      child: SchoolBusApp(),
    ),
  );
}