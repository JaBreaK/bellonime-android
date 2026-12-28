import 'package:flutter/material.dart';
import '../../core/theme/app_tokens.dart';

/// Hero bersama: mati total saat sistem mematikan animasi (reduced motion).
class AppHero extends StatelessWidget {
  const AppHero({super.key, required this.tag, required this.child});

  final Object tag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return child;
    return Hero(tag: tag, child: child);
  }
}
