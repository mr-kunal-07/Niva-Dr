package in.nivaclinic.niva_clinic;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;
import io.flutter.plugin.common.MethodChannel.Result;
import java.io.ByteArrayOutputStream;

final class Recorder {
    private AudioRecord mic;
    private volatile boolean running;
    private Thread capture;
    volatile double level;
    private ByteArrayOutputStream data;

    boolean isRunning(){return running;}

    synchronized void start(Result r){
        if(running){r.error("busy","Already recording.",null);return;}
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
                        int peak=0;
                        for(int i=0;i<n&&sink.size()<960000;i++){
                            int v=buf[i];peak=Math.max(peak,Math.abs(v));
                            sink.write(v&255);sink.write((v>>8)&255);
                        }
                        level=Math.min(1.0,peak/14000.0);
                    }
                }finally{
                    try{source.stop();}catch(Exception ignored){}
                    level=0;
                }
            },"NivaAudio");
            capture.start();
            r.success(null);
        }catch(Exception e){stop();r.error("mic","Microphone is busy or unavailable.",null);}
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
