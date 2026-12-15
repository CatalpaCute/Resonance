import 'package:flutter/material.dart';
import '../../models/app_route.dart';
import '../../state/reader_controller.dart';
import '../shell/resize_handle.dart';
import '../shell/workspace_pane.dart';
import '../widgets/article_list_panel.dart';
import '../widgets/article_reader_panel.dart';
import '../widgets/motion.dart';
import '../widgets/onboarding_welcome_panel.dart';
import '../widgets/source_panel.dart';

class DesktopWorkspace extends StatelessWidget {
  const DesktopWorkspace({
    super.key,
    required this.controller,
    required this.focusedReader,
    required this.focusMode,
    required this.onToggleFocusMode,
  });
  final ReaderController controller;
  final bool focusedReader;
  final bool focusMode;
  final VoidCallback onToggleFocusMode;

  @override
  Widget build(BuildContext context) {
    if (controller.isFirstLaunchEmptyLibrary &&
        controller.currentRoute == AppRouteId.allArticles) {
      return WorkspacePane(
        child: OnboardingWelcomePanel(controller: controller, compact: false),
      );
    }
    if (focusedReader) return _buildDesktopFocusedWorkspace();
    final hasArticle = controller.selectedArticle != null;
    final focused = focusMode && hasArticle;
    final sources = SourcePanel(controller: controller, compact: false);
    final list = ArticleListPanel(controller: controller, compact: false);
    final reader = WorkspacePane(
      child: ArticleReaderPanel(
        controller: controller,
        compact: false,
        focusMode: focused,
        onToggleFocusMode: onToggleFocusMode,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = _DesktopPaneLayout(constraints.maxWidth, hasArticle);
        return ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final width = layout.listWidth(controller.articleListPaneWidth);
            return Row(
              children: [
                _pane(layout.sourceWidth, focused, sources),
                _pane(width, focused, list),
                if (!focused)
                  MouseRegion(
                    cursor: SystemMouseCursors.resizeColumn,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (details) {
                        final preferred = controller.articleListPaneWidth;
                        final current = layout.listWidth(preferred);
                        final next = layout.listWidth(
                          current + details.delta.dx,
                        );
                        if (next != current) {
                          controller.setArticleListPaneWidth(next);
                        }
                      },
                      child: const SizedBox(
                        width: _DesktopPaneLayout.dividerWidth,
                        child: Center(child: ResizeHandle()),
                      ),
                    ),
                  ),
                Expanded(child: reader),
              ],
            );
          },
        );
      },
    );
  }

  // Animate focus independently so a window resize takes effect on this frame.
  Widget _pane(double width, bool focused, Widget child) {
    return ClipRect(
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: focused ? 0.0 : 1.0),
        duration: kFluidMotionDuration,
        curve: kFluidMotionCurve,
        builder: (context, fraction, child) => SizedBox(
          width: width * fraction,
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: width,
            maxWidth: width,
            child: child,
          ),
        ),
        child: AnimatedOpacity(
          opacity: focused ? 0 : 1,
          duration: kFluidMotionFastDuration,
          curve: kFluidMotionCurve,
          child: IgnorePointer(
            ignoring: focused,
            child: WorkspacePane(showTrailingDivider: true, child: child),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopFocusedWorkspace() {
    return Row(
      children: <Widget>[
        SizedBox(
          width: 248,
          child: WorkspacePane(
            showTrailingDivider: true,
            child: SourcePanel(controller: controller, compact: false),
          ),
        ),
        Expanded(
          child: WorkspacePane(
            child: ArticleListPanel(controller: controller, compact: false),
          ),
        ),
      ],
    );
  }
}

class _DesktopPaneLayout {
  _DesktopPaneLayout(double width, bool hasArticle)
    : _available = width - dividerWidth - (hasArticle ? 280 : 0);

  static const double dividerWidth = 10;
  static const double _minList = 280;
  final double _available;

  double get sourceWidth => (_available - _minList).clamp(200, 248);

  double listWidth(double preferred) => (_available - sourceWidth).clamp(
    _minList,
    preferred.clamp(_minList, 520),
  );
}
