import 'package:material_ui/material_ui.dart';

/// What keeps a server's ticked tools from working, said before Send.
class ToolWarning extends StatelessWidget {
  const ToolWarning(this.why, {super.key});
  final List<String> why;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 22,
            child: Text(
              '!',
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
          ),
          Expanded(
            child: Text(
              why.join('\n'),
              style: TextStyle(color: color, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
