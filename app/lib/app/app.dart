import 'package:material_ui/material_ui.dart';

import 'app_signals.dart';
import 'shell/home_shell.dart';
import 'theme/app_theme.dart';

class MwEnglishApp extends StatelessWidget {
  const MwEnglishApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppSignals.themeMode,
      builder: (context, mode, _) {
        return MaterialApp(
          title: 'MW English',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          home: const HomeShell(),
        );
      },
    );
  }
}
