package in.nivaclinic.niva_clinic;

import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.speech.RecognitionListener;
import android.speech.RecognizerIntent;
import android.speech.SpeechRecognizer;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.Result;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

// One utterance. Android's speech service owns the microphone in Live mode.
// MethodChannel calls, recognition callbacks and deadlines run on the main thread.
final class LiveSpeech {
    final long id;
    double level;
    private final Context context;
    private final MethodChannel bridge;
    private final String language;
    private final Handler timer = new Handler(Looper.getMainLooper());
    private Result opening;
    private SpeechRecognizer recognizer;
    private boolean finishing;

    LiveSpeech(Context context, MethodChannel bridge, long id, String language, Result opening) {
        this.context = context;
        this.bridge = bridge;
        this.id = id;
        this.language = language;
        this.opening = opening;
    }

    boolean active() { return recognizer != null || opening != null; }

    void start() {
        boolean local = false;
        if (Build.VERSION.SDK_INT >= 31) {
            try { local = SpeechRecognizer.isOnDeviceRecognitionAvailable(context); }
            catch (RuntimeException ignored) { /* Try the system service. */ }
        }
        listen(local);
    }

    private void listen(boolean local) {
        try {
            if (local && Build.VERSION.SDK_INT >= 31) {
                recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(context);
            } else if (SpeechRecognizer.isRecognitionAvailable(context)) {
                recognizer = SpeechRecognizer.createSpeechRecognizer(context);
            } else {
                unavailable(false);
                return;
            }
            recognizer.setRecognitionListener(new Listener(recognizer, local));
            Intent intent = new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1);
            timer.postDelayed(() -> unavailable(local), 3500);
            recognizer.startListening(intent);
        } catch (SecurityException denied) {
            denied();
        } catch (RuntimeException unavailable) {
            unavailable(local);
        }
    }

    // The device can have a recognizer but lack the selected language pack.
    // Switch services only before speech starts. Never replay recorded audio.
    private void unavailable(boolean local) {
        release();
        if (local) {
            listen(false);
        } else {
            opening.success(false);
            opening = null;
        }
    }

    private void denied() {
        release();
        opening.error("denied", "Allow microphone access to dictate.", null);
        opening = null;
    }

    private void ready() {
        if (opening == null) return;
        timer.removeCallbacksAndMessages(null);
        opening.success(true);
        opening = null;
        send("ready", "");
        timer.postDelayed(this::stop, 30_000);
    }

    void stop() {
        if (opening != null) { cancel(); return; }
        if (recognizer == null || finishing) return;
        end();
        try { recognizer.stopListening(); }
        catch (RuntimeException ex) { finish("error", "Speech service is unavailable."); }
    }

    private void end() {
        if (finishing) return;
        finishing = true;
        timer.removeCallbacksAndMessages(null);
        send("end", "");
        timer.postDelayed(() -> finish("error", "Speech recognition timed out."), 6000);
    }

    void cancel() {
        release();
        if (opening != null) {
            opening.error("cancelled", "Recording cancelled.", null);
            opening = null;
        }
    }

    private void release() {
        timer.removeCallbacksAndMessages(null);
        SpeechRecognizer old = recognizer;
        recognizer = null;
        if (old != null) {
            try { old.cancel(); } catch (RuntimeException ignored) {}
            try { old.destroy(); } catch (RuntimeException ignored) {}
        }
        level = 0;
    }

    private void send(String type, String text) {
        Map<String,Object> event = new HashMap<>();
        event.put("id", id);
        event.put("type", type);
        event.put("text", text);
        bridge.invokeMethod("liveSpeech", event);
    }

    private void finish(String type, String text) {
        release();
        send(type, text);
    }

    private static String best(Bundle result) {
        List<String> words = result == null ? null :
                result.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION);
        if (words == null || words.isEmpty() || words.get(0) == null) return "";
        return words.get(0).trim();
    }

    // A discarded recognizer may still post callbacks after cancellation.
    private final class Listener implements RecognitionListener {
        private final SpeechRecognizer source;
        private final boolean local;

        Listener(SpeechRecognizer source, boolean local) {
            this.source = source;
            this.local = local;
        }

        @Override public void onReadyForSpeech(Bundle params) { if (recognizer == source) ready(); }
        @Override public void onBeginningOfSpeech() { if (recognizer == source) ready(); }
        @Override public void onRmsChanged(float rms) {
            if (recognizer == source) level = Math.max(0, Math.min(1, rms / 10.0));
        }
        @Override public void onBufferReceived(byte[] data) {}
        @Override public void onEvent(int type, Bundle params) {}

        @Override public void onEndOfSpeech() {
            if (recognizer != source) return;
            ready();
            end();
        }

        @Override public void onPartialResults(Bundle results) {
            if (recognizer != source) return;
            ready();
            String text = best(results);
            if (!text.isEmpty()) send("partial", text);
        }

        @Override public void onResults(Bundle results) {
            if (recognizer != source) return;
            ready();
            String text = best(results);
            if (text.isEmpty()) finish("error", "No speech detected.");
            else finish("final", text);
        }

        @Override public void onError(int code) {
            if (recognizer != source) return;
            if (opening != null) {
                if (code == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) denied();
                else unavailable(local);
                return;
            }
            String message = switch (code) {
                case SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT ->
                    "No speech detected.";
                case SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED, SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
                    "This speech service does not support the selected language.";
                case SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
                    "Check your connection to the speech service.";
                case SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
                    "Allow microphone access to dictate.";
                default -> "Speech service is unavailable.";
            };
            finish("error", message);
        }
    }
}
