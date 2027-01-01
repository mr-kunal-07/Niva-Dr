package in.nivaclinic.niva_clinic;

import android.content.ClipData;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import androidx.core.content.FileProvider;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;

// The user chooses the recipient in WhatsApp. Never put names, phone numbers,
// consultation text or a public URL in the Intent or the file name.
final class PrescriptionShare {
    private static final long LIFETIME_MS = 10 * 60_000L;
    private static final String PDF = "application/pdf";
    private final File file;
    private final Uri uri;
    final Intent intent;

    private static File directory(Context context) {
        return new File(context.getCacheDir(), "prescriptions");
    }

    static void clean(Context context) {
        File[] files = directory(context).listFiles();
        if (files == null) return;
        // Recover stale files if Android killed the process before the timer.
        long now = System.currentTimeMillis();
        for (File f : files) {
            long age = now - f.lastModified();
            if (age >= LIFETIME_MS || age < 0) f.delete();
        }
    }

    private static Intent target(String packageName) {
        return new Intent(Intent.ACTION_SEND).setType(PDF).setPackage(packageName);
    }

    private Intent attach(Intent target) {
        target.putExtra(Intent.EXTRA_STREAM, uri);
        target.setClipData(ClipData.newRawUri("Prescription", uri));
        return target.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
    }

    PrescriptionShare(Context context, byte[] bytes) throws IOException {
        if (bytes == null || bytes.length < 5 || bytes[0] != '%' || bytes[1] != 'P' ||
                bytes[2] != 'D' || bytes[3] != 'F' || bytes[4] != '-')
            throw new IOException("Invalid PDF");
        Intent regular = target("com.whatsapp");
        Intent business = target("com.whatsapp.w4b");
        boolean hasRegular = regular.resolveActivity(context.getPackageManager()) != null;
        boolean hasBusiness = business.resolveActivity(context.getPackageManager()) != null;
        if (!hasRegular && !hasBusiness) throw new android.content.ActivityNotFoundException();

        File dir = directory(context);
        if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException("Cannot create private cache");
        file = File.createTempFile("Prescription-", ".pdf", dir);
        try {
            try (FileOutputStream out = new FileOutputStream(file)) { out.write(bytes); }
            uri = FileProvider.getUriForFile(context, context.getPackageName() + ".files", file);
            if (hasRegular && hasBusiness) {
                intent = Intent.createChooser(attach(regular), "Share prescription PDF")
                        .putExtra(Intent.EXTRA_INITIAL_INTENTS, new Intent[]{attach(business)});
            } else {
                intent = attach(hasRegular ? regular : business);
            }
        } catch (RuntimeException | IOException e) {
            file.delete();
            throw e;
        }
    }

    void expire(Context context) {
        Context app = context.getApplicationContext();
        new Handler(Looper.getMainLooper()).postDelayed(() -> remove(app), LIFETIME_MS);
    }

    void remove(Context context) {
        try {
            context.revokeUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
        } finally {
            file.delete();
        }
    }
}
