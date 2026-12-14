import 'package:flutter/material.dart';

class KeepAlivePhonePage extends StatefulWidget {
  const KeepAlivePhonePage({super.key, required this.child});

  final Widget child;

  @override
  State<KeepAlivePhonePage> createState() => _KeepAlivePhonePageState();
}

class _KeepAlivePhonePageState extends State<KeepAlivePhonePage>
    with AutomaticKeepAliveClientMixin<KeepAlivePhonePage> {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
