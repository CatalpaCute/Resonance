import 'dart:ui' as ui;

import 'package:flutter/material.dart';

const Duration kFluidMotionDuration = Duration(milliseconds: 320);
const Duration kFluidMotionFastDuration = Duration(milliseconds: 200);
const Curve kFluidMotionCurve = Cubic(0.16, 1.0, 0.3, 1.0);

/// Shared page/pane switcher for shell-level transitions.
///
/// Design intent: keep motion consistent across the app without spreading
/// one-off transition builders through each page.
class FluidAnimatedSwitcher extends StatelessWidget {
  const FluidAnimatedSwitcher({
    super.key,
    required this.child,
    this.duration = kFluidMotionDuration,
    this.reverseDuration = kFluidMotionFastDuration,
    this.slideOffset = const Offset(0.025, 0),
    this.alignment = Alignment.center,
    this.clipBehavior = Clip.hardEdge,
  });

  final Widget child;
  final Duration duration;
  final Duration reverseDuration;
  final Offset slideOffset;
  final AlignmentGeometry alignment;
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final bool disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disableAnimations) {
      return child;
    }

    return AnimatedSwitcher(
      duration: duration,
      reverseDuration: reverseDuration,
      switchInCurve: kFluidMotionCurve,
      switchOutCurve: const Cubic(0.38, 0.0, 0.24, 1.0),
      layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
        return Stack(
          alignment: alignment,
          clipBehavior: clipBehavior,
          children: <Widget>[
            ...previousChildren,
            ?currentChild,
          ],
        );
      },
      transitionBuilder: (Widget child, Animation<double> animation) {
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: slideOffset,
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// Replays a light entrance motion whenever [signature] changes.
///
/// This avoids cross-fading scroll views with the same controller, while still
/// softening article-set and selected-article changes.
class MotionEntrance extends StatefulWidget {
  const MotionEntrance({
    super.key,
    required this.signature,
    required this.child,
    this.duration = kFluidMotionDuration,
    this.offset = const Offset(0.018, 0),
  });

  final String signature;
  final Widget child;
  final Duration duration;
  final Offset offset;

  @override
  State<MotionEntrance> createState() => _MotionEntranceState();
}

class _MotionEntranceState extends State<MotionEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late Animation<double> _opacity;
  late Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1,
    );
    _buildAnimations();
  }

  @override
  void didUpdateWidget(covariant MotionEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
    if (oldWidget.offset != widget.offset) {
      _buildAnimations();
    }
    if (oldWidget.signature != widget.signature) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disableAnimations) {
      return widget.child;
    }

    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(
        position: _slide,
        child: widget.child,
      ),
    );
  }

  void _buildAnimations() {
    final CurvedAnimation curved = CurvedAnimation(
      parent: _controller,
      curve: kFluidMotionCurve,
    );
    _opacity = curved;
    _slide = Tween<Offset>(
      begin: widget.offset,
      end: Offset.zero,
    ).animate(curved);
  }
}

/// Unified dialog transition matching Resonance's calm scale-and-fade language.
Future<T?> showFluidDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
}) {
  final bool disableAnimations =
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  final String barrierLabel =
      MaterialLocalizations.of(context).modalBarrierDismissLabel;

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor: Colors.black.withValues(alpha: 0.44),
    useRootNavigator: useRootNavigator,
    transitionDuration:
        disableAnimations ? Duration.zero : kFluidMotionFastDuration,
    pageBuilder: (
      BuildContext dialogContext,
      Animation<double> animation,
      Animation<double> secondaryAnimation,
    ) {
      return builder(dialogContext);
    },
    transitionBuilder: (
      BuildContext dialogContext,
      Animation<double> animation,
      Animation<double> secondaryAnimation,
      Widget child,
    ) {
      if (disableAnimations) {
        return child;
      }
      final Animation<double> curved = CurvedAnimation(
        parent: animation,
        curve: kFluidMotionCurve,
        reverseCurve: Curves.easeIn,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Smoothly transitions numeric labels (e.g. unread counts) with tabular
/// figures and a subtle vertical nudge, avoiding horizontal layout jitter.
class FluidNumericText extends StatelessWidget {
  const FluidNumericText(
    this.text, {
    super.key,
    this.style,
    this.maxLines = 1,
    this.alignment = Alignment.centerLeft,
  });

  final String text;
  final TextStyle? style;
  final int maxLines;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    final TextStyle effectiveStyle = (style ?? const TextStyle()).copyWith(
      fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
    );
    final bool disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disableAnimations) {
      return Text(
        text,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: effectiveStyle,
      );
    }

    return ClipRect(
      child: AnimatedSwitcher(
        duration: kFluidMotionFastDuration,
        switchInCurve: kFluidMotionCurve,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
          return Stack(
            alignment: alignment,
            children: <Widget>[
              ...previousChildren,
              ?currentChild,
            ],
          );
        },
        transitionBuilder: (Widget child, Animation<double> animation) {
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.28),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: Text(
          text,
          key: ValueKey<String>(text),
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: effectiveStyle,
        ),
      ),
    );
  }
}
