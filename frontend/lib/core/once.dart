// A button's action runs once at a time: a second tap while the first is
// still saving is dropped, so a double tap never books, pays or delivers twice.
final _running = <Object>{};

/// Runs [f] unless the same [key] (default: [f] itself; a method tear-off is
/// equal to itself) is still running.
Future<void> once(Future<void> Function() f, {Object? key}) async {
  final k = key ?? f;
  if (!_running.add(k)) return;
  try {
    await f();
  } finally {
    _running.remove(k);
  }
}
