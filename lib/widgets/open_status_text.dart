// "Aberto agora · fecha às 22:00" em verde, "Fechado · abre às 18:00" em
// vermelho, com ícone (não depende só da cor). Ver logic/open_status.dart.
import 'package:flutter/material.dart';

import '../logic/open_status.dart';

class OpenStatusText extends StatelessWidget {
  final OpenStatus status;
  const OpenStatusText(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    final label = openLabel(status);
    if (label.isEmpty) return const SizedBox.shrink();
    final open = status.open!;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = open
        ? (dark ? Colors.green.shade300 : Colors.green.shade700)
        : (dark ? Colors.red.shade300 : Colors.red.shade700);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(open ? Icons.schedule : Icons.do_not_disturb_on_outlined,
          size: 14, color: c),
      const SizedBox(width: 4),
      Flexible(
        child: Text(label,
            style: TextStyle(color: c, fontWeight: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
      ),
    ]);
  }
}
