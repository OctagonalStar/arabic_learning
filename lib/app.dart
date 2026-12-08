// 应用外壳：MyApp（初始化 FutureBuilder + 主题 MaterialApp）、
// MyHomePage / _MyHomePageState（桌面侧边导航与移动底部导航的自适应外壳）。
// 引导逻辑（日志/窗口/后台任务/runApp）位于 lib/main.dart。

import 'package:arabic_learning/core/adaptive.dart' show AdaptiveData, AdaptiveScope;
import 'package:arabic_learning/core/extensions.dart';
import 'package:arabic_learning/core/statics.dart' show StaticsVar;
import 'package:arabic_learning/screens/home/home_screen.dart';
import 'package:arabic_learning/screens/policy/leading_screen.dart' show PolicyPage;
import 'package:arabic_learning/screens/learning/learning_screen.dart' show LearningPage;
import 'package:arabic_learning/screens/setting/setting_screen.dart' show SettingPage;
import 'package:arabic_learning/screens/test/test_screen.dart' show TestPage;
import 'package:arabic_learning/package_replacement/fake_dart_io.dart' if (dart.library.io) 'dart:io' as io;
import 'package:arabic_learning/services/app_data.dart' show AppData;
import 'package:arabic_learning/services/global_state.dart' show Global;
import 'package:arabic_learning/services/update_service.dart' show UpdateService;
import 'package:arabic_learning/widgets/update_sheet.dart' show showUpdateSheet;
import 'package:arabic_learning/theme/tokens.dart' show AppMotion;
import 'package:arabic_learning/widgets/feedback.dart' show LoadingIndicator;
import 'package:arabic_learning/widgets/kit.dart';
import 'package:arabic_learning/widgets/motion.dart' show CrossFadeSwitcher;
import 'package:arabic_learning/theme/markdown_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  /// 记忆化的初始化 Future：只在 initState 中创建一次。
  /// Global.init() 内部会 notifyListeners()，若在 build 中创建，
  /// 每次重建都会生成新 Future 并重复初始化（重复解析/写入配置）。
  late Future<bool> _initFuture;

  @override
  void initState() {
    super.initState();
    _initFuture = context.read<Global>().init();
  }

  /// 重试初始化：Global 失败时已自清缓存，这里拿到的是全新一轮初始化。
  void _retryInit() {
    final Future<bool> next = context.read<Global>().init();
    setState(() {
      _initFuture = next;
    });
  }

  /// 初始化期间（加载/失败）用主题 surface 色，与主界面底色一致。
  Color _initSurface(Global global) {
    final bool platformDark = WidgetsBinding
            .instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
    return (platformDark ? global.darkThemeData : global.lightThemeData)
        .colorScheme
        .surface;
  }

  /// 初始化失败页：surface 语义色与加载页一致，避免永久停在加载动画。
  Widget _buildInitError(Global global, Object error) {
    final Color surface = _initSurface(global);
    return Directionality(
      key: const ValueKey<String>('app-init-error'),
      textDirection: TextDirection.ltr,
      child: Material(
        color: surface,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  "初始化失败",
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  error.toString(),
                  maxLines: 6,
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _retryInit,
                  child: const Text("重试"),
                ),
                const SizedBox(height: 12),
                const Text(
                  "若反复失败，请检查存储空间或导出备份后重装",
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.read<Global>().uiLogger.fine("收到应用层构建请求");
    return FutureBuilder(
        future: _initFuture,
        initialData: false,
        builder: (context, asyncSnapshot) {
          final Global global = context.read<Global>();
          final Widget child;
          if (asyncSnapshot.hasError) {
            child = _buildInitError(global, asyncSnapshot.error!);
          } else if(!(asyncSnapshot.data??false)) {
            child = Container(
              key: const ValueKey<String>('app-loading'),
              width: double.infinity,
              height: double.infinity,
              color: _initSurface(global),
              child: const Center(child: LoadingIndicator()),
            );
          } else {
            child = Consumer<Global>(
              key: const ValueKey<String>('app-content'),
              builder: (context, global, child) => MaterialApp(
                title: StaticsVar.appName,
                theme: global.lightThemeData,
                darkTheme: global.darkThemeData,
                themeMode: global.themeMode,
                // 主题色 / 深浅色切换走统一动效 token，切换过程平滑过渡。
                themeAnimationDuration: AppMotion.medium,
                themeAnimationCurve: AppMotion.emphasizedCurve,
                // 在 MaterialApp 之下、Navigator 之上下发响应式数据：
                // home 与所有 push 出的路由共享同一份 AdaptiveData，
                // 取代原先在 build 期写 AppData().isWideScreen 的副作用。
                // 文字缩放上限夹在 1.5：系统更大字号下固定高度卡片不再被撑爆，
                // 主体可读性优先，长文案交给各页面的滚动与 FittedBox 兜底。
                // AdaptiveScope 在最外层读取原始尺寸，顺序不受影响。
                builder: (context, child) => AdaptiveScope(
                  data: AdaptiveData.fromMediaQuery(context),
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.5,
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
                home: const MyHomePage()
              )
            );
          }
          // 加载 → 主界面交叉淡入：两种状态携带不同 key 才会触发切换动画，
          // FutureBuilder 的等待/完成语义保持不变。
          return CrossFadeSwitcher(child: child);
        }
      );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key});

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

/// 导航目的地定义：桌面端 NavigationRail 与移动端 NavigationBar 共用
class _NavItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;

  const _NavItem({required this.icon, required this.selectedIcon, required this.label});
}

const List<_NavItem> _navItems = [
  _NavItem(icon: Icons.home_outlined, selectedIcon: Icons.home, label: '主页'),
  _NavItem(icon: Icons.book_outlined, selectedIcon: Icons.book, label: '学习'),
  _NavItem(icon: Icons.edit_outlined, selectedIcon: Icons.edit, label: '测试'),
  _NavItem(icon: Icons.settings_applications_outlined, selectedIcon: Icons.settings_applications, label: '设置'),
];

class _MyHomePageState extends State<MyHomePage> {
  final PageController _pageController = PageController(initialPage: 0);
  int get _index => tempDes == null ? _pageController.hasClients ? (_pageController.page??0).round() : 0 : tempDes!;
  int? tempDes;
  int? tempFrom;
  bool _startupPromptsScheduled = false;
  bool _notificationPermissionAsked = false;
  late void Function(void Function() fn) railState;

  void _onNavigationTapped(int index) {
    if (_index == index) return;
    tempFrom = _index;
    tempDes = index;
    _pageController.animateToPage(
      index,
      duration: AppMotion.medium,
      curve: AppMotion.standardCurve,
    ).whenComplete(() {tempDes = null;tempFrom = null;});
  }

  @override
  void dispose(){
    _pageController.dispose();
    super.dispose();
  }

  /// 启动提示调度：先自动检查更新（仅 Android 且开关开启），命中新版本时弹出
  /// 底部更新提示；用户处理完后再顺延展示「更新日志」，避免两个底部弹窗叠加。
  void _scheduleStartupPrompts(Global global) {
    if (_startupPromptsScheduled) return;
    _startupPromptsScheduled = true;
    final bool needChangeLog = global.updateLogRequire;
    if (needChangeLog) {
      global.updateLogRequire = false;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      // 通知权限：仅在启动提示阶段请求一次，不在 build 中创建插件实例。
      // 当前配置无「推送总开关」，保持原有 Android 平台无条件请求的行为。
      if (!_notificationPermissionAsked && !kIsWeb && io.Platform.isAndroid) {
        _notificationPermissionAsked = true;
        FlutterLocalNotificationsPlugin()
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }
      if (!kIsWeb &&
          io.Platform.isAndroid &&
          AppData().config.regular.autoCheckUpdate) {
        final UpdateService update = UpdateService();
        await update.check();
        if (!mounted) return;
        if (update.shouldPromptOnStartup) {
          context.read<Global>().uiLogger.info("启动检查发现新版本，弹出更新提示");
          await showUpdateSheet(context);
        }
      }
      if (!mounted || !needChangeLog) return;
      final String changeLog = await rootBundle.loadString('CHANGELOG.md');
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        shape: RoundedSuperellipseBorder(side: BorderSide(width: 1.0, color: Theme.of(context).colorScheme.onSurface), borderRadius: StaticsVar.br),
        enableDrag: true,
        // 允许点外部 / 返回键关闭；弹窗内仍保留「知道了」按钮作为明确出口。
        isDismissible: true,
        isScrollControlled: true,
        builder: (context) {
          context.read<Global>().uiLogger.info("构建更新日志通知");
          return Column(
            children: [
              TextContainer(text: "更新内容 软件版本: ${StaticsVar.appVersion.zfill(6)}"),
              SizedBox(
                height: MediaQuery.of(context).size.height * 0.8,
                child: Markdown(data: changeLog, styleSheet: markdownStyleSheet(context))
              ),
              Button(
                onPressed: () {
                  Navigator.pop(context);
                },
                child: Text("知道了")
              )
            ],
          );
        },
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    context.read<Global>().uiLogger.fine("构建 MyHomePage");
    final Global global = context.watch<Global>();

    if(AppData().isFirstStart) {
      return PolicyPage(isUpdate: false);
    } else if (AppData().config.lastTermVersion != StaticsVar.termVersion) {
      return PolicyPage(isUpdate: true);
    }

    // 启动提示：自动检查更新（Android）优先，其次顺延更新日志。
    _scheduleStartupPrompts(global);
    const List<Widget> pages = <Widget>[
      HomePage(),
      LearningPage(),
      TestPage(),
      SettingPage(),
    ];
    // 悬浮导航的高度与底距独立计算：矮窗口下 0.07 屏高不足 48dp，触控会不达标。
    final Size screen = MediaQuery.sizeOf(context);
    final double navBarBottom = clampDouble(screen.height * 0.03, 8.0, 24.0);
    final double navBarHeight = clampDouble(screen.height * 0.07, 56.0, 72.0);
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(_index == 0 ? StaticsVar.appName : _navItems[_index].label),
        actions: [
          if(kIsWeb && !AppData().config.regular.hideAppDownloadButton)
            TextButton.icon(
              icon: const Icon(Icons.add_to_home_screen),
              label: const Text('下载 APP'),
              onPressed: () {
                launchUrl(Uri.parse("https://github.com/OctagonalStar/arabic_learning/releases/latest"));
              },
            ),
        ],
      ),
      body: SafeArea(
        top: false, 
        child: Stack(
          children: [
            // 悬浮导航覆盖在内容之上，页面需预留同等底部空间，否则滚动末尾会被遮挡。
            Padding(
              padding: EdgeInsets.only(bottom: navBarHeight + navBarBottom),
              child: PageView(
                controller: _pageController,
                onPageChanged: (_) => railState((){}),
                children: pages,
              ),
            ),
            StatefulBuilder(
              builder: (context, setLocalState) {
                railState = setLocalState;
                final double width = clampDouble(screen.width * 0.80, 100, 500);
                return Positioned(
                  width:  width,
                  left: (screen.width - width)/2,
                  bottom: navBarBottom,
                  height: navBarHeight,
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.all(Radius.circular(50.0)),
                      color: Theme.of(context).colorScheme.onInverseSurface
                    ),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.0, end: _index.toDouble()), 
                      duration: AppMotion.medium, 
                      curve: AppMotion.standardCurve,
                      builder: (context, value, child) {
                        // 过渡进度归一化到 0..1，宽度/内边距/标签显隐都写成它的连续函数：
                        // 首帧与末帧不会跳变（旧写法在 t=0 会让源项突然变宽 5%）。
                        final int? from = tempFrom;
                        final int? to = tempDes;
                        final bool moving = from != null && to != null && from != to;
                        final double progress = moving ? ((value - from) / (to - from)).clamp(0.0, 1.0) : 0.0;
                        const double selectedShare = 0.35;
                        const double normalShare = 0.20;
                        const double selectedPad = 20.0;
                        const double normalPad = 10.0;

                        double itemWidth(int i) {
                          if (!moving) return width * (i == _index ? selectedShare : normalShare);
                          if (i == from) return width * (selectedShare + (normalShare - selectedShare) * progress);
                          if (i == to) return width * (normalShare + (selectedShare - normalShare) * progress);
                          return width * normalShare;
                        }

                        double itemPadding(int i) {
                          if (!moving) return i == _index ? selectedPad : normalPad;
                          if (i == from) return selectedPad + (normalPad - selectedPad) * progress;
                          if (i == to) return normalPad + (selectedPad - normalPad) * progress;
                          return normalPad;
                        }

                        // 目标项先亮标签、源项后收标签，中间短暂同现，避免文字硬切。
                        bool showLabel(int i) {
                          if (!moving) return i == _index;
                          if (i == to) return progress > 0.2;
                          if (i == from) return progress < 0.5;
                          return false;
                        }

                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            for (final int i in List.generate(_navItems.length, (index) => index))
                              SizedBox(
                                // 宽度必须落在 Button 外层：FilledButton 自带 64dp 最小宽度，
                                // 只在内层 Container 上设宽度会被该下限撑破（360dp 屏溢出）。
                                // 高度固定为 48dp 触控下限，矮窗口下也不会缩到不可点。
                                width: itemWidth(i),
                                height: navBarHeight - 8,
                                child: Tooltip(
                                  message: _navItems[i].label,
                                  child: Button(
                                    onPressed: () {
                                      _onNavigationTapped(i);
                                    },
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(50.0))),
                                    backgroundColor: Colors.transparent,
                                    shadowColor: Colors.transparent,
                                    padding: EdgeInsetsGeometry.all(0),
                                    child: Container(
                                      // 撑满导航项高度：胶囊底色由这层 Container 画，
                                      // 不显式给高度时只有图标那么高，看起来像一条细缝。
                                      height: double.infinity,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.all(Radius.circular(50.0)),
                                        color: i == _index ? Theme.of(context).colorScheme.onPrimary : null
                                      ),
                                      padding: EdgeInsets.symmetric(vertical: navBarHeight * 0.015, horizontal: itemPadding(i)),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                        children: [
                                          Icon(
                                            i == _index ? _navItems[i].selectedIcon : _navItems[i].icon,
                                            size: width * 0.07
                                          ),
                                          if(showLabel(i))
                                            Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: Text(_navItems[i].label, style: Theme.of(context).textTheme.headlineSmall, overflow: TextOverflow.fade)))
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              )
                          ]
                        );
                      }
                    ),
                  ),
                );
              }
            ),
          ],
        )
      ),
    );
  }
}
