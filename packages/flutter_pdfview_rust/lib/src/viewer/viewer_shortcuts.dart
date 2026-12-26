import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'viewer_core.dart';

/// Handles the keyboard while the viewer has the focus.
class ViewerShortcuts {
  /// Creates shortcuts for [core].
  ViewerShortcuts(this.core);

  /// The viewer to control.
  final ViewerCore core;

  /// The distance an arrow key scrolls.
  static const double _line = 50;
  static const double _zoomStep = 1.25;

  /// Handles [event] if it is one of the viewer's shortcuts, or with
  /// [commandsOnly] if it is one with Ctrl or Cmd.
  KeyEventResult handle(KeyEvent event, {bool commandsOnly = false}) {
    if (event is KeyUpEvent || core.viewport.layout == null) return KeyEventResult.ignored;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool apple =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final bool command = apple ? keyboard.isMetaPressed : keyboard.isControlPressed;
    final bool otherModifier =
        keyboard.isAltPressed || (apple ? keyboard.isControlPressed : keyboard.isMetaPressed);
    if (otherModifier) return KeyEventResult.ignored;
    final bool handled = command
        ? _handleCommand(event.logicalKey)
        : !commandsOnly && _handleNavigation(event.logicalKey, shift: keyboard.isShiftPressed);
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  bool _handleCommand(LogicalKeyboardKey key) {
    final Offset center = core.viewport.size.center(Offset.zero);
    switch (key) {
      case LogicalKeyboardKey.keyC:
        return core.text.copySelection();
      case LogicalKeyboardKey.keyA:
        if (!core.options.enableTextSelection) return false;
        core.text.selectAll();
      case LogicalKeyboardKey.equal || LogicalKeyboardKey.add || LogicalKeyboardKey.numpadAdd:
        core.navigator.zoomTo(core.viewport.zoom * _zoomStep, center);
      case LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract:
        core.navigator.zoomTo(core.viewport.zoom / _zoomStep, center);
      case LogicalKeyboardKey.digit0 || LogicalKeyboardKey.numpad0:
        core.navigator.zoomTo(1, center);
      default:
        return false;
    }
    return true;
  }

  bool _handleNavigation(LogicalKeyboardKey key, {required bool shift}) {
    if (!core.options.enableSwipe) return false;
    switch (key) {
      case LogicalKeyboardKey.pageDown:
        _screen(1);
      case LogicalKeyboardKey.pageUp:
        _screen(-1);
      case LogicalKeyboardKey.space:
        _screen(shift ? -1 : 1);
      case LogicalKeyboardKey.home:
        core.navigator.goToEdge(end: false);
      case LogicalKeyboardKey.end:
        core.navigator.goToEdge(end: true);
      case LogicalKeyboardKey.arrowDown:
        _arrow(const Offset(0, _line));
      case LogicalKeyboardKey.arrowUp:
        _arrow(const Offset(0, -_line));
      case LogicalKeyboardKey.arrowRight:
        _arrow(const Offset(_line, 0));
      case LogicalKeyboardKey.arrowLeft:
        _arrow(const Offset(-_line, 0));
      default:
        return false;
    }
    return true;
  }

  /// Moves by most of a screen, or by a page when pages are side by side.
  void _screen(int direction) {
    if (core.viewport.horizontal) {
      core.navigator.turnPage(direction);
    } else {
      // A little overlap shows where reading continues.
      core.navigator.scrollBy(
        Offset(0, core.viewport.size.height * 0.9 * direction),
        animate: true,
      );
    }
  }

  void _arrow(Offset delta) {
    // Not animated: key repeat would restart the animation over and over.
    if (core.navigator.scrollBy(delta)) return;
    if (core.viewport.horizontal && delta.dx != 0) {
      core.navigator.turnPage(delta.dx.sign.toInt() * core.viewport.readingDirection);
    }
  }
}
