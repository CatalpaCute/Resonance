import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/article.dart';
import '../../models/reader_settings.dart';
import '../../state/reader_controller.dart';

bool handleReaderShortcut(
  KeyDownEvent event, {
  required ReaderController controller,
  required bool focusMode,
  required VoidCallback toggleFocusMode,
  required VoidCallback showShortcuts,
}) {
  final keyboard = HardwareKeyboard.instance;
  if (event.logicalKey == LogicalKeyboardKey.escape && focusMode) {
    toggleFocusMode();
    return true;
  }
  if (keyboard.isControlPressed ||
      keyboard.isMetaPressed ||
      keyboard.isAltPressed) {
    return false;
  }
  if (event.character == '?' ||
      (event.logicalKey == LogicalKeyboardKey.slash &&
          keyboard.isShiftPressed)) {
    showShortcuts();
    return true;
  }
  if (keyboard.isShiftPressed) {
    return false;
  }

  final LogicalKeyboardKey key = event.logicalKey;
  if (key == LogicalKeyboardKey.keyJ) {
    return _selectAdjacentDesktopArticle(controller, 1);
  }
  if (key == LogicalKeyboardKey.keyK) {
    return _selectAdjacentDesktopArticle(controller, -1);
  }
  if (key == LogicalKeyboardKey.keyR) {
    unawaited(controller.refreshAllFeeds());
    return true;
  }
  final Article? selected = controller.selectedArticle;
  if (selected == null) {
    return false;
  }
  if (key == LogicalKeyboardKey.keyM) {
    unawaited(controller.toggleReadState(selected));
    return true;
  }
  if (key == LogicalKeyboardKey.keyS) {
    unawaited(controller.toggleStarred(selected));
    return true;
  }
  if (key == LogicalKeyboardKey.keyB) {
    unawaited(controller.toggleSavedForLater(selected));
    return true;
  }
  if (key == LogicalKeyboardKey.keyF) {
    toggleFocusMode();
    return true;
  }
  if (key == LogicalKeyboardKey.keyE) {
    unawaited(controller.toggleFullTextForArticle(selected));
    return true;
  }
  return false;
}

bool isTextInputFocused() {
  final BuildContext? focusContext =
      FocusManager.instance.primaryFocus?.context;
  if (focusContext == null) {
    return false;
  }
  return focusContext.widget is EditableText ||
      focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
}

bool _selectAdjacentDesktopArticle(ReaderController controller, int delta) {
  final List<Article> articles = controller.visibleArticles;
  if (articles.isEmpty) {
    return false;
  }
  final String? currentId = controller.selectedArticleId;
  final int currentIndex = currentId == null
      ? -1
      : articles.indexWhere((Article item) => item.id == currentId);
  final int nextIndex = currentIndex < 0
      ? (delta > 0 ? 0 : articles.length - 1)
      : (currentIndex + delta).clamp(0, articles.length - 1);
  if (nextIndex == currentIndex) {
    return false;
  }
  final bool openInReaderRoute =
      controller.settings.desktopWorkspaceMode ==
      DesktopWorkspaceMode.focusedReader;
  controller.selectArticle(
    articles[nextIndex],
    openInReaderRoute: openInReaderRoute,
  );
  return true;
}
