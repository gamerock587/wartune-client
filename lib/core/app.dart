import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/remote/remote_screen.dart';
import 'theme.dart';

class WartuneLauncherApp extends ConsumerWidget {
  const WartuneLauncherApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'Wartune Launcher',
      theme: AppTheme.dark(),
      home: const RemoteScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}
