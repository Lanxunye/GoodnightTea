package cn.goodnighttea.player

import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import kotlin.math.*

private fun DrawScope.stage(top:Color, bottom:Color, body:DrawScope.()->Unit) {
    val u = size.height/200f
    drawRoundRect(Brush.linearGradient(listOf(top,bottom)),cornerRadius=CornerRadius(26*u))
    translate(center.x,0f) { scale(u,u,Offset.Zero) { body() } }
}

private fun DrawScope.shadow(y:Float) {
    scale(1f,.14f,Offset(0f,y)) {
        drawCircle(Brush.radialGradient(listOf(Color(0x600d221e),Color.Transparent),Offset(0f,y),94f),94f,Offset(0f,y))
    }
}

fun DrawScope.beatArt(preset:Int, phase:Float, night:Boolean) =
    stage(if(night) Color(0xff19162d) else Color(0xffefebff),
        if(night) Color(0xff132938) else Color(0xffdef4ff)) {
    val radius = size.width*84f/size.height
    val ink = Brush.horizontalGradient(listOf(Color(0xffac78fb),Color(0xff6864ed),Color(0xff34bad5)),-radius,radius)
    for(i in -36..36) {
        val x = i/36f
        val left = exp(-12f*(x+.34f).pow(2))
        val right = exp(-12f*(x-.34f).pow(2))
        val amp = left*abs(cos(phase+x*8f)) + right*abs(cos(phase-x*(8f+preset*3f)))
        val h = 2f+65f*amp
        drawLine(ink,Offset(radius*x,100f-h),Offset(radius*x,100f+h),3.6f,StrokeCap.Round)
    }
}

fun DrawScope.handBell(angle:Float,night:Boolean) = stage(
    if(night) Color(0xff35231e) else Color(0xffffead7),
    if(night) Color(0xff42292e) else Color(0xfffff3f6)) {
    shadow(176f)
    rotate(angle,Offset(0f,27f)) {
        val gold=Brush.horizontalGradient(listOf(0xff995131,0xffffa400,0xfffffabe,0xffffbd09,0xffe5791d,0xff8e4430).map { Color(it) },-42f,42f)
        val wood=Brush.horizontalGradient(listOf(Color(0xff35170e),Color(0xffbf7d43),Color(0xff361708),Color.Black),-8f,8f)
        drawRoundRect(wood,Offset(-8f,24f),Size(16f,72f),CornerRadius(6f))
        drawCircle(gold,12f,Offset(0f,24f))
        drawCircle(Color(0xffaa6639),10f,Offset(0f,24f))
        for(y in listOf(34f,80f,87f)) drawRoundRect(gold,Offset(-11f,y),Size(22f,5f),CornerRadius(2f))
        drawCircle(gold,9f,Offset(0f,171f))
        val shell=Path().apply {
            moveTo(-51f,159f)
            cubicTo(-21f,152f,-45f,90f,0f,90f)
            cubicTo(45f,90f,21f,152f,51f,159f)
            close()
        }
        drawPath(shell,gold)
        drawOval(gold,Offset(-52f,154f),Size(104f,13f))
        drawOval(Color(0x66944b25),Offset(-45f,159f),Size(90f,6f))
        drawLine(Color(0x99fff8d4),Offset(-35f,149f),Offset(35f,149f),2f)
    }
}

