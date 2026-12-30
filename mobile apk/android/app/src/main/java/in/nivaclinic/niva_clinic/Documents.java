package in.nivaclinic.niva_clinic;

import android.app.Activity;
import android.graphics.*;
import android.graphics.pdf.PdfDocument;
import android.graphics.pdf.PdfRenderer;
import android.os.*;
import android.print.*;
import android.text.*;
import java.io.*;
import java.util.List;

final class Documents {
    // PdfRenderer requires a seekable descriptor. Unlink this private copy
    // immediately after opening it; the descriptor owns it during rendering.
    static Object render(File cache,byte[] raw,Integer index)throws IOException{
        File source=File.createTempFile("niva",".pdf",cache);
        try {
            try(FileOutputStream stream=new FileOutputStream(source)){stream.write(raw);}
            try(ParcelFileDescriptor fd=ParcelFileDescriptor.open(source,ParcelFileDescriptor.MODE_READ_ONLY)){
                source.delete();
                try(PdfRenderer renderer=new PdfRenderer(fd)){
                    if(index==null)return renderer.getPageCount();
                    try(PdfRenderer.Page page=renderer.openPage(index)){
                        float scale=2400f/Math.max(1,Math.max(page.getWidth(),page.getHeight()));
                        Bitmap b=Bitmap.createBitmap(Math.max(1,Math.round(page.getWidth()*scale)),
                            Math.max(1,Math.round(page.getHeight()*scale)),Bitmap.Config.ARGB_8888);
                        try {
                            b.eraseColor(Color.WHITE);page.render(b,null,null,PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
                            ByteArrayOutputStream out=new ByteArrayOutputStream();
                            b.compress(Bitmap.CompressFormat.PNG,100,out); return out.toByteArray();
                        }finally{b.recycle();}
                    }
                }
            }
        }finally{source.delete();}
    }

    static byte[] make(String title,List<String> lines,byte[] logo)throws IOException {
        PdfDocument doc=new PdfDocument();
        try {
            int n=1;
            PdfDocument.Page page=start(doc,n,title);
            Canvas canvas=page.getCanvas();
            int y=94;
            if(logo!=null){
                Bitmap mark=BitmapFactory.decodeByteArray(logo,0,logo.length);
                if(mark!=null){
                    float f=42f/Math.max(mark.getWidth(),mark.getHeight());
                    canvas.drawBitmap(mark,null,new RectF(501,22,501+f*mark.getWidth(),22+f*mark.getHeight()),null);
                    mark.recycle();
                }
            }
            TextPaint paint=new TextPaint(Paint.ANTI_ALIAS_FLAG);
            for(String row:lines){
                boolean heading=row.startsWith("# ");
                String content=heading?row.substring(2):row;
                paint.setColor(heading?0xff086859:0xff183631);
                paint.setTypeface(heading?Typeface.DEFAULT_BOLD:Typeface.DEFAULT);
                paint.setTextSize(heading?13:12);
                y+=heading?9:2;
                StaticLayout block=StaticLayout.Builder.obtain(content,0,content.length(),paint,505)
                    .setLineSpacing(3,1).setIncludePad(false).build();
                int first=0;
                while(first<block.getLineCount()){
                    if(y>766){
                        doc.finishPage(page);page=start(doc,++n,title);canvas=page.getCanvas();y=94;
                    }
                    int bottom=first;
                    while(bottom<block.getLineCount()&&block.getLineBottom(bottom)-block.getLineTop(first)+y<=798)bottom++;
                    if(bottom==first)bottom++;
                    int height=block.getLineBottom(bottom-1)-block.getLineTop(first);
                    canvas.save();canvas.clipRect(45,y,550,y+height);
                    canvas.translate(45,y-block.getLineTop(first));block.draw(canvas);canvas.restore();
                    first=bottom;y+=height;
                }
                y+=3;
            }
            doc.finishPage(page);
            ByteArrayOutputStream out=new ByteArrayOutputStream();doc.writeTo(out);return out.toByteArray();
        } finally { doc.close(); }
    }
    private static PdfDocument.Page start(PdfDocument doc,int number,String title){
        PdfDocument.Page page=doc.startPage(new PdfDocument.PageInfo.Builder(595,842,number).create());
        Canvas canvas=page.getCanvas();
        TextPaint p=new TextPaint(Paint.ANTI_ALIAS_FLAG);
        p.setColor(0xff086859);p.setTypeface(Typeface.DEFAULT_BOLD);
        StaticLayout name;
        int size=19;
        do {
            p.setTextSize(size--);
            name=StaticLayout.Builder.obtain(title,0,title.length(),p,442).setIncludePad(false).build();
        } while(name.getHeight()>52 && size>=8);
        canvas.save();
        canvas.translate(45,45-name.getHeight()/2f);
        name.draw(canvas);
        canvas.restore();
        canvas.drawLine(45,75,550,75,p);
        p.setTextSize(10);p.setColor(0xff526b65);
        canvas.drawText("Page "+number,508,819,p);
        return page;
    }
    static void print(Activity activity,byte[] bytes,String title){
        PrintManager manager=(PrintManager)activity.getSystemService(Activity.PRINT_SERVICE);
        manager.print(title,new PrintDocumentAdapter(){
            @Override public void onLayout(PrintAttributes old,PrintAttributes next,CancellationSignal signal,LayoutResultCallback cb,Bundle extras){
                if(signal.isCanceled())cb.onLayoutCancelled();
                else cb.onLayoutFinished(new PrintDocumentInfo.Builder("Consultation.pdf")
                    .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).setPageCount(PrintDocumentInfo.PAGE_COUNT_UNKNOWN).build(),true);
            }
            @Override public void onWrite(PageRange[] pages,ParcelFileDescriptor dest,CancellationSignal signal,WriteResultCallback cb){
                new Thread(()->{
                    try(OutputStream out=new ParcelFileDescriptor.AutoCloseOutputStream(dest)){
                        if(signal.isCanceled()){cb.onWriteCancelled();return;}
                        out.write(bytes);out.flush();cb.onWriteFinished(new PageRange[]{PageRange.ALL_PAGES});
                    }catch(IOException e){cb.onWriteFailed("Unable to print document.");}
                },"NivaPrint").start();
            }
        },new PrintAttributes.Builder().setMediaSize(PrintAttributes.MediaSize.ISO_A4).build());
    }
}
