package in.nivaclinic.niva_clinic;

import android.content.res.AssetManager;
import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.util.Arrays;

// Emulator-only smoke test outside the Android application source set.
// The shell runner supplies the actual APK's models and native .so.
public final class CheckTiny {
    public static void main(String[] args) throws Exception {
        AssetManager assets = AssetManager.class.getConstructor().newInstance();
        // The shell process has no application Context.
        Object cookie = AssetManager.class.getMethod("addAssetPath", String.class).invoke(assets, args[0]);
        if ((int) cookie == 0) throw new AssertionError("Cannot open APK assets");
        short[] first = null;
        for (int i = 1; i < args.length; i++) {
            byte[] data = Files.readAllBytes(new File(args[i]).toPath());
            short[] pcm = new short[data.length / 2];
            ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(pcm);
            check(assets, args[i], pcm, false, true);
            if (first == null) first = pcm;
            else if (i == 2) consultation(assets, first, pcm);
        }
        // Language switches expose stale model handles or transcript leakage.
        check(assets, "silence", new short[32000], true, false);
        short[] click = new short[32000];
        Arrays.fill(click, (short)300);
        click[150] = 29000;
        check(assets, "click with DC offset", click, false, false);
        check(assets, "silence", new short[32000], false, false);
        TinyASR.releaseUnusedModel();
        assets.close();
        System.out.println("Native TinyASR checks passed");
    }

    // Simulate two separate turns on one microphone, well past the field
    // recorder's time limit. Use only the non-sensitive en-IN speech fixtures.
    private static void consultation(AssetManager assets, short[] first, short[] second)
            throws Exception {
        try (TinyASR engine = new TinyASR(assets, false, true)) {
            push(engine, first);
            String prior = push(engine, new short[31 * 16000]).trim();
            if (prior.isEmpty()) throw new AssertionError("Lost first utterance");
            push(engine, second);
            String result = engine.finish();
            if (!result.startsWith(prior + "\n") || result.length() <= prior.length() + 1)
                throw new AssertionError("Missing or duplicated turn boundary");
            System.out.println("Consultation retained two turns beyond 30s (" + result.length() + " chars)");
        }
    }

    private static String push(TinyASR engine, short[] pcm) throws Exception {
        String text = "";
        for (int i = 0; i < pcm.length; i += 800)
            text = engine.process(Arrays.copyOfRange(pcm, i, Math.min(i + 800, pcm.length)));
        return text;
    }

    private static void check(AssetManager assets, String name, short[] pcm, boolean hindi, boolean speech)
            throws Exception {
        int previews = 0;
        long start = System.nanoTime();
        try (TinyASR engine = new TinyASR(assets, hindi)) {
            long loaded = System.nanoTime();
            for (int i = 0; i < pcm.length; i += 800) {
                String preview = engine.process(Arrays.copyOfRange(pcm, i, Math.min(i + 800, pcm.length)));
                if (!preview.isEmpty()) previews++;
            }
            long stop = System.nanoTime();
            String result = engine.finish();
            long end = System.nanoTime();
            System.out.println((hindi ? "hi" : "en") + " " + name
                    + " load=" + (loaded - start) / 1000000 + " total=" + (end - loaded) / 1000000
                    + " finish=" + (end - stop) / 1000000 + " previews=" + previews + " text=" + result);
            if (speech && result.isEmpty()) throw new AssertionError("Missing speech in " + name);
            if (!speech && (previews != 0 || !result.isEmpty())) throw new AssertionError("False speech in " + name);
        }
    }
}
