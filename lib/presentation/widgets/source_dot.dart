import 'package:flutter/material.dart';

import '../../core/constants/app_constants.dart';

/// Titik warna aksen sumber, dipakai chip sumber dan label kartu riwayat
/// supaya sumber bisa dipindai dari warna tanpa membaca nama penuh.
class SourceDot extends StatelessWidget {
  const SourceDot({super.key, required this.source, this.size = 7});

  final MediaSource source;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: source.accentColor,
        shape: BoxShape.circle,
      ),
    );
  }
}
