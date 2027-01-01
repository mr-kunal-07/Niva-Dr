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
import java.util.concurrent.atomic.AtomicInteger;

// One inference thread serializes TinyASR access. For a conversation keep the
// same decoder across pauses so a segment boundary cannot cut a spoken dose.
final class LiveSpeech {
    private static final ScheduledExecutorService engine = Executors.newSingleThreadScheduledExecutor();
    private static final int MAX_TRANSCRIPT = 32_000;
    private static final int MAX_PENDING_CHUNKS = 200; // At most 10 seconds of pending mono PCM.
    private static final String UNAVAILABLE = "On-device speech unavailable.";
    private static final String TOO_LONG = "Transcript reached the recording limit. Check the last sentence.";
    private final Recorder recorder = new Recorder();
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final AssetManager assets;
    private final MethodChannel bridge;
    private final boolean hindi;
    private final Result opening;
    private final AtomicInteger pending = new AtomicInteger();
    final long id;
    final boolean conversation;
    private boolean finishing;
    private volatile boolean active;
    private volatile String error;
    private byte[] backup;

    // Accessed only on the inference thread.
    private TinyASR processor;
    private boolean failed;
    private String preview = "";

    LiveSpeech(Context context, MethodChannel bridge, long id, String language, Result opening,
               boolean conversation) {
        this.assets = context.getApplicationContext().getAssets();
        this.bridge = bridge;
        this.id = id;
        this.hindi = language.equals("hi-IN");
        this.opening = opening;
        this.conversation = conversation;
    }

    boolean active() { return active; }
    double level() { return recorder.level; }

    void start() {
        active = true;
        engine.execute(() -> {
            if (!active) return;
            try {
                processor = new TinyASR(assets, hindi, conversation);
            } catch (RuntimeException | LinkageError | OutOfMemoryError e) {
                failed = true;
                if (conversation) interrupt(UNAVAILABLE);
            }
        });
        try {
            recorder.start(this::enqueue, conversation,
                    () -> interrupt("Microphone interrupted. Check the last sentence."));
        } catch (RuntimeException e) {
            cancel();
            opening.error("mic", "Microphone is busy or unavailable.", null);
            return;
        }
        opening.success(true);
        send("ready", "", null);
        ui.postDelayed(this::stop, conversation ? 900_000 : 30_000);
    }

    private void interrupt(String message) {
        if (!active || error != null) return;
        error = message;
        ui.post(this::stop);
    }

    private void enqueue(short[] samples) {
        if (!active || error != null) return;
        if (conversation && pending.incrementAndGet() > MAX_PENDING_CHUNKS) {
            pending.decrementAndGet();
            // Never silently skip words and resume transcription after a gap.
            interrupt("Speech processing fell behind. Check the last sentence and continue.");
            return;
        }
        engine.execute(() -> {
            try {
                process(samples);
            } finally {
                if (conversation) pending.decrementAndGet();
            }
        });
    }

    private void process(short[] samples) {
        if (!active || failed || processor == null) return;
        try {
            String text = processor.process(samples);
            if (conversation && text.length() > MAX_TRANSCRIPT) {
                failed = true;
                interrupt(TOO_LONG);
                return;
            }
            if (text.equals(preview)) return;
            preview = text;
            ui.post(() -> {
                if (active && !finishing) send("partial", text, null);
            });
        } catch (Exception | LinkageError | OutOfMemoryError e) {
            failed = true;
            // Only field dictation keeps a bounded clip for optional Whisper.
            if (conversation) interrupt(UNAVAILABLE);
        }
    }

    byte[] stop() {
        if (!active || finishing) return backup;
        finishing = true;
        ui.removeCallbacksAndMessages(null);
        byte[] pcm = recorder.stop();
        backup = conversation ? null : pcm;
        send("end", "", backup);
        engine.execute(this::finish);
        return backup;
    }

    private void finish() {
        if (!active) return;
        String result = "";
        String partial = preview;
        try {
            if (!failed && processor != null) result = processor.finish();
            if (conversation && result.length() > MAX_TRANSCRIPT) {
                error = TOO_LONG;
                result = "";
            }
        } catch (Exception | LinkageError | OutOfMemoryError e) {
            failed = true;
        } finally {
            release();
        }
        final String text = result;
        final String problem = error != null ? error : failed ? UNAVAILABLE : "No speech detected.";
        ui.post(() -> {
            if (!active) return;
            active = false;
            if (text.isEmpty() || error != null) {
                // Preserve available words for correction, but never send a
                // potentially incomplete transcript as a successful result.
                String recovered = text.isEmpty() ? partial : text;
                if (conversation && !recovered.isEmpty()) send("partial", recovered, null);
                send("error", problem, backup);
            } else {
                send("final", text, null);
            }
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
        if (!conversation && pcm != null && pcm.length != 0) event.put("pcm", pcm);
        bridge.invokeMethod("liveSpeech", event);
    }
}
