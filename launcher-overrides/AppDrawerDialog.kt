package com.subarudrive.os

import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.content.pm.ResolveInfo
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.widget.*

class AppDrawerDialog(private val context:Context) {
    private val pm=context.packageManager
    private val all=pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER),0)
        .filter{it.activityInfo.packageName!=context.packageName}
        .sortedBy{it.loadLabel(pm).toString().lowercase()}
    private var category="All Apps"
    private var query=""
    private lateinit var grid:GridLayout
    private lateinit var count:TextView
    private lateinit var dialog:AlertDialog
    private val cats=listOf("All Apps","Navigation","Media","Communication","Tools","System")
    private fun dp(v:Int)=(v*context.resources.displayMetrics.density).toInt()
    private fun tileBg(color:Int,stroke:Int=0)=GradientDrawable().apply{setColor(color);cornerRadius=dp(14).toFloat();if(stroke!=0)setStroke(dp(1),stroke)}
    private fun matches(app:ResolveInfo):Boolean{
        val label=app.loadLabel(pm).toString().lowercase()
        val pkg=app.activityInfo.packageName.lowercase()
        if(query.isNotBlank()&&!label.contains(query.lowercase())&&!pkg.contains(query.lowercase()))return false
        val key=label+" "+pkg
        return when(category){
            "Navigation"->listOf("map","nav","waze","gps").any{key.contains(it)}
            "Media"->listOf("music","youtube","video","radio","spotify","media").any{key.contains(it)}
            "Communication"->listOf("phone","message","contact","whatsapp","bluetooth").any{key.contains(it)}
            "Tools"->listOf("file","calculator","camera","gallery","clock").any{key.contains(it)}
            "System"->listOf("setting","system","bluetooth","launcher").any{key.contains(it)}
            else->true
        }
    }
    fun show(){
        val root=LinearLayout(context).apply{orientation=LinearLayout.VERTICAL;setPadding(dp(22),dp(18),dp(22),dp(16));background=tileBg(Color.rgb(7,13,24))}
        val header=LinearLayout(context).apply{orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL}
        val title=TextView(context).apply{text="ALL APPS";textSize=21f;setTextColor(Color.WHITE);typeface=Typeface.DEFAULT_BOLD}
        count=TextView(context).apply{text="";textSize=13f;setTextColor(0xFF8FA7C2.toInt())}
        header.addView(title,LinearLayout.LayoutParams(0,dp(38),1f));header.addView(count);root.addView(header)
        val search=EditText(context).apply{hint="Search installed apps";textSize=16f;setTextColor(Color.WHITE);setHintTextColor(0xFF8094AB.toInt());isSingleLine=true;setPadding(dp(16),0,dp(16),0);background=tileBg(Color.rgb(16,29,46),0xFF29435E.toInt())}
        val searchLp=LinearLayout.LayoutParams(-1,dp(48));searchLp.topMargin=dp(12);root.addView(search,searchLp)
        val tabs=HorizontalScrollView(context).apply{isHorizontalScrollBarEnabled=false}
        val tabRow=LinearLayout(context).apply{orientation=LinearLayout.HORIZONTAL};tabs.addView(tabRow)
        val tabViews=mutableMapOf<String,TextView>()
        fun updateTabs(){tabViews.forEach{(name,v)->v.background=tileBg(if(name==category)0xFF073B65.toInt() else 0xFF111F31.toInt(),if(name==category)0xFF00A9FF.toInt() else 0xFF253B53.toInt());v.setTextColor(if(name==category)0xFF8EDBFF.toInt() else 0xFF9EADC0.toInt())}}
        cats.forEach{name->
            val chip=TextView(context).apply{text=name;textSize=13f;gravity=Gravity.CENTER;setPadding(dp(15),dp(10),dp(15),dp(10));setTypeface(null,Typeface.BOLD)}
            val lp=LinearLayout.LayoutParams(-2,dp(40));lp.rightMargin=dp(8);lp.topMargin=dp(12);tabRow.addView(chip,lp);tabViews[name]=chip
            chip.setOnClickListener{category=name;updateTabs();rebuild()}
        }
        root.addView(tabs)
        val scroll=ScrollView(context).apply{isFillViewport=true}
        grid=GridLayout(context).apply{columnCount=5;useDefaultMargins=false};scroll.addView(grid)
        val scrollLp=LinearLayout.LayoutParams(-1,0,1f);scrollLp.topMargin=dp(12);root.addView(scroll,scrollLp)
        dialog=AlertDialog.Builder(context).setView(root).setNegativeButton("CLOSE",null).create()
        fun addApp(app:ResolveInfo){
            val tile=LinearLayout(context).apply{orientation=LinearLayout.VERTICAL;gravity=Gravity.CENTER;setPadding(dp(5),dp(9),dp(5),dp(9))}
            val icon=ImageView(context).apply{setImageDrawable(app.loadIcon(pm));scaleType=ImageView.ScaleType.FIT_CENTER;background=tileBg(0xFF17263A.toInt(),0xFF30465F.toInt());setPadding(dp(13),dp(13),dp(13),dp(13))}
            tile.addView(icon,LinearLayout.LayoutParams(dp(58),dp(58)))
            val label=TextView(context).apply{text=app.loadLabel(pm).toString();textSize=12f;setTextColor(0xFFE5EDF7.toInt());gravity=Gravity.CENTER;maxLines=2;ellipsize=android.text.TextUtils.TruncateAt.END}
            val labelLp=LinearLayout.LayoutParams(-1,dp(36));labelLp.topMargin=dp(6);tile.addView(label,labelLp)
            tile.setOnClickListener{try{context.startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setClassName(app.activityInfo.packageName,app.activityInfo.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));dialog.dismiss()}catch(_:Exception){Toast.makeText(context,"Unable to open app",Toast.LENGTH_SHORT).show()}}
            grid.addView(tile,GridLayout.LayoutParams().apply{width=0;height=dp(112);columnSpec=GridLayout.spec(GridLayout.UNDEFINED,1f);setMargins(dp(3),dp(2),dp(3),dp(2))})
        }
        fun build(){
            grid.removeAllViews();val found=all.filter{matches(it)};count.text=found.size.toString()+" APPS"
            found.forEach{addApp(it)}
            if(found.isEmpty()){val empty=TextView(context).apply{text="No apps found";setTextColor(0xFF91A3B9.toInt());textSize=16f;gravity=Gravity.CENTER};grid.addView(empty,GridLayout.LayoutParams().apply{width=dp(400);height=dp(120)})}
        }
        rebuild={build()}
        search.addTextChangedListener(object:TextWatcher{
            override fun beforeTextChanged(s:CharSequence?,start:Int,count:Int,after:Int){}
            override fun onTextChanged(s:CharSequence?,start:Int,before:Int,count:Int){query=s?.toString().orEmpty();build()}
            override fun afterTextChanged(s:Editable?){}
        })
        updateTabs();build();dialog.show()
        dialog.window?.setBackgroundDrawableResource(android.R.color.transparent)
        dialog.window?.setLayout((context.resources.displayMetrics.widthPixels*0.94f).toInt(),(context.resources.displayMetrics.heightPixels*0.90f).toInt())
    }
    private lateinit var rebuild:()->Unit
}
