package in.nivaclinic.niva_clinic;

import android.content.res.AssetManager;
import java.nio.charset.StandardCharsets;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

// Only the single inference executor may access this class. Keep one language
// model warm across fields, but allocate a fresh decoder for every recording.
final class TinyASR implements AutoCloseable {
    static { System.loadLibrary("niva_asr"); }

    private static native long load(AssetManager assets, boolean hindi);
    private static native void unload(long handle);
    private static native long open(long model, boolean hindi);
    private static native byte[] push(long session, short[] audio);
    private static native byte[] flush(long session);
    private static native void close(long session);

    private static long model;
    private static boolean modelHindi;
    private static int users;
    private long session;
    private final boolean conversation;
    private final StringBuilder committed = new StringBuilder();
    private String preview = "";
    private int frameSamples, audibleFrames;
    private long sum, squares;

    TinyASR(AssetManager assets, boolean hindi) {
        this(assets, hindi, false);
    }

    TinyASR(AssetManager assets, boolean hindi, boolean conversation) {
        this.conversation = conversation;
        if (model != 0 && modelHindi != hindi) {
            if (users != 0) throw new IllegalStateException("Speech model busy");
            releaseUnusedModel();
        }
        if (model == 0) {
            model = load(assets, hindi);
            modelHindi = hindi;
            if (model == 0) throw new IllegalStateException("Speech model unavailable");
        }
        session = open(model, hindi);
        if (session == 0) throw new IllegalStateException("Speech language unavailable");
        users++;
    }

    static void releaseUnusedModel() {
        if (users == 0 && model != 0) {
            unload(model);
            model = 0;
        }
    }

    private void append(StringBuilder text, JSONArray words) throws JSONException {
        for (int i = 0; i < words.length(); i++) {
            JSONObject word = words.getJSONObject(i);
            if (text.length() > 0 && !word.optBoolean("join")) {
                // Mark completed sentences without guessing which person spoke.
                boolean boundary = conversation && i == 0 &&
                        ".?!।".indexOf(text.charAt(text.length() - 1)) >= 0;
                text.append(boundary ? '\n' : ' ');
            }
            text.append(word.getString("text"));
        }
    }

    private void events(byte[] json) throws JSONException {
        if (json == null) throw new IllegalStateException("Empty speech response");
        JSONArray events = new JSONArray(new String(json, StandardCharsets.UTF_8));
        for (int i = 0; i < events.length(); i++) {
            JSONObject event = events.getJSONObject(i);
            switch (event.getString("type")) {
                case "replace":
                    committed.setLength(0);
                    // fall through
                case "commit":
                    append(committed, event.getJSONArray("words"));
                    preview = committed.toString();
                    break;
                case "partial":
                    StringBuilder text = new StringBuilder(committed);
                    append(text, event.getJSONArray("open"));
                    append(text, event.getJSONArray("tail"));
                    preview = text.toString();
                    break;
                default:
                    // End-of-utterance boundaries do not finish a visit field.
                    break;
            }
        }
    }

    // Some models can emit words for silent input. Require 80 ms of audio
    // above -60 dBFS, measured in 20 ms frames after removing any DC offset.
    // This complements the model's voice activity detector.
    private void measure(short[] samples) {
        for (short sample : samples) {
            sum += sample;
            squares += (long) sample * sample;
            if (++frameSamples == 320) {
                if (squares * 320 - sum * sum >= 32L * 32 * 320 * 320) audibleFrames++;
                frameSamples = 0;
                sum = squares = 0;
                if (audibleFrames >= 4) break;
            }
        }
    }

    String process(short[] samples) throws JSONException {
        if (audibleFrames < 4) measure(samples);
        if (audibleFrames == 0) return "";
        events(push(session, samples));
        return audibleFrames >= 4 ? preview : "";
    }

    String finish() throws JSONException {
        if (audibleFrames < 4) return "";
        events(flush(session));
        return committed.toString().trim();
    }

    @Override public void close() {
        if (session != 0) {
            close(session);
            session = 0;
            users--;
        }
    }
}
