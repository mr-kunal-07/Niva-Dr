package in.nivaclinic.niva_clinic;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.util.regex.Pattern;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** One server-issued session. All operations run on MainActivity's serial executor. */
final class SessionStore {
    private static final String PROVIDER = "AndroidKeyStore";
    private static final String ALIAS = "in.nivaclinic.session.v1";
    private static final String CIPHER = "AES/GCM/NoPadding";
    private static final int IV_BYTES = 12, TAG_BYTES = 16, TOKEN_BYTES = 43;
    private static final Pattern TOKEN = Pattern.compile("[A-Za-z0-9_-]{43}");
    private final File file;

    SessionStore(File noBackupDir) {
        file = new File(noBackupDir, "session-v1.bin");
    }

    private static KeyStore keyStore() throws GeneralSecurityException, IOException {
        KeyStore keys = KeyStore.getInstance(PROVIDER);
        keys.load(null);
        return keys;
    }

    void clear() throws GeneralSecurityException, IOException {
        // If unlinking fails, destroying the key still makes the token unusable.
        if (!file.exists()) return;
        boolean removed = file.delete();
        try {
            keyStore().deleteEntry(ALIAS);
        } catch (GeneralSecurityException | IOException | RuntimeException failure) {
            if (!removed && file.exists()) throw failure;
        }
    }

    void write(String origin, String token, long expiresAt) throws GeneralSecurityException, IOException {
        clear();
        if (origin == null || origin.isEmpty() || token == null || !TOKEN.matcher(token).matches()
                || expiresAt <= System.currentTimeMillis()) throw new IllegalArgumentException();

        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER);
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build());
        Cipher cipher = Cipher.getInstance(CIPHER);
        cipher.init(Cipher.ENCRYPT_MODE, generator.generateKey());
        cipher.updateAAD(origin.getBytes(StandardCharsets.UTF_8));
        byte[] iv = cipher.getIV();
        if (iv.length != IV_BYTES) throw new GeneralSecurityException();
        byte[] payload = ByteBuffer.allocate(Long.BYTES + TOKEN_BYTES)
                .putLong(expiresAt).put(token.getBytes(StandardCharsets.US_ASCII)).array();
        byte[] sealed = cipher.doFinal(payload);
        // A partial write must fail closed instead of reviving a previous login.
        try (FileOutputStream output = new FileOutputStream(file)) {
            output.write(iv);
            output.write(sealed);
            output.getFD().sync();
        } catch (IOException failure) {
            clear();
            throw failure;
        }
    }

    String read(String origin) throws GeneralSecurityException, IOException {
        if (!file.exists()) return null;
        try {
            if (origin == null || origin.isEmpty()) throw new IllegalArgumentException();
            byte[] iv = new byte[IV_BYTES];
            byte[] sealed = new byte[Long.BYTES + TOKEN_BYTES + TAG_BYTES];
            try (DataInputStream input = new DataInputStream(new FileInputStream(file))) {
                input.readFully(iv);
                input.readFully(sealed);
                if (input.read() != -1) throw new IOException();
            }
            SecretKey key = (SecretKey) keyStore().getKey(ALIAS, null);
            if (key == null) throw new GeneralSecurityException();
            Cipher cipher = Cipher.getInstance(CIPHER);
            cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(TAG_BYTES * 8, iv));
            cipher.updateAAD(origin.getBytes(StandardCharsets.UTF_8));
            ByteBuffer payload = ByteBuffer.wrap(cipher.doFinal(sealed));
            long expiresAt = payload.getLong();
            byte[] rawToken = new byte[TOKEN_BYTES];
            payload.get(rawToken);
            String token = new String(rawToken, StandardCharsets.US_ASCII);
            if (expiresAt > System.currentTimeMillis() && TOKEN.matcher(token).matches()) return token;
        } catch (GeneralSecurityException | IOException | RuntimeException invalid) {
            // A changed origin, damaged file or invalidated key requires a fresh sign-in.
        }
        clear();
        return null;
    }
}
