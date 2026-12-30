part of 'visits.dart';

// Microphone capture runs independently of the serialized local Whisper queue.
// Field-specific request IDs prevent late results replacing a newer recording.
class _Voice {
  _Voice({required this.refresh, required this.apply});
  final VoidCallback refresh;
  final void Function(String key, String text) apply;
  final phases = <String, String>{}, errors = <String, String>{};
  final _jobs = <String, Object>{};
  Future<void> _tail = Future.value();
  Timer? meter, limit;
  String? active;
  bool sampling = false, disposed = false;
  String language = 'en';
  final watch = Stopwatch();
  final levels = List<double>.filled(22, 0);
  bool get pending => phases.isNotEmpty;
  bool get capturing => active != null;
  void _finish(String key, [String? error]) {
    _jobs.remove(key);
    phases.remove(key);
    if (active == key) {
      active = null;
      meter?.cancel();
      limit?.cancel();
      watch.stop();
    }
    if (error != null) errors[key] = error;
    if (!disposed) refresh();
  }

  Future<void> start(String key, String lang) async {
    if (disposed || active != null || phases.containsKey(key)) return;
    active = key;
    language = lang;
    errors.remove(key);
    final job = Object();
    _jobs[key] = job;
    phases[key] = 'opening';
    refresh();
    try {
      await Native.startRecording();
      if (_jobs[key] != job) {
        await Native.cancelRecording();
        return;
      }
      phases[key] = 'recording';
      watch
        ..reset()
        ..start();
      levels.fillRange(0, levels.length, 0);
      limit = Timer(const Duration(seconds: 30), stop);
      meter = Timer.periodic(const Duration(milliseconds: 100), (_) async {
        if (sampling) return;
        sampling = true;
        try {
          final level = await Native.amplitude();
          if (_jobs[key] == job && phases[key] == 'recording') {
            levels.setRange(0, levels.length - 1, levels, 1);
            levels.last = level.clamp(0, 1);
            refresh();
          }
        } catch (_) {
          /* Some devices do not support displaying microphone levels. */
        } finally {
          sampling = false;
        }
      });
      refresh();
    } catch (_) {
      if (_jobs[key] == job)
        _finish(
          key,
          'Microphone unavailable. Allow microphone access or type your entry.',
        );
    }
  }

  Future<void> stop() async {
    final key = active;
    if (key == null || phases[key] != 'recording') return;
    final job = _jobs[key], lang = language;
    phases[key] = 'stopping';
    meter?.cancel();
    limit?.cancel();
    watch.stop();
    refresh();
    try {
      final pcm = await Native.stopRecording();
      if (_jobs[key] != job) return;
      active = null;
      if (pcm.length < 8000) {
        _finish(key, 'Recording too short. Please try again.');
        return;
      }
      phases[key] = 'queued';
      refresh();
      _tail = _tail.then((_) async {
        if (_jobs[key] != job) return;
        phases[key] = 'processing';
        refresh();
        try {
          final text = await api.transcribe(pcm, lang);
          if (_jobs[key] == job) {
            apply(key, text);
            _finish(key);
          }
        } catch (e) {
          if (_jobs[key] == job)
            _finish(key, e is FormatException ? e.message : e.toString());
        }
      });
    } catch (_) {
      if (_jobs[key] == job)
        _finish(key, 'Recording failed. Please try again.');
    }
  }

  void cancel(String key) {
    if (active == key) unawaited(Native.cancelRecording().catchError((_) {}));
    _finish(key);
  }

  void interrupt() {
    if (active != null && phases[active] == 'recording') stop();
  }

  void cancelAll() {
    for (final key in phases.keys.toList()) {
      cancel(key);
    }
  }

  void dispose() {
    disposed = true;
    cancelAll();
  }

  Widget message(String key) {
    final phase = phases[key];
    if (phase == 'recording')
      return Row(
        children: [
          const Text('Listening', style: TextStyle(fontSize: 12, color: _red)),
          _space,
          Expanded(
            child: Row(
              children: [
                for (final h in levels)
                  Expanded(
                    child: Container(
                      height: 2 + h * 16,
                      margin: const EdgeInsets.symmetric(horizontal: .6),
                      color: _red,
                    ),
                  ),
              ],
            ),
          ),
          _space,
          Text(
            '0:${watch.elapsed.inSeconds.clamp(0, 30).toString().padLeft(2, '0')} / 0:30',
            style: _small,
          ),
        ],
      );
    return Row(
      children: [
        const SizedBox.square(
          dimension: 13,
          child: CircularProgressIndicator(strokeWidth: 1.5),
        ),
        _space,
        Expanded(
          child: Text(switch (phase) {
            'opening' => 'Waiting for microphone…',
            'stopping' => 'Finishing recording…',
            'queued' => 'Waiting to transcribe…',
            _ => 'Transcribing…',
          }, style: _small),
        ),
      ],
    );
  }
}
