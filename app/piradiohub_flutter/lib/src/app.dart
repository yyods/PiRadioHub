import 'package:flutter/material.dart';

import 'api/piradiohub_api.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'theme/app_theme.dart';

class PiRadioHubApp extends StatelessWidget {
  const PiRadioHubApp({super.key, this.api});

  final PiRadioHubApiClient? api;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PiRadioHub',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: DashboardScreen(api: api),
    );
  }
}
