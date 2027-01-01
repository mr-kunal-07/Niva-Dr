package in.nivaclinic.niva_clinic;

import android.content.Context;
import android.content.res.AssetManager;
import android.os.Handler;
import android.os.Looper;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.Result;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

// Recorder captures one bounded, in-memory clip. Its 50ms PCM chunks are
// decoded in order off the UI and capture threads. Only a final commit edits
// a field. Dart offers the same clip to Whisper after explicit confirmation.
final class LiveSpeech {
    private static final ScheduledExecutorService engine = Executors.newSingleThreadScheduledExecutor();
    private final Recorder recorder = new Recorder();
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final AssetManager assets;
    private final MethodChannel bridge;
    private final boolean hindi;
    private final Result opening;
    final long id;
    private boolean finishing;
    private volatile boolean active;
    private byte[] backup;

    // Accessed only on the inference thread.
    private TinyASR processor;
    private boolean failed;
    private String preview = "";

    LiveSpeech(Context context, MethodChannel bridge, long id, String language, Result opening) {
        this.assets = context.getApplicationContext().getAssets();
        this.bridge = bridge;
        this.id = id;
        this.hindi = language.equals("hi-IN");
        this.opening = opening;
    }

    boolean active() { return active; }
    double level() { return recorder.level; }

    void start() {
        active = true;
        engine.execute(() -> {
            if (!active) return;
            try {
                processor = new TinyASR(assets, hindi);
            } catch (RuntimeException | LinkageError | OutOfMemoryError e) {
                failed = true;
            }
        });
        try {
            recorder.start(samples -> engine.execute(() -> process(samples)));
        } catch (RuntimeException e) {
            cancel();
            opening.error("mic", "Microphone is busy or unavailable.", null);
            return;
        }
        opening.success(true);
        send("ready", "", null);
        ui.postDelayed(this::stop, 30_000);
    }

    private void process(short[] samples) {
        if (!active || failed || processor == null) return;
        try {
            String text = processor.process(samples);
            if (text.equals(preview)) return;
            preview = text;
            ui.post(() -> {
                if (active && !finishing) send("partial", text, null);
            });
        } catch (Exception | LinkageError | OutOfMemoryError e) {
            // Keep the rest of the clip for the user's optional Whisper retry.
            failed = true;
        }
    }

    byte[] stop() {
        if (!active || finishing) return backup;
        finishing = true;
        ui.removeCallbacksAndMessages(null);
        backup = recorder.stop();
        send("end", "", backup);
        engine.execute(this::finish);
        return backup;
    }

    private void finish() {
        if (!active) return;
        String result = "";
        try {
            if (!failed && processor != null) result = processor.finish();
        } catch (Exception | LinkageError | OutOfMemoryError e) {
            failed = true;
        } finally {
            release();
        }
        final String text = result;
        final String error = failed ? "On-device speech unavailable." : "No speech detected.";
        ui.post(() -> {
            if (!active) return;
            active = false;
            if (text.isEmpty()) send("error", error, backup);
            else send("final", text, null);
            backup = null;
        });
    }

    void cancel() {
        if (!active) return;
        active = false;
        ui.removeCallbacksAndMessages(null);
        if (!finishing) recorder.stop();
        backup = null;
        engine.execute(this::release);
    }

    private void release() {
        if (processor != null) {
            processor.close();
            processor = null;
            engine.schedule(TinyASR::releaseUnusedModel, 90, TimeUnit.SECONDS);
        }
        preview = "";
    }

    private void send(String type, String text, byte[] pcm) {
        Map<String,Object> event = new HashMap<>();
        event.put("id", id);
        event.put("type", type);
        event.put("text", text);
        if (pcm != null && pcm.length != 0) event.put("pcm", pcm);
        bridge.invokeMethod("liveSpeech", event);
    }
}
