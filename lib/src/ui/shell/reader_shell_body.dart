import 'package:flutter/material.dart';
import '../../localization/app_strings.dart';
import '../../models/reader_settings.dart';
import '../../state/reader_controller.dart';
import '../../theme/app_theme.dart';
import '../views/settings_view.dart';
import '../widgets/navigation_sidebar.dart';
import '../workspace/reader_layout_policy.dart';
import 'inline_banner.dart';
import 'main_canvas.dart';
import 'shell_motion.dart';

class ReaderShellBody extends StatelessWidget {
  const ReaderShellBody({
    super.key,
    required this.controller,
    required this.layout,
    required this.header,
    required this.workspace,
    required this.settingsOpen,
    required this.railCollapsed,
    required this.onOpenSettings,
    required this.onCloseSettings,
  });

  final ReaderController controller;
  final ReaderLayout layout;
  final Widget header;
  final Widget workspace;
  final bool settingsOpen;
  final bool railCollapsed;
  final VoidCallback onOpenSettings;
  final VoidCallback onCloseSettings;

  @override
  Widget build(BuildContext context) {
    final palette = AppTheme.paletteOf(context);
    final mobilePageBackground = palette.shellBackground;
    final compact = layout.compact;
    final useRail = layout.rail;
    final usePortraitMobileHome = layout.mobileRestyled;
    final useFlatDesktopContentSurface =
        !compact &&
        controller.settings.desktopContentSurfaceMode ==
            DesktopContentSurfaceMode.flat;
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: Column(
            children: <Widget>[
              header,
              Expanded(
                child: Row(
                  children: <Widget>[
                    if (!compact)
                      NavigationSidebar(
                        controller: controller,
                        collapsed: controller.settings.desktopSidebarCollapsed,
                        showCollapseToggle: true,
                        onOpenSettings: onOpenSettings,
                        onToggleCollapse: () {
                          controller.setDesktopSidebarCollapsed(
                            !controller.settings.desktopSidebarCollapsed,
                          );
                        },
                      ),
                    if (useRail)
                      NavigationSidebar(
                        controller: controller,
                        collapsed: railCollapsed,
                        showCollapseToggle: false,
                      ),
                    Expanded(
                      child: AnimatedContainer(
                        duration: shellMotionDuration,
                        curve: shellMotionCurve,
                        color: usePortraitMobileHome
                            ? mobilePageBackground
                            : palette.chromeBackground,
                        padding: EdgeInsets.fromLTRB(
                          usePortraitMobileHome
                              ? 0
                              : compact
                              ? 6
                              : 10,
                          usePortraitMobileHome
                              ? 0
                              : compact
                              ? 6
                              : 6,
                          usePortraitMobileHome
                              ? 0
                              : compact
                              ? 6
                              : controller.settings.desktopSidebarCollapsed
                              ? 12
                              : 10,
                          usePortraitMobileHome
                              ? 0
                              : compact
                              ? 6
                              : 10,
                        ),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(
                            end: compact
                                ? 0
                                : controller.settings.desktopSidebarCollapsed
                                ? 1
                                : 0,
                          ),
                          duration: shellMotionDuration,
                          curve: shellMotionCurve,
                          child: MainCanvas(
                            compact: compact,
                            mobileRestyled: usePortraitMobileHome,
                            flatDesktopSurface: useFlatDesktopContentSurface,
                            child: Column(
                              children: <Widget>[
                                if (controller.errorMessage != null)
                                  InlineBanner(
                                    icon: Icons.warning_amber_rounded,
                                    text: controller.errorMessage!,
                                    kind: BannerKind.error,
                                    compact: compact,
                                    onClose: controller.clearError,
                                  ),
                                if (controller.statusMessage != null)
                                  InlineBanner(
                                    icon: Icons.sync_rounded,
                                    text: controller.statusMessage!,
                                    kind: BannerKind.info,
                                    compact: compact,
                                    onClose: controller.clearStatus,
                                  ),
                                if (controller.canCancelManualRefresh)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      onPressed: controller.cancelManualRefresh,
                                      icon: const Icon(
                                        Icons.stop_circle_outlined,
                                      ),
                                      label: Text(
                                        context.strings.cancelRefresh,
                                      ),
                                    ),
                                  ),
                                Expanded(child: workspace),
                              ],
                            ),
                          ),
                          builder:
                              (
                                BuildContext context,
                                double value,
                                Widget? child,
                              ) {
                                return Transform.translate(
                                  offset: Offset(compact ? 0 : value * 4, 0),
                                  child: child,
                                );
                              },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (!compact)
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !settingsOpen,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 420),
                reverseDuration: const Duration(milliseconds: 300),
                switchInCurve: const Cubic(0.2, 0.9, 0.24, 1),
                switchOutCurve: const Cubic(0.32, 0, 0.67, 0),
                layoutBuilder:
                    (Widget? currentChild, List<Widget> previousChildren) {
                      return Stack(
                        fit: StackFit.expand,
                        children: <Widget>[...previousChildren, ?currentChild],
                      );
                    },
                transitionBuilder: (Widget child, Animation<double> animation) {
                  final Animation<double> fade = CurvedAnimation(
                    parent: animation,
                    curve: const Interval(0.0, 0.88),
                  );
                  final Animation<double> scale =
                      Tween<double>(begin: 0.965, end: 1).animate(
                        CurvedAnimation(
                          parent: animation,
                          curve: const Cubic(0.2, 0.9, 0.24, 1),
                        ),
                      );
                  final Animation<Offset> slide =
                      Tween<Offset>(
                        begin: const Offset(0, 0.028),
                        end: Offset.zero,
                      ).animate(
                        CurvedAnimation(
                          parent: animation,
                          curve: const Cubic(0.2, 0.9, 0.24, 1),
                        ),
                      );
                  final Animation<double> blurLift =
                      Tween<double>(begin: 0.992, end: 1).animate(
                        CurvedAnimation(
                          parent: animation,
                          curve: const Interval(0.18, 1.0),
                        ),
                      );

                  return FadeTransition(
                    opacity: fade,
                    child: SlideTransition(
                      position: slide,
                      child: ScaleTransition(
                        scale: scale,
                        child: ScaleTransition(scale: blurLift, child: child),
                      ),
                    ),
                  );
                },
                child: settingsOpen
                    ? SettingsView(
                        key: const ValueKey<String>('desktop-settings-overlay'),
                        controller: controller,
                        onClose: onCloseSettings,
                      )
                    : const SizedBox.shrink(
                        key: ValueKey<String>('desktop-settings-empty'),
                      ),
              ),
            ),
          ),
      ],
    );
  }
}
