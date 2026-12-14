import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../widgets/motion.dart';

class CompactReaderDeck extends StatelessWidget {
  const CompactReaderDeck({
    super.key,
    required this.showReader,
    required this.list,
    required this.reader,
  });

  final bool showReader;
  final Widget list;
  final Widget reader;

  @override
  Widget build(BuildContext context) {
    final bool disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final Duration duration = disableAnimations
        ? Duration.zero
        : kFluidMotionDuration;

    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: AnimatedSlide(
            duration: duration,
            curve: kFluidMotionCurve,
            offset: showReader ? const Offset(-0.16, 0) : Offset.zero,
            child: AnimatedOpacity(
              duration: duration,
              curve: kFluidMotionCurve,
              opacity: showReader ? 0.6 : 1.0,
              child: IgnorePointer(
                ignoring: showReader,
                child: TickerMode(enabled: !showReader, child: list),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedContainer(
              duration: duration,
              curve: kFluidMotionCurve,
              color: showReader
                  ? Colors.black.withValues(alpha: 0.16)
                  : Colors.transparent,
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !showReader,
            child: AnimatedSlide(
              duration: duration,
              curve: kFluidMotionCurve,
              offset: showReader ? Offset.zero : const Offset(1.02, 0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppTheme.paletteOf(context).shellBackground,
                  boxShadow: <BoxShadow>[
                    if (showReader)
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.16),
                        blurRadius: 24,
                        spreadRadius: -2,
                        offset: const Offset(-6, 0),
                      ),
                  ],
                ),
                child: TickerMode(enabled: showReader, child: reader),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
