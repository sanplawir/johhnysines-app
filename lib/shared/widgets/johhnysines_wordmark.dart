import 'package:flutter/material.dart';

import '../../core/config/johhnysines.dart';

class JohhnySinesWordmark extends StatelessWidget {
  const JohhnySinesWordmark({
    super.key,
    this.markSize = 28,
    this.fontSize = 21,
  });

  final double markSize;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: JohhnySines.name,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: markSize,
            height: markSize,
            decoration: BoxDecoration(
              color: colors.primary,
              borderRadius: BorderRadius.circular(markSize * .26),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.play_arrow_rounded,
              size: markSize * .74,
              color: colors.onPrimary,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              JohhnySines.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w700,
                letterSpacing: -.7,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
