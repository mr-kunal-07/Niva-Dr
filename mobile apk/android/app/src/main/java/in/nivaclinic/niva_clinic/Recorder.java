package in.nivaclinic.niva_clinic;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;
import io.flutter.plugin.common.MethodChannel.Result;
import java.io.ByteArrayOutputStream;
import java.util.Arrays;
import java.util.function.Consumer;

final class Recorder {
    private AudioRecord mic;
    private volatile boolean running;
    private Thread capture;
    volatile double level;
    private ByteArrayOutputStream data;

    boolean isRunning(){return running;}

    synchronized void start(Result r){
        try { start((Consumer<short[]>)null); r.success(null); }
        catch(RuntimeException e){r.error("mic","Microphone is busy or unavailable.",null);}
    }

    synchronized void start(Consumer<short[]> listener){
        if(running)throw new IllegalStateException("Already recording");
        stop();
        try {
            int size=AudioRecord.getMinBufferSize(16000,AudioFormat.CHANNEL_IN_MONO,AudioFormat.ENCODING_PCM_16BIT);
            mic=new AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION,16000,
                AudioFormat.CHANNEL_IN_MONO,AudioFormat.ENCODING_PCM_16BIT,Math.max(8192,size));
            data=new ByteArrayOutputStream();
            mic.startRecording();
            if(mic.getRecordingState()!=AudioRecord.RECORDSTATE_RECORDING)throw new IllegalStateException();
            running=true;
            final AudioRecord source=mic;
            final ByteArrayOutputStream sink=data;
            capture=new Thread(()->{
                short[] buf=new short[800];
                try {
                    while(running&&sink.size()<960000){
                        int n=source.read(buf,0,buf.length);
                        if(n<=0)break;
                        n=Math.min(n,(960000-sink.size())/2);
                        int peak=0;
                        for(int i=0;i<n&&sink.size()<960000;i++){
                            int v=buf[i];peak=Math.max(peak,Math.abs(v));
                            sink.write(v&255);sink.write((v>>8)&255);
                        }
                        level=Math.min(1.0,peak/14000.0);
                        if(listener!=null)listener.accept(Arrays.copyOf(buf,n));
                    }
                }finally{
                    try{source.stop();}catch(Exception ignored){}
                    level=0;
                }
            },"NivaAudio");
            capture.start();
        }catch(RuntimeException e){stop();throw e;}
    }
    synchronized byte[] stop(){
        running=false;
        if(capture!=null){try{capture.join(350);}catch(InterruptedException e){Thread.currentThread().interrupt();}}
        if(mic!=null){mic.release();mic=null;}
        capture=null;
        byte[] bytes=data!=null?data.toByteArray():new byte[0]; data=null;
        return bytes;
    }
}
