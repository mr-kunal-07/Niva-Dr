package in.nivaclinic.niva_clinic;

import android.Manifest;
import android.content.*;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.graphics.*;
import android.media.ExifInterface;
import android.net.Uri;
import android.os.Bundle;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.view.WindowManager;

import androidx.core.content.FileProvider;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.Result;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;

public class MainActivity extends FlutterActivity {
    private final ExecutorService files = Executors.newSingleThreadExecutor();
    // Serialize credential and origin changes, even across activity recreation.
    private static final ExecutorService sessions = Executors.newSingleThreadExecutor();
    private final Recorder recorder = new Recorder();
    private MethodChannel bridge;
    private LiveSpeech live;
    private MethodCall micRequest;
    private Result pending, permission;
    private boolean reports, resumed, deferredMic, sharing;
    private File capture;
    private byte[] exportData, interrupted;
    private static final int PICK=4091, CAMERA=4092, EXPORT=4093, MIC=4094;
    private static final int MB=1024*1024;
    private File captures(){return new File(getCacheDir(),"capture");}

    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        // Keep patient screens out of Android’s recent-app previews.
        if((getApplicationInfo().flags & android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE)==0)
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        files.execute(() -> PrescriptionShare.clean(getApplicationContext()));
        File[] old=captures().listFiles();
        if(old!=null)for(File f:old)if(f.getName().startsWith("page_"))f.delete();
    }
    @Override public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        bridge = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),"in.nivaclinic/bridge");
        bridge.setMethodCallHandler(this::call);
    }
    private void background(Result r,Callable<Object> job) {
        files.execute(()->{
            try{
                Object data=job.call();
                runOnUiThread(()->r.success(data));
            }catch(Exception|OutOfMemoryError e){
                runOnUiThread(()->r.error("media",e instanceof IllegalArgumentException && e.getMessage()!=null?e.getMessage():"Cannot read this document. Check its format and permissions.",null));
            }
        });
    }
    private void sessionCall(MethodCall c, Result r) {
        sessions.execute(() -> {
            try {
                SessionStore store = new SessionStore(getNoBackupFilesDir());
                switch (c.method) {
                    case "address":
                        r.success(getPreferences(MODE_PRIVATE).getString("origin", ""));
                        return;
                    case "setAddress": {
                        String address = c.argument("value");
                        SharedPreferences prefs = getPreferences(MODE_PRIVATE);
                        if (!address.equals(prefs.getString("origin", ""))) {
                            store.clear();
                            if (!prefs.edit().putString("origin", address).commit()) throw new IOException();
                        }
                        break;
                    }
                    case "readSession":
                        r.success(store.read(c.argument("origin")));
                        return;
                    case "writeSession":
                        Number expiry = c.argument("expiresAt");
                        store.write(c.argument("origin"), c.argument("token"), expiry.longValue());
                        break;
                    case "clearSession":
                        store.clear();
                        break;
                    default:
                        r.notImplemented();
                        return;
                }
                r.success(null);
            } catch (Exception ex) {
                r.error("session_storage", "Could not access secure sign-in storage on this phone.", null);
            }
        });
    }
    private void call(MethodCall c,Result r){
        try{
            switch(c.method){
                case "address":case "setAddress":case "readSession":case "writeSession":case "clearSession":
                    sessionCall(c,r);break;
                case "dictationMode":{
                    // Store only the local engine choice, never speech or patient data.
                    var prefs = getSharedPreferences("dictation", MODE_PRIVATE);
                    if (c.hasArgument("live")) {
                        prefs.edit().putBoolean("live", Boolean.TRUE.equals(c.argument("live"))).apply();
                    }
                    r.success(prefs.getBoolean("live", true));
                    break;
                }
                case "external":{
                    Uri uri=Uri.parse(c.argument("url"));
                    boolean phone="tel".equals(uri.getScheme());
                    if(!phone&&!"https".equals(uri.getScheme())&&
                        !("http".equals(uri.getScheme())&&("127.0.0.1".equals(uri.getHost())||"localhost".equals(uri.getHost()))))
                        throw new IllegalArgumentException();
                    startActivity(new Intent(phone?Intent.ACTION_DIAL:Intent.ACTION_VIEW,uri));
                    r.success(null);break;
                }
                case "pick":case "save":{
                    if(pending!=null){r.error("busy","Finish the current file selection first.",null);return;}
                    pending=r;
                    if(c.method.equals("save")){
                        exportData=c.argument("bytes");
                        Intent i=new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                            .setType(c.argument("mime")).putExtra(Intent.EXTRA_TITLE,(String)c.argument("name"));
                        startActivityForResult(i,EXPORT);
                    }else if(Boolean.TRUE.equals(c.argument("camera"))){
                        captures().mkdirs();capture=File.createTempFile("page_",".jpg",captures());
                        Uri output=FileProvider.getUriForFile(this,getPackageName()+".files",capture);
                        Intent i=new Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT,output);
                        i.setClipData(ClipData.newRawUri("capture",output));
                        i.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION|Intent.FLAG_GRANT_READ_URI_PERMISSION);
                        startActivityForResult(i,CAMERA);
                    }else{
                        reports=Boolean.TRUE.equals(c.argument("reports"));
                        Intent i=new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                            .setType(reports?"*/*":"image/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE,reports)
                            .putExtra(Intent.EXTRA_MIME_TYPES,new String[]{"image/jpeg","image/png",reports?"application/pdf":"image/webp"});
                        startActivityForResult(i,PICK);
                    }
                    break;
                }
                case "resize":background(r,()->resize(c.argument("bytes"),c.argument("side"),Boolean.TRUE.equals(c.argument("png"))));break;
                case "pdfCount":case "pdfPage":
                    background(r,()->Documents.render(getCacheDir(),c.argument("bytes"),c.argument("index")));break;
                case "makePdf":background(r,()->Documents.make(c.argument("title"),c.argument("lines"),c.argument("logo")));break;
                case "printPdf":Documents.print(this,c.argument("bytes"),c.argument("title"));r.success(null);break;
                case "sharePrescription":
                    sharePrescription(c, r);
                    break;
                case "start":case "liveStart":
                    if(!resumed||permission!=null||recorder.isRunning()||liveActive())r.error("busy","The microphone is busy.",null);
                    else if(checkSelfPermission(Manifest.permission.RECORD_AUDIO)!=PackageManager.PERMISSION_GRANTED){
                        permission=r;micRequest=c;
                        requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO},MIC);
                    }else startMic(c,r);
                    break;
                case "liveStop":case "liveCancel":{
                    long id=((Number)c.argument("id")).longValue();
                    if(micRequest!=null&&micRequest.method.equals("liveStart")&&
                            ((Number)micRequest.argument("id")).longValue()==id)cancelPermission();
                    if(liveActive()&&live.id==id){
                        if(c.method.equals("liveStop")){r.success(live.stop());break;}
                        live.cancel();
                    }
                    r.success(null);break;
                }
                case "cancel":
                    if(micRequest!=null&&micRequest.method.equals("start"))cancelPermission();
                    interrupted=null;recorder.stop();r.success(null);break;
                case "stop":r.success(interrupted!=null?interrupted:recorder.stop());interrupted=null;break;
                case "amplitude":r.success(liveActive()?live.level():recorder.level);break;
                default:r.notImplemented();
            }
        }catch(Exception e){
            if(pending==r){pending=null;exportData=null;if(capture!=null)capture.delete();capture=null;}
            if(permission==r){permission=null;micRequest=null;}
            r.error("device","Action unavailable. Check the phone’s apps and permissions.",null);
        }
    }
    private void sharePrescription(MethodCall c, Result r) {
        if (!Boolean.TRUE.equals(c.argument("reviewed"))) {
            r.error("review", "Review the prescription before sharing.", null);
            return;
        }
        if (!resumed || sharing || pending != null || liveActive() || recorder.isRunning()) {
            r.error("busy", "Finish the current action before sharing.", null);
            return;
        }
        byte[] bytes = c.argument("bytes");
        sharing = true;
        files.execute(() -> {
            try {
                PrescriptionShare share = new PrescriptionShare(getApplicationContext(), bytes);
                runOnUiThread(() -> {
                    sharing = false;
                    if (resumed && !isFinishing() && !isDestroyed()) {
                        try {
                            startActivity(share.intent);
                            share.expire(this);
                            r.success(null);
                            return;
                        } catch (RuntimeException ignored) {
                            // The target app may have been removed during PDF generation.
                        }
                    }
                    share.remove(this);
                    r.error("share", "Could not open WhatsApp. Download the PDF instead.", null);
                });
            } catch (IOException | RuntimeException | OutOfMemoryError e) {
                runOnUiThread(() -> {
                    sharing = false;
                    String message = e instanceof ActivityNotFoundException
                            ? "WhatsApp is unavailable. Download the PDF instead."
                            : "Could not prepare this PDF for sharing.";
                    r.error("share", message, null);
                });
            }
        });
    }

    private boolean liveActive(){return live!=null&&live.active();}
    private void startMic(MethodCall c,Result r){
        interrupted=null;
        if(c.method.equals("start")){recorder.start(r);return;}
        Number id=c.argument("id");
        String language=c.argument("language");
        if(id==null||(!"en-IN".equals(language)&&!"hi-IN".equals(language))){r.success(false);return;}
        live=new LiveSpeech(this,bridge,id.longValue(),language,r,Boolean.TRUE.equals(c.argument("conversation")));
        live.start();
    }
    private void cancelPermission(){
        // Keep the prompt reserved until Android replies. A late grant can't start another field.
        if(micRequest!=null){
            micRequest=null;
            permission.error("cancelled","Recording cancelled.",null);
            if(deferredMic){permission=null;deferredMic=false;}
        }
    }
    @Override public void onRequestPermissionsResult(int code,String[] perms,int[] grants){
        super.onRequestPermissionsResult(code,perms,grants);
        if(code!=MIC||permission==null)return;
        if(micRequest==null){permission=null;return;}
        if(grants.length==0||grants[0]!=PackageManager.PERMISSION_GRANTED){
            Result r=permission;
            permission=null;micRequest=null;
            r.error("denied","Allow microphone access to dictate.",null);
            return;
        }
        // The Android permission sheet can return while the host is paused.
        deferredMic=true;
        resumeMic();
    }
    private void resumeMic(){
        if(!deferredMic||!resumed)return;
        deferredMic=false;
        Result r=permission;permission=null;
        MethodCall c=micRequest;micRequest=null;
        startMic(c,r);
    }
    private static Map<String,Object> item(String name,String mime,byte[] bytes){
        Map<String,Object> f=new HashMap<>();f.put("name",name);f.put("mime",mime);f.put("bytes",bytes);return f;
    }
    private static byte[] read(InputStream source,int limit)throws IOException{
        try(InputStream stream=source;ByteArrayOutputStream out=new ByteArrayOutputStream()){
            byte[] block=new byte[16384];int count;
            while((count=stream.read(block))!=-1){
                if(out.size()+count>limit)throw new IllegalArgumentException("File size limit exceeded.");
                out.write(block,0,count);
            }
            if(out.size()==0)throw new IllegalArgumentException("Choose a non-empty file.");
            return out.toByteArray();
        }
    }
    @Override protected void onActivityResult(int code,int status,Intent data){
        super.onActivityResult(code,status,data);
        if(pending==null||code<PICK||code>EXPORT)return;
        Result r=pending;pending=null;
        final File photo=capture;capture=null;
        final byte[] export=exportData;exportData=null;
        final boolean multi=reports;
        if(status!=RESULT_OK){
            if(photo!=null)photo.delete();
            if(code==EXPORT)r.error("cancelled","Save cancelled.",null);else r.success(Collections.emptyList());
            return;
        }
        background(r,()->{
            if(code==EXPORT){
                try(OutputStream out=getContentResolver().openOutputStream(data.getData(),"w")){out.write(export);}
                return null;
            }
            if(code==CAMERA){
                try{
                    byte[] raw=read(new FileInputStream(photo),32*MB);
                    return Collections.singletonList(item("Report.jpg","image/jpeg",resize(raw,2400,false)));
                }finally{photo.delete();}
            }
            List<Uri> inputs=new ArrayList<>();
            if(data.getClipData()!=null){
                for(int i=0;i<data.getClipData().getItemCount();i++)inputs.add(data.getClipData().getItemAt(i).getUri());
            }else inputs.add(data.getData());
            if(inputs.size()>(multi?3:1))throw new IllegalArgumentException("Select up to three reports at once.");
            List<Map<String,Object>> result=new ArrayList<>();
            int left=(multi?5:10)*MB;
            for(Uri u:inputs){
                if(u==null||!"content".equals(u.getScheme()))throw new IllegalArgumentException("Choose a file on your device.");
                String name="Report",mime=getContentResolver().getType(u);
                try(Cursor q=getContentResolver().query(u,new String[]{OpenableColumns.DISPLAY_NAME},null,null,null)){
                    if(q!=null&&q.moveToFirst())name=q.getString(0);
                }
                byte[] bytes=read(getContentResolver().openInputStream(u),left);left-=bytes.length;
                result.add(item(name==null?"Report":name,mime==null?"application/octet-stream":mime,bytes));
            }
            return result;
        });
    }
    private static byte[] resize(byte[] raw,int max,boolean png)throws IOException{
        BitmapFactory.Options o=new BitmapFactory.Options();o.inJustDecodeBounds=true;
        BitmapFactory.decodeByteArray(raw,0,raw.length,o);
        if(o.outWidth<1||o.outHeight<1||o.outWidth>20000||o.outHeight>20000)
            throw new IllegalArgumentException("Choose a valid JPG, PNG or WebP photo.");
        o.inJustDecodeBounds=false;o.inSampleSize=1;
        while(Math.max(o.outWidth,o.outHeight)/o.inSampleSize>max*1.6)o.inSampleSize*=2;
        Bitmap src=BitmapFactory.decodeByteArray(raw,0,raw.length,o);
        if(src==null)throw new IOException();
        int orientation=1;
        try{orientation=new ExifInterface(new ByteArrayInputStream(raw)).getAttributeInt(ExifInterface.TAG_ORIENTATION,1);}catch(IOException ignored){}
        float zoom=Math.min(1f,max/(float)Math.max(src.getWidth(),src.getHeight()));
        Matrix m=new Matrix();m.setScale(zoom,zoom);
        switch(orientation){
            case 3:case 4:m.postRotate(180);break;
            case 6:case 5:m.postRotate(90);break;
            case 7:case 8:m.postRotate(-90);break;
        }
        if(orientation==2||orientation==4||orientation==5||orientation==7)m.postScale(-1,1);
        Bitmap result=Bitmap.createBitmap(src,0,0,src.getWidth(),src.getHeight(),m,true);
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        result.compress(png?Bitmap.CompressFormat.PNG:Bitmap.CompressFormat.JPEG,93,out);
        if(result!=src)src.recycle(); result.recycle();
        return out.toByteArray();
    }
    @Override protected void onResume(){
        super.onResume();
        resumed=true;
        resumeMic();
    }
    @Override protected void onPause(){
        resumed=false;
        if(liveActive()&&live.conversation)live.stop();
        super.onPause();
    }
    @Override protected void onStop(){
        cancelPermission();
        if(liveActive())live.stop();
        byte[] clip=recorder.stop();
        if(clip.length>0)interrupted=clip;
        super.onStop();
    }
    @Override protected void onDestroy(){
        cancelPermission();
        if(liveActive())live.cancel();
        interrupted=null;recorder.stop();files.shutdown();super.onDestroy();
    }
}
