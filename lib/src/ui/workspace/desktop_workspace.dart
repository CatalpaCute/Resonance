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

class DesktopWorkspace extends StatefulWidget {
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
  State<DesktopWorkspace> createState() => _DesktopWorkspaceState();
}

class _DesktopWorkspaceState extends State<DesktopWorkspace> {
  bool _resizingListPane = false;
  ReaderController get controller => widget.controller;

  @override
  Widget build(BuildContext context) {
    if (controller.isFirstLaunchEmptyLibrary &&
        controller.currentRoute == AppRouteId.allArticles) {
      return WorkspacePane(
        child: OnboardingWelcomePanel(controller: controller, compact: false),
      );
    }
    if (widget.focusedReader) return _buildDesktopFocusedWorkspace();
    final bool focusMode =
        widget.focusMode && controller.selectedArticle != null;
    return Row(
      children: <Widget>[
        ClipRect(
          child: AnimatedContainer(
            duration: kFluidMotionDuration,
            curve: kFluidMotionCurve,
            width: focusMode ? 0 : 248,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: 248,
              maxWidth: 248,
              child: AnimatedOpacity(
                opacity: focusMode ? 0 : 1,
                duration: kFluidMotionFastDuration,
                curve: kFluidMotionCurve,
                child: IgnorePointer(
                  ignoring: focusMode,
                  child: WorkspacePane(
                    showTrailingDivider: true,
                    child: SourcePanel(controller: controller, compact: false),
                  ),
                ),
              ),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: controller,
          child: AnimatedOpacity(
            opacity: focusMode ? 0 : 1,
            duration: kFluidMotionFastDuration,
            curve: kFluidMotionCurve,
            child: IgnorePointer(
              ignoring: focusMode,
              child: WorkspacePane(
                showTrailingDivider: true,
                child: ArticleListPanel(controller: controller, compact: false),
              ),
            ),
          ),
          builder: (context, child) => ClipRect(
            child: AnimatedContainer(
              duration: _resizingListPane
                  ? Duration.zero
                  : kFluidMotionDuration,
              curve: kFluidMotionCurve,
              width: focusMode ? 0 : controller.articleListPaneWidth,
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: controller.articleListPaneWidth,
                maxWidth: controller.articleListPaneWidth,
                child: child,
              ),
            ),
          ),
        ),
        if (!focusMode)
          MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) {
                setState(() {
                  _resizingListPane = true;
                });
              },
              onHorizontalDragUpdate: (DragUpdateDetails details) {
                controller.setArticleListPaneWidth(
                  controller.articleListPaneWidth + details.delta.dx,
                );
              },
              onHorizontalDragEnd: (_) {
                setState(() {
                  _resizingListPane = false;
                });
              },
              onHorizontalDragCancel: () {
                setState(() {
                  _resizingListPane = false;
                });
              },
              child: const SizedBox(
                width: 10,
                child: Center(child: ResizeHandle()),
              ),
            ),
          ),
        Expanded(
          child: WorkspacePane(
            child: ArticleReaderPanel(
              controller: controller,
              compact: false,
              focusMode: focusMode,
              onToggleFocusMode: widget.onToggleFocusMode,
            ),
          ),
        ),
      ],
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
