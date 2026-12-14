import 'package:flutter/material.dart';
import '../../models/app_route.dart';
import '../../state/reader_controller.dart';
import '../widgets/article_list_panel.dart';
import '../widgets/article_reader_panel.dart';
import '../widgets/source_panel.dart';
import 'compact_reader_deck.dart';

class CompactWorkspace extends StatelessWidget {
  const CompactWorkspace({
    super.key,
    required this.controller,
    required this.homeScroll,
    required this.bookmarksScroll,
    required this.filterExpanded,
    required this.onFilterChanged,
    required this.searchResults,
    required this.mobileRestyled,
  });

  final ReaderController controller;
  final ScrollController homeScroll;
  final ScrollController bookmarksScroll;
  final bool filterExpanded;
  final ValueChanged<bool> onFilterChanged;
  final Widget? searchResults;
  final bool mobileRestyled;

  @override
  Widget build(BuildContext context) {
    if (searchResults != null) return searchResults!;
    if (controller.currentRoute == AppRouteId.allArticles ||
        controller.currentRoute == AppRouteId.readerDetail) {
      // Keep the compact home list alive while the reader opens on top of it,
      // so Android back can return to the exact previous scroll position.
      return CompactReaderDeck(
        showReader:
            controller.compactReaderOpen && controller.selectedArticle != null,
        list: ArticleListPanel(
          controller: controller,
          compact: true,
          animateEntrance: false,
          mobileRestyled: mobileRestyled,
          scrollController: homeScroll,
          topContent: CompactSourceFilterHeader(
            controller: controller,
            mobileRestyled: mobileRestyled,
            expanded: filterExpanded,
            onExpandedChanged: onFilterChanged,
          ),
        ),
        reader: ArticleReaderPanel(
          controller: controller,
          compact: true,
          // Keep the deck slide as the main page motion, but still allow the
          // reader body itself to replay its light entrance so opening an
          // article doesn't feel like an instant hard swap.
          animateEntrance: true,
          onBack: controller.closeCompactReader,
        ),
      );
    }
    if (controller.currentRoute == AppRouteId.bookmarks) {
      return ArticleListPanel(
        controller: controller,
        compact: true,
        mobileRestyled: mobileRestyled,
        topContent: mobileRestyled
            ? CompactBookmarkFilterHeader(controller: controller)
            : null,
        scrollController: bookmarksScroll,
      );
    }
    return ArticleListPanel(
      controller: controller,
      compact: true,
      mobileRestyled: mobileRestyled,
    );
  }
}
