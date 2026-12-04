import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// A monospace code sample with a copy button.
class CodeBlock extends StatelessWidget {
  const CodeBlock(this.code, {super.key});

  final String code;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      // The button sits beside the code, not over it: a line wider than the
      // card scrolls, and would otherwise run under the button.
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
              child: SelectableText(
                code,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.4),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Copy code',
            iconSize: 18,
            icon: const Icon(Icons.copy),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// One document source: what it is for, the code, and a button to try it.
class SourceCard extends StatelessWidget {
  const SourceCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.code,
    required this.onOpen,
    this.extra,
  });

  final IconData icon;
  final String title;
  final String description;
  final String code;
  final VoidCallback onOpen;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
                FilledButton.tonal(onPressed: onOpen, child: Text('Open $title')),
              ],
            ),
            const SizedBox(height: 8),
            Text(description, style: theme.textTheme.bodyMedium),
            if (extra != null) ...<Widget>[const SizedBox(height: 12), extra!],
            const SizedBox(height: 12),
            CodeBlock(code),
          ],
        ),
      ),
    );
  }
}

/// A tappable feature tile on the home screen.
class FeatureTile extends StatelessWidget {
  const FeatureTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primaryContainer,
          foregroundColor: theme.colorScheme.onPrimaryContainer,
          child: Icon(icon),
        ),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

/// A section heading on the home screen.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
      child: Text(
        title.toUpperCase(),
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}

/// A callback the viewer reported, for the playground's event log.
class ViewerEvent {
  ViewerEvent(this.name, this.detail) : time = DateTime.now();

  final String name;
  final String detail;
  final DateTime time;
}

/// Newest-first list of [ViewerEvent]s.
class EventLog extends StatelessWidget {
  const EventLog({super.key, required this.events, required this.onClear});

  final List<ViewerEvent> events;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (events.isEmpty) {
      return const Center(child: Text('Callbacks appear here as the viewer reports them.'));
    }
    return Column(
      children: <Widget>[
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: onClear,
            icon: const Icon(Icons.delete_sweep_outlined, size: 18),
            label: const Text('Clear'),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: events.length,
            itemBuilder: (BuildContext context, int index) {
              final ViewerEvent event = events[events.length - 1 - index];
              final String time =
                  '${event.time.minute.toString().padLeft(2, '0')}:'
                  '${event.time.second.toString().padLeft(2, '0')}.'
                  '${(event.time.millisecond ~/ 100)}';
              return ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                leading: Text(time, style: theme.textTheme.labelSmall),
                title: Text(
                  event.name,
                  style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600),
                ),
                subtitle: event.detail.isEmpty ? null : Text(event.detail),
              );
            },
          ),
        ),
      ],
    );
  }
}