fun DrawScope.slime(delta:Offset, pressure:Float, contact:Float, dark:Boolean) =
    stage(if(dark) Color(0xff102a30) else Color(0xffe0faf5),
        if(dark) Color(0xff22443d) else Color(0xffdceecf)) {
    val dx=delta.x.coerceIn(-80f,80f)
    val dy=delta.y.coerceIn(-40f,58f)
    val pull=min(1f,hypot(dx,dy)/74f)
    val squash=pressure*(1f-pull*.88f)
    val height=120f-22f*squash-dy*.74f
    val lean=dx*.87f+contact*pressure*10f
    val spread=min(85f,size.width*65f/size.height)
    fun point(u:Float,v:Float):Offset {
        val width=spread*(1f+squash*.15f-pull*v*.4f)
        val d=(u-contact*.6f)*3f
        return Offset(lean*v*v+u*width,164f-v*height+23f*squash*exp(-d*d)*v*v)
    }
    fun Path.beginAt(p:Offset)=moveTo(p.x,p.y)
    fun Path.curve(a:Offset,b:Offset,c:Offset)=cubicTo(a.x,a.y,b.x,b.y,c.x,c.y)
    val body=Path().apply {
        moveTo(0f,164f)
        curve(point(-.68f,-.01f),point(-1.05f,.05f),point(-1f,.33f))
        curve(point(-.96f,.68f),point(-.62f,.93f),point(-.37f,.97f))
        curve(point(-.18f,1.01f),point(.16f,1.03f),point(.39f,.94f))
        curve(point(.7f,.85f),point(1.02f,.55f),point(1f,.29f))
        curve(point(.98f,.03f),point(.61f,-.02f),point(0f,0f))
        close()
    }
    fun bubble(p:Offset,r:Float) {
        drawCircle(Brush.verticalGradient(listOf(Color(0x90116c63),Color(0x2688ffca),Color(0xbeedfff5)),p.y-r,p.y+r),r,p)
        drawCircle(Color(0x99ffffff),r,p,style=Stroke(.55f))
        drawCircle(Color.White,r*.23f,p-Offset(r*.32f,r*.39f))
    }
    shadow(165f)
    bubble(Offset(-spread*1.19f,140f),7f)
    bubble(Offset(spread*1.16f,157f),10f)
    drawPath(body,Brush.radialGradient(listOf(Color(0xffddffcd),Color(0xff60ebb8),
        Color(0xff00af8f),Color(0xff006c65),Color(0xff003f49)),point(-.38f,.87f),145f))
    clipPath(body) {
        drawPath(body,Brush.radialGradient(listOf(Color(0xcaadff87),Color.Transparent),point(.22f,.02f),56f))
        if(pressure>0) drawPath(body,Brush.radialGradient(listOf(Color(0xff004642).copy((pressure*.54f).coerceIn(0f,1f)),Color.Transparent),point(contact*.54f,.81f),36f))
        repeat(30) {
            val v=.16f+.59f*(it*37%61)/61f
            val u=.77f*sin(it*7.48f)
            bubble(point(u,v),when(it) { 3,18 -> 5.4f; 7,11,16 -> 3.6f; else -> 1.1f+it%4*.39f })
        }
        val shine=Path().apply {
            beginAt(point(-.82f,.53f))
            curve(point(-.74f,.76f),point(-.39f,.97f),point(-.15f,.93f))
            curve(point(-.43f,.85f),point(-.53f,.69f),point(-.82f,.53f))
        }
        drawPath(shine,Color.White.copy(.8f))
        drawCircle(Color.White.copy(.8f),3.1f,point(-.83f,.47f))
        val rim=Path().apply {
            beginAt(point(-.83f,.15f))
            curve(point(-.37f,.02f),point(.61f,-.03f),point(.93f,.34f))
        }
        drawPath(rim,Brush.horizontalGradient(listOf(Color.Transparent,Color(0xb4dbff92),Color.Transparent),-73f,85f),style=Stroke(4f))
    }
    drawPath(body,Color.White.copy(.5f),style=Stroke(1.2f))
}

fun DrawScope.aroma(lit:Boolean, pulse:Float) = stage(Color(0xff110e2b),Color(0xff512335)) {
    repeat(21) {
        val p=Offset(sin(it*4.1f)*118f,15f+it*8f)
        val r=3f+it%7
        drawCircle(Brush.radialGradient(listOf(Color(0x99ffad52),Color.Transparent),p,r),r,p)
    }
    drawOval(Color(0xff996447),Offset(-72f,170f),Size(144f,18f))
    drawOval(Color(0xff472527),Offset(-69f,171f),Size(138f,14f))
    val wax=Brush.linearGradient(listOf(Color(0xffffbf86),Color(0xff723634)),Offset(-40f,84f),Offset(40f,173f))
    drawRoundRect(wax,Offset(-46f,83f),Size(92f,96f),CornerRadius(15f))
    drawOval(Color(0xfff6b572),Offset(-46f,75f),Size(92f,22f))
    drawOval(Color(0xffb16b42),Offset(-25f,81f),Size(50f,12f))
    drawLine(Color(0x88fff6e4),Offset(-35f,109f),Offset(-35f,148f),9f,StrokeCap.Round)
    drawCircle(Color(0xaffff4df),16f,Offset(0f,136f),style=Stroke(1f))
    drawArc(Color(0xfffbe3cc),0f,180f,true,Offset(-9f,126f),Size(18f,16f))
    drawLine(Color(0xff3d1e18),Offset(0f,86f),Offset(0f,64f),3f)
    if(lit) {
        val p=Offset(0f,54f)
        drawCircle(Brush.radialGradient(listOf(Color(0xcaff9b21),Color.Transparent),p,68f),68f,p)
        scale(1f,pulse,Offset(0f,71f)) {
            val flame=Path().apply {
                moveTo(2f,13f)
                cubicTo(-48f,89f,42f,90f,2f,13f)
            }
            drawPath(flame,Brush.verticalGradient(listOf(Color(0xfff27a26),Color(0xffffce51),Color.White,Color(0xff9772f8)),13f,72f))
            drawOval(Color.White,Offset(-7f,43f),Size(14f,22f))
        }
    }
}
