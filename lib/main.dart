import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'config/edition.dart';
import 'data/archive_repository.dart';
import 'data/repository_factory.dart';
import 'state/archive_controller.dart';
import 'state/draft_controller.dart';
import 'theme/nebula_theme.dart';
import 'views/workspace_shell.dart';
import 'widgets/app_header.dart';
import 'widgets/linux_dpi_scale_web.dart'
    if (dart.library.io) 'widgets/linux_dpi_scale_native.dart';
import 'widgets/shield_logo.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repository = await openDefaultArchiveRepository();
  runApp(LianzhengApp(repository: repository));
}

class LianzhengApp extends StatefulWidget {
  const LianzhengApp({
    super.key,
    required this.repository,
    this.initialTab = WorkspaceTab.unit,
    this.allowEditOverride,
    this.allowRuleConfigOverride,
  });

  final ArchiveRepository repository;
  final WorkspaceTab initialTab;
  final bool? allowEditOverride;
  final bool? allowRuleConfigOverride;

  @override
  State<LianzhengApp> createState() => _LianzhengAppState();
}

class _LianzhengAppState extends State<LianzhengApp> {
  late final ArchiveController _archiveController;
  late final DraftController _draftController;

  @override
  void initState() {
    super.initState();
    _archiveController = ArchiveController(
      widget.repository,
      allowEditOverride: widget.allowEditOverride,
      allowRuleConfigOverride: widget.allowRuleConfigOverride,
    )..initialize();
    _draftController = DraftController(widget.repository)..initialize();
  }

  @override
  void dispose() {
    _archiveController.dispose();
    _draftController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '廉政档案管理工作台（$kEditionLabel）',
      debugShowCheckedModeBanner: false,
      theme: NebulaTheme.build(),
      builder: wrapLinuxDpiScale,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: ListenableBuilder(
        listenable: _archiveController,
        builder: (context, _) {
          if (_archiveController.loading) {
            return const Scaffold(
              body: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: NebulaColors.subtleAuraGradient,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ShieldLogo(size: 56),
                      SizedBox(height: 16),
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text(
                        '正在加载本地离线档案库...',
                        style: TextStyle(
                          color: NebulaColors.textSecondary,
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          return WorkspaceShell(
            archiveController: _archiveController,
            draftController: _draftController,
            initialTab: widget.initialTab,
          );
        },
      ),
    );
  }
}
