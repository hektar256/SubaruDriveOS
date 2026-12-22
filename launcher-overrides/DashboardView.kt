package com.subarudrive.os

import android.content.Context
import android.graphics.*
import android.view.MotionEvent
import android.view.View
import java.util.Locale
import kotlin.math.*

/** Responsive Subaru dashboard authored on a 1600x900 design canvas. */
class DashboardView(context: Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val bold = Typeface.create("sans-serif", Typeface.BOLD)
    private val medium = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    private var speed=0; private var rpm=0; private var odo:Double?=0.0; private var trip=0.0
    private var time="--:--"; private var date=""; private var temp:Double?=null
    private var tempSource=""; private var volts:Double?=null; private var internetOk=false
    private var statusText="GPS WAITING FOR FIX"
    var coolant:Int?=null; var obd=false; var weather=-1; var day=true
    var onAction:((Int)->Unit)?=null; var onIntroFinished:(()->Unit)?=null
    private var introSent=false
    private val bg=0xFF070D18.toInt(); private val panel=0xFF101B2B.toInt()
    private val blue=0xFF12A9FF.toInt(); private val muted=0xFF8294AB.toInt()
    private val white=0xFFF2F7FF.toInt()

    fun update(s:Int,r:Int,o:Double?){speed=s;rpm=r;odo=o;invalidate()}
    fun setTime(t:String,d:String){time=t;date=d;invalidate()}
    fun setTelemetry(km:Double,t:Double?,v:Double?,net:Boolean,source:String=tempSource){trip=km;temp=t;volts=v;internetOk=net;tempSource=source;invalidate()}
    fun setBearing(bearingDeg:Float){invalidate()}
    fun setStatus(message:String){statusText=message;invalidate()}
    private fun fill(c:Canvas,color:Int){paint.style=Paint.Style.FILL;paint.color=color;paint.shader=null}
    private fun round(c:Canvas,l:Float,t:Float,r:Float,b:Float,rad:Float,color:Int,stroke:Int=0){
        fill(c,color);c.drawRoundRect(l,t,r,b,rad,rad,paint)
        if(stroke!=0){paint.style=Paint.Style.STROKE;paint.strokeWidth=1.5f;paint.color=stroke;c.drawRoundRect(l,t,r,b,rad,rad,paint);paint.style=Paint.Style.FILL}
    }
    private fun txt(c:Canvas,s:String,x:Float,y:Float,size:Float,color:Int=white,boldFace:Boolean=false,align:Paint.Align=Paint.Align.LEFT){
        fill(c,color);paint.typeface=if(boldFace)bold else medium;paint.textSize=size;paint.textAlign=align;c.drawText(s,x,y,paint)
    }
    private fun line(c:Canvas,x1:Float,y1:Float,x2:Float,y2:Float,color:Int,width:Float=2f){
        fill(c,color);paint.strokeWidth=width;paint.strokeCap=Paint.Cap.ROUND;c.drawLine(x1,y1,x2,y2,paint)
    }
    private fun drawCar(c:Canvas){
        val glow=Paint(Paint.ANTI_ALIAS_FLAG).apply{color=0x5531AFFF;maskFilter=BlurMaskFilter(34f,BlurMaskFilter.Blur.NORMAL)}
        c.drawOval(520f,575f,1110f,650f,glow)
        val body=Path().apply{moveTo(470f,535f);lineTo(510f,470f);quadTo(535f,445f,600f,430f);lineTo(720f,350f);quadTo(760f,325f,820f,325f);lineTo(970f,330f);quadTo(1020f,338f,1055f,390f);lineTo(1120f,435f);quadTo(1150f,450f,1160f,490f);lineTo(1170f,545f);quadTo(1165f,570f,1130f,575f);lineTo(500f,575f);quadTo(465f,570f,470f,535f);close()}
        fill(c,0xFF142A42.toInt());paint.shader=LinearGradient(0f,330f,0f,585f,0xFF9CC5E7.toInt(),0xFF14243A.toInt(),Shader.TileMode.CLAMP);c.drawPath(body,paint);paint.shader=null
        paint.style=Paint.Style.STROKE;paint.strokeWidth=4f;paint.color=0xFF5D9CCB.toInt();c.drawPath(body,paint);paint.style=Paint.Style.FILL
        val glass=Path().apply{moveTo(630f,425f);lineTo(738f,355f);quadTo(765f,340f,812f,340f);lineTo(850f,340f);lineTo(850f,425f);close()}
        fill(c,0xFF0B1728.toInt());c.drawPath(glass,paint)
        val glass2=Path().apply{moveTo(870f,340f);lineTo(965f,344f);quadTo(995f,350f,1024f,410f);lineTo(870f,425f);close()}
        c.drawPath(glass2,paint);line(c,860f,342f,860f,555f,0xFF4D83AE.toInt(),3f)
        round(c,500f,485f,565f,505f,8f,0xFFB9E7FF.toInt());round(c,1085f,482f,1140f,504f,8f,0xFF18A9FF.toInt())
        round(c,680f,555f,960f,566f,4f,0xFF07101D.toInt(),0xFF527A9C.toInt())
        for(x in listOf(610f,1010f)){fill(c,0xFF050A12.toInt());c.drawCircle(x,565f,61f,paint);paint.style=Paint.Style.STROKE;paint.strokeWidth=8f;paint.color=0xFF607C98.toInt();c.drawCircle(x,565f,48f,paint);paint.style=Paint.Style.FILL;c.drawCircle(x,565f,29f,paint);for(i in 0..4){val a=i*PI/2.5;line(c,x,565f,x+28*cos(a).toFloat(),565f+28*sin(a).toFloat(),0xFF789AB8.toInt(),3f)}}
        txt(c,"IMPREZA",835f,520f,17f,0xFFB6D6F2.toInt(),true,Paint.Align.CENTER)
    }
    private fun shortcut(c:Canvas,x:Float,label:String,symbol:String){
        round(c,x,790f,x+176f,870f,17f,0xFF111E30.toInt(),0xFF243B55.toInt())
        round(c,x+13f,804f,x+55f,846f,12f,0xFF092B4B.toInt(),0xFF087EC4.toInt())
        txt(c,symbol,x+34f,834f,23f,0xFF71CFFF.toInt(),true,Paint.Align.CENTER);txt(c,label,x+68f,835f,19f,white,true)
    }
    override fun onDraw(canvas:Canvas){
        super.onDraw(canvas)
        val scale=min(width/1600f,height/900f);val dx=(width-1600f*scale)/2f;val dy=(height-900f*scale)/2f
        canvas.save();canvas.translate(dx,dy);canvas.scale(scale,scale)
        fill(canvas,bg);canvas.drawRect(0f,0f,1600f,900f,paint)
        paint.shader=RadialGradient(820f,460f,760f,intArrayOf(0x22218DDF,0x00070D18),null,Shader.TileMode.CLAMP);canvas.drawRect(0f,0f,1600f,900f,paint);paint.shader=null
        txt(canvas,"MY SUBARU",54f,54f,22f,0xFF8CA6C2.toInt(),true);txt(canvas,"DRIVE SYSTEM",54f,79f,14f,blue,true)
        round(canvas,1300f,24f,1545f,74f,15f,0xFF101C2C.toInt(),0xFF233B55.toInt());txt(canvas,if(internetOk)"● ONLINE" else "● OFFLINE",1422f,55f,16f,if(internetOk)0xFF6BE6AE.toInt() else muted,true,Paint.Align.CENTER)
        round(canvas,55f,110f,390f,270f,22f,panel,0xFF263E59.toInt());txt(canvas,time,82f,202f,82f,white,true);txt(canvas,date,85f,239f,20f,muted);txt(canvas,"KAMPALA  •  EAT",85f,258f,14f,blue,true)
        round(canvas,1210f,110f,1545f,270f,22f,panel,0xFF263E59.toInt());txt(canvas,"WEATHER",1240f,150f,16f,muted,true)
        txt(canvas,temp?.let{String.format(Locale.US,"%.0f°",it)}?:"--°",1240f,218f,54f,white,true)
        txt(canvas,when(weather){0,1,2->"Clear";45,48->"Fog";51,53,55,61,63,65->"Rain";95,96,99->"Storm";else->"Current conditions"},1243f,248f,18f,muted)
        txt(canvas,"DEVICE BATTERY  "+(volts?.let{String.format(Locale.US,"%.1fV",it)}?:"--.-V"),1243f,278f,15f,blue,true)
        round(canvas,55f,310f,390f,470f,22f,panel,0xFF263E59.toInt());txt(canvas,"TRIP METER",84f,354f,17f,muted,true)
        txt(canvas,String.format(Locale.US,"%.1f",trip),84f,420f,57f,white,true);txt(canvas,"KM TODAY",88f,449f,16f,blue,true);line(canvas,85f,465f,355f,465f,0xFF263B52.toInt())
        txt(canvas,"ODOMETER",84f,502f,16f,muted,true);txt(canvas,String.format(Locale.US,"%.1f km",odo?:0.0),84f,544f,27f,white,true);txt(canvas,"DAILY RESET  •  04:00 AM",84f,578f,14f,muted)
        round(canvas,1210f,310f,1545f,470f,22f,panel,0xFF263E59.toInt());txt(canvas,"LIVE VEHICLE DATA",1240f,354f,17f,muted,true)
        txt(canvas,"SPEED",1240f,408f,15f,muted,true);txt(canvas,"$speed",1240f,458f,48f,white,true);txt(canvas,"km/h",1330f,456f,17f,muted)
        txt(canvas,"RPM",1400f,408f,15f,muted,true);txt(canvas,if(obd)"$rpm" else "EST.",1400f,458f,34f,white,true);txt(canvas,statusText.substringBefore("  •").take(30),1240f,505f,14f,blue,true)
        txt(canvas,"2012 SUBARU IMPREZA",800f,130f,19f,0xFF8EAAC7.toInt(),true,Paint.Align.CENTER);txt(canvas,"HATCHBACK",800f,158f,13f,blue,true);drawCar(canvas)
        round(canvas,510f,655f,1090f,755f,20f,0xCC0C1727.toInt(),0xFF1B3550.toInt())
        txt(canvas,"ENGINE",560f,692f,14f,muted,true);txt(canvas,if(obd)"OBD-II CONNECTED" else "GPS DATA MODE",560f,728f,21f,white,true)
        txt(canvas,"COOLANT",850f,692f,14f,muted,true);txt(canvas,coolant?.let{"$it°C"}?:"--°C",850f,728f,26f,white,true)
        shortcut(canvas,55f,"Navigation","N");shortcut(canvas,245f,"Music","♫");shortcut(canvas,435f,"Bluetooth","B");shortcut(canvas,625f,"All Apps","▦")
        shortcut(canvas,815f,"Phone","☎");shortcut(canvas,1005f,"Settings","⚙");shortcut(canvas,1195f,"Radio","◉");shortcut(canvas,1385f,"Clock","◷")
        txt(canvas,"GPS  •  "+if(statusText.contains("LOST"))"SIGNAL LOST" else "READY",58f,120f,12f,muted,true)
        canvas.restore()
        if(!introSent){introSent=true;post{onIntroFinished?.invoke()}}
    }
    override fun onTouchEvent(e:MotionEvent):Boolean{
        if(e.action!=MotionEvent.ACTION_UP)return true
        val scale=min(width/1600f,height/900f);val x=(e.x-(width-1600f*scale)/2f)/scale;val y=(e.y-(height-900f*scale)/2f)/scale
        val action=when{y in 790f..875f->when{x<231f->1;x<421f->2;x<611f->4;x<801f->0;x<991f->7;x<1181f->5;x<1371f->3;else->10};y in 110f..270f&&x<390f->10;else->-1}
        if(action>=0)onAction?.invoke(action);return true
    }
}
