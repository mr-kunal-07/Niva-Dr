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
  static int _nextId = 0;
  int? _liveId;
  String _preview = '';
  bool _fallback = false;
  bool get pending => phases.isNotEmpty;
  bool get capturing => active != null;
  void _finish(String key, [String? error]) {
    _jobs.remove(key);
    phases.remove(key);
    if (active == key) {
      final id = _liveId;
      if (id != null) Native.detachLive(id);
      _liveId = null;
      _preview = '';
      _fallback = false;
      active = null;
      meter?.cancel();
      limit?.cancel();
      watch.stop();
    }
    if (error != null) errors[key] = error;
    if (!disposed) refresh();
  }

  Future<void> start(String key, String lang, {required bool live}) async {
    if (disposed || active != null || phases.containsKey(key)) return;
    active = key;
    language = lang;
    errors.remove(key);
    final job = Object();
    _jobs[key] = job;
    phases[key] = 'opening';
    refresh();
    try {
      if (live && lang != 'auto') {
        final id = _liveId = ++_nextId;
        _deadline(key, id, 20);
        final accepted = await Native.startLive(
          id,
          lang == 'hi' ? 'hi-IN' : 'en-IN',
          (type, text) => _event(key, id, type, text),
        );
        if (_jobs[key] != job || _liveId != id || phases[key] != 'opening')
          return;
        if (accepted) {
          _listening(key, job);
          return;
        }
        // Unavailable before any speech was captured. Never replay live
        // dictation to the server on errors or a missing final transcript.
        limit?.cancel();
        Native.detachLive(id);
        _liveId = null;
        _fallback = true;
        refresh();
      }
      await Native.startRecording();
      if (_jobs[key] != job) {
        if (active == null) await Native.cancelRecording();
        return;
      }
      _listening(key, job);
    } catch (e) {
      if (_jobs[key] != job) return;
      if (_liveId != null) {
        _failLive(key, e is ApiError ? e.message : 'Live speech unavailable.');
      } else {
        _finish(
          key,
          'Microphone unavailable. Allow microphone access or type your entry.',
        );
      }
    }
  }

  void _listening(String key, Object job) {
    phases[key] = 'recording';
    watch
      ..reset()
      ..start();
    levels.fillRange(0, levels.length, 0);
    limit?.cancel();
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
  }

  void _deadline(String key, int id, int seconds) {
    limit?.cancel();
    limit = Timer(Duration(seconds: seconds), () {
      if (_liveId == id) _failLive(key, 'Live speech timed out.');
    });
  }

  void _failLive(String key, String message) {
    unawaited(Native.cancelLive(_liveId!).catchError((_) {}));
    _finish(key, '$message Try again in Clinic mode.');
  }

  void _event(String key, int id, String type, String text) {
    if (disposed || _liveId != id || active != key) return;
    switch (type) {
      case 'ready':
      case 'partial':
        if (phases[key] == 'opening') _listening(key, _jobs[key]!);
        // A preview is never put in a field or included in a saved draft.
        if (type == 'partial' && phases[key] == 'recording') {
          _preview = text.trim();
          refresh();
        }
      case 'end':
        if (phases[key] != 'stopping') _stopping(key);
      case 'final':
        if (text.trim().isEmpty) {
          _failLive(key, 'No speech detected.');
          return;
        }
        try {
          apply(key, text);
          _finish(key);
        } on FormatException catch (e) {
          _finish(key, e.message);
        }
      case 'error':
        _failLive(key, text.isEmpty ? 'Live speech unavailable.' : text);
    }
  }

  void _stopping(String key) {
    phases[key] = 'stopping';
    meter?.cancel();
    limit?.cancel();
    watch.stop();
    if (_liveId != null) _deadline(key, _liveId!, 8);
    refresh();
  }

  Future<void> stop() async {
    final key = active;
    if (key == null || phases[key] != 'recording') return;
    final job = _jobs[key], lang = language, id = _liveId;
    _stopping(key);
    if (id != null) {
      try {
        await Native.stopLive(id);
      } catch (_) {
        if (_liveId == id) _failLive(key, 'Live speech interrupted.');
      }
      return;
    }
    try {
      final pcm = await Native.stopRecording();
      if (_jobs[key] != job) return;
      active = null;
      _fallback = false;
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
    if (active == key) {
      final id = _liveId;
      unawaited(
        (id == null ? Native.cancelRecording() : Native.cancelLive(id))
            .catchError((_) {}),
      );
    }
    _finish(key);
  }

  void interrupt() {
    if (active != null && phases[active] == 'opening') cancel(active!);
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
    final live = active == key && _liveId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (active == key && _fallback)
          const Text(
            'Live unavailable. Using Clinic for this recording.',
            style: _small,
          ),
        _status(key, live),
        if (live && _preview.isNotEmpty)
          Text(
            _preview,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: _small.copyWith(fontStyle: FontStyle.italic),
          ),
      ],
    );
  }

  Widget _status(String key, bool live) {
    final phase = phases[key];
    if (phase == 'recording')
      return Row(
        children: [
          const Flexible(
            flex: 2,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Listening',
                style: TextStyle(fontSize: 12, color: _red),
              ),
            ),
          ),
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
          Flexible(
            flex: 2,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${watch.elapsed.inSeconds.clamp(0, 30)} / 30s',
                style: _small,
              ),
            ),
          ),
          if (live)
            IconButton(
              tooltip: 'Discard dictation ${_clinical[key]}',
              onPressed: () => cancel(key),
              icon: const Icon(Icons.close, size: 18, color: muted),
              visualDensity: VisualDensity.compact,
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
