import 'package:flutter/material.dart';
import '../../state/reader_controller.dart';
import '../shell/resize_handle.dart';
import '../shell/workspace_pane.dart';
import '../widgets/article_list_panel.dart';
import '../widgets/article_reader_panel.dart';
import '../widgets/source_panel.dart';

class CompactMultiPaneWorkspace extends StatelessWidget {
  const CompactMultiPaneWorkspace({super.key, required this.controller});

  final ReaderController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _buildPanes(),
    );
  }

  Widget _buildPanes() {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        const double leftPaneWidth = 248;
        const double resizeHandleWidth = 10;
        const double minimumReaderPaneWidth = 420;
        final double minimumWorkspaceWidth =
            leftPaneWidth +
            controller.articleListPaneWidth +
            resizeHandleWidth +
            minimumReaderPaneWidth;
        final double workspaceWidth =
            constraints.maxWidth < minimumWorkspaceWidth
            ? minimumWorkspaceWidth
            : constraints.maxWidth;

        // Reuse the desktop workspace as-is, but wrap it in a horizontal
        // canvas so mobile users can opt into the same multi-pane workflow
        // without introducing a second implementation to maintain.
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: workspaceWidth,
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: leftPaneWidth,
                  child: WorkspacePane(
                    showTrailingDivider: true,
                    child: SourcePanel(controller: controller, compact: false),
                  ),
                ),
                SizedBox(
                  width: controller.articleListPaneWidth,
                  child: WorkspacePane(
                    showTrailingDivider: true,
                    child: ArticleListPanel(
                      controller: controller,
                      compact: false,
                    ),
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (DragUpdateDetails details) {
                    controller.setArticleListPaneWidth(
                      controller.articleListPaneWidth + details.delta.dx,
                    );
                  },
                  child: const SizedBox(
                    width: resizeHandleWidth,
                    child: Center(child: ResizeHandle()),
                  ),
                ),
                Expanded(
                  child: WorkspacePane(
                    child: ArticleReaderPanel(
                      controller: controller,
                      compact: false,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
