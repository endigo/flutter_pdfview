import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:material_ui/material_ui.dart';

import 'engine_limits.dart';

/// How the reader shows a document.
@immutable
class DisplaySettings {
  const DisplaySettings({
    this.pageMode = PdfPageMode.single,
    this.horizontal = false,
    this.rightToLeft = false,
    this.fitPolicy = FitPolicy.WIDTH,
    this.colorMode = PdfColorMode.system,
  });

  final PdfPageMode pageMode;
  final bool horizontal;
  final bool rightToLeft;
  final FitPolicy fitPolicy;
  final PdfColorMode colorMode;

  DisplaySettings copyWith({
    PdfPageMode? pageMode,
    bool? horizontal,
    bool? rightToLeft,
    FitPolicy? fitPolicy,
    PdfColorMode? colorMode,
  }) {
    return DisplaySettings(
      pageMode: pageMode ?? this.pageMode,
      horizontal: horizontal ?? this.horizontal,
      rightToLeft: rightToLeft ?? this.rightToLeft,
      fitPolicy: fitPolicy ?? this.fitPolicy,
      colorMode: colorMode ?? this.colorMode,
    );
  }
}

/// Opens [DisplaySettingsPanel] over the page, which stays visible behind it.
Future<void> showDisplaySettings(
  BuildContext context, {
  required DisplaySettings settings,
  required ValueChanged<DisplaySettings> onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    barrierColor: Colors.transparent,
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (BuildContext context) =>
        DisplaySettingsPanel(settings: settings, onChanged: onChanged),
  );
}

/// Page mode, scroll direction, page fit and page colors. Choices the current
/// engine does not have are disabled, with the reason below them.
class DisplaySettingsPanel extends StatefulWidget {
  const DisplaySettingsPanel({super.key, required this.settings, required this.onChanged});

  final DisplaySettings settings;
  final ValueChanged<DisplaySettings> onChanged;

  @override
  State<DisplaySettingsPanel> createState() => _DisplaySettingsPanelState();
}

class _DisplaySettingsPanelState extends State<DisplaySettingsPanel> {
  late DisplaySettings _settings = widget.settings;

  void _change(DisplaySettings settings) {
    setState(() => _settings = settings);
    widget.onChanged(settings);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _Row<PdfPageMode>(
              title: 'Page mode',
              value: _settings.pageMode,
              limit: EngineLimits.twoPages,
              limited: const <PdfPageMode>{PdfPageMode.double, PdfPageMode.auto},
              options: const <PdfPageMode, (String, IconData)>{
                PdfPageMode.single: ('Single', Icons.crop_portrait),
                PdfPageMode.double: ('Double', Icons.auto_stories_outlined),
                PdfPageMode.auto: ('Auto', Icons.devices_outlined),
              },
              onChanged: (PdfPageMode mode) => _change(_settings.copyWith(pageMode: mode)),
            ),
            _Row<bool>(
              title: 'Scroll direction',
              value: _settings.horizontal,
              limit: EngineLimits.horizontal,
              limited: const <bool>{true},
              options: const <bool, (String, IconData)>{
                false: ('Vertical', Icons.swap_vert),
                true: ('Horizontal', Icons.swap_horiz),
              },
              onChanged: (bool horizontal) => _change(_settings.copyWith(horizontal: horizontal)),
            ),
            SwitchListTile(
              title: const Text('Right to left'),
              subtitle: Text(EngineLimits.rightToLeft ?? 'For books that open from the right.'),
              value: _settings.rightToLeft,
              onChanged: EngineLimits.rightToLeft != null
                  ? null
                  : (bool rightToLeft) => _change(_settings.copyWith(rightToLeft: rightToLeft)),
            ),
            _Row<FitPolicy>(
              title: 'Page fit',
              value: _settings.fitPolicy,
              options: const <FitPolicy, (String, IconData)>{
                FitPolicy.WIDTH: ('Width', Icons.fit_screen_outlined),
                FitPolicy.HEIGHT: ('Height', Icons.height),
                FitPolicy.BOTH: ('Whole page', Icons.fullscreen),
              },
              onChanged: (FitPolicy policy) => _change(_settings.copyWith(fitPolicy: policy)),
            ),
            _Row<PdfColorMode>(
              title: 'Appearance',
              value: _settings.colorMode,
              options: const <PdfColorMode, (String, IconData)>{
                PdfColorMode.system: ('App theme', Icons.brightness_auto_outlined),
                PdfColorMode.light: ('Light', Icons.light_mode_outlined),
                PdfColorMode.sepia: ('Sepia', Icons.local_cafe_outlined),
                PdfColorMode.dark: ('Dark', Icons.dark_mode_outlined),
              },
              onChanged: (PdfColorMode mode) => _change(_settings.copyWith(colorMode: mode)),
            ),
          ],
        ),
      ),
    );
  }
}

/// A setting with a few choices, the current one named next to the title.
class _Row<T extends Object> extends StatelessWidget {
  const _Row({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.limit,
    this.limited = const <Never>{},
  });

  final String title;
  final T value;
  final Map<T, (String, IconData)> options;
  final ValueChanged<T> onChanged;

  /// Why the options in [limited] are disabled, or null when they are not.
  final String? limit;
  final Set<T> limited;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
              Text(options[value]!.$1, style: theme.textTheme.bodyMedium),
            ],
          ),
          const SizedBox(height: 8),
          SegmentedButton<T>(
            showSelectedIcon: false,
            segments: <ButtonSegment<T>>[
              for (final MapEntry<T, (String, IconData)> option in options.entries)
                ButtonSegment<T>(
                  value: option.key,
                  icon: Icon(option.value.$2),
                  tooltip: option.value.$1,
                  enabled: limit == null || !limited.contains(option.key),
                ),
            ],
            selected: <T>{value},
            onSelectionChanged: (Set<T> selected) => onChanged(selected.single),
          ),
          if (limit != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(limit!, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}
