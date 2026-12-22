package cn.goodnighttea.player

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.*

@Composable
fun Cup(modifier: Modifier, tint: Color) {
    Canvas(modifier) {
        val u=size.minDimension/100
        drawOval(tint,Offset(60*u,24*u),Size(36*u,34*u),style=Stroke(7*u))
        val cup=Path().apply {
            moveTo(10*u,22*u); lineTo(79*u,22*u)
            cubicTo(80*u,56*u,69*u,74*u,45*u,74*u)
            cubicTo(21*u,74*u,10*u,56*u,10*u,22*u)
        }
        drawPath(cup,tint)
        drawLine(tint,Offset(7*u,82*u),Offset(88*u,82*u),7*u,StrokeCap.Round)
    }
}

@Composable
fun RecordCover(side:Int) {
    val radius=RoundedCornerShape((side*.096f).dp)
    val wine=Color(0xff921f32)
    Box(Modifier.size(side.dp).shadow(if(side>100) 14.dp else 1.dp,radius,
        ambientColor=wine,spotColor=wine).clip(radius).background(
        Brush.linearGradient(listOf(Color(0xff9e3638),Color(0xff54131c)))),
        contentAlignment=Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            repeat(12) { drawCircle(Color.White.copy(.12f),size.width*(.58f+it*.062f)/2,
                style=Stroke(.8.dp.toPx())) }
            drawCircle(Color.White.copy(.10f),size.width*.255f)
        }
        Cup(Modifier.size((side*.24f).dp), Color.White.copy(.94f))
    }
}

@Composable
fun Segments(labels:List<String>, selected:Int, select:(Int)->Unit) {
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.onSurface.copy(.075f),
        RoundedCornerShape(11.dp)).padding(3.dp)) {
        labels.forEachIndexed { i,name ->
            val shape=RoundedCornerShape(9.dp)
            val highlight=if(i==selected) Modifier.shadow(2.dp,shape).background(MaterialTheme.colorScheme.surface,shape) else Modifier
            Box(Modifier.weight(1f).then(highlight).clip(shape).selectable(i==selected,role=Role.RadioButton) { select(i) }.heightIn(min=35.dp),
                contentAlignment=Alignment.Center) {
                Text(name,fontSize=14.sp,fontWeight=if (i==selected) FontWeight.SemiBold else FontWeight.Normal)
            }
        }
    }
}

@Composable
fun StudioSheet(close:()->Unit,body:@Composable ()->Unit, actions:@Composable ()->Unit,busy:Boolean,state:StudioState) {
    Dialog(onDismissRequest={ if(!busy) close() },properties=DialogProperties(usePlatformDefaultWidth=false)) {
        Surface(Modifier.fillMaxWidth().widthIn(max=560.dp).fillMaxHeight(.95f).imePadding(),
            shape=RoundedCornerShape(26.dp),color=MaterialTheme.colorScheme.background) {
            Column {
                Box(Modifier.fillMaxWidth().height(58.dp)) {
                    TextButton(close,Modifier.align(Alignment.CenterStart),enabled=!busy) { Text("关闭") }
                    Text("录制助眠声轨",Modifier.align(Alignment.Center),fontWeight=FontWeight.Bold)
                }
                Box(Modifier.weight(1f).padding(horizontal=18.dp)) { body() }
                Surface(color=MaterialTheme.colorScheme.surface) {
                    Row(Modifier.fillMaxWidth().padding(14.dp),verticalAlignment=Alignment.CenterVertically,
                        horizontalArrangement=Arrangement.SpaceEvenly) {
                        if(state.recording) Text("●  "+time(clockTick()-state.started),color=MaterialTheme.colorScheme.primary)
                        actions()
                    }
                }
            }
        }
    }
}
