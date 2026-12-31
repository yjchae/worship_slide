import 'dart:convert';
import 'dart:io';

import '../domain/export_style.dart';
import '../domain/slide_background.dart';
import 'media_player_html.dart';

/// Windows 발표 창(WebView2)은 가사 PNG 폴더를 이 가상 호스트로 연결한다(`overlay_dir`).
/// macOS 는 file:// 로 바로 읽는다. 네이티브 `media_layer.cpp` 의 kOverlayHost 와 같아야 한다.
const kWindowsOverlayHost = 'overlay.worship';

/// 가사 뒤에서 반복 재생하는 배경 영상(항목 배경의 [SlideBackground.videoPath]).
///
/// 발표 창 미디어 레이어 하나에 "배경 색 → 영상 → 어둡게 → 가사 PNG" 를 겹쳐 띄운다.
/// Windows 는 슬라이드를 GDI 로 부모 창에 그리고 레이어는 그 위 자식 창이라, 가사를 영상
/// 위에 그리려면 가사도 레이어 안에 있어야 한다. 그래서 가사만 투명 PNG 로 구워
/// (`LyricsOverlayRenderer`) 레이어가 맨 위에 얹는다. 두 플랫폼이 같은 방식을 쓴다.
///
/// 페이지를 넘기면 레이어는 그대로 두고(key 가 영상 경로뿐이라 곡을 나눠도·같은 영상 곡이
/// 이어져도 끊기지 않는다) 가사 PNG 만 `setOverlay(url)` 로 바꾼다.
class SlideBackdrop {
  const SlideBackdrop({
    required this.videoPath,
    required this.dim,
    this.overlayPath,
    this.clocks = const [],
  });

  /// null = 영상 없이 시계·타이머만 얹는 편집 페이지(그림이 불투명이라 바탕이 필요 없다).
  final String? videoPath;

  /// 영상 위에 까는 검정의 불투명도(0~[SlideBackground.maxVideoDim]). 밝은 영상에서 가사가 읽히게.
  final double dim;

  /// 이 페이지 가사만 그린 투명 PNG. 아직 굽지 않았으면(미리보기) null —
  /// null 이면 발표 창에 보내지 않고 평소 슬라이드로 낸다.
  final String? overlayPath;

  /// 그림 위에 매초 다시 그릴 시계·타이머([clockLayerJson]).
  final List<Map<String, dynamic>> clocks;

  static const double fadeIn = 1.0;
  static const double fadeOut = 1.0;

  SlideBackdrop withOverlay(
    String path, {
    List<Map<String, dynamic>> clocks = const [],
  }) => SlideBackdrop(
    videoPath: videoPath,
    dim: dim,
    overlayPath: path,
    clocks: clocks,
  );

  /// 레이어를 그대로 둘지 가리는 값. 페이지·항목과 상관없이 영상·어둡기만 본다.
  String get key => videoPath == null
      ? 'clock'
      : 'backdrop|$videoPath|${dim.toStringAsFixed(2)}';

  /// 가사 PNG 를 레이어 페이지가 읽을 주소로.
  static String overlayUrl(String path, {required bool windows}) => windows
      ? 'https://$kWindowsOverlayHost/'
            '${Uri.encodeComponent(path.split(RegExp(r'[\\/]')).last)}'
      : Uri.file(path).toString();

  /// 발표 창에 보내는 `media` 칸. 네이티브는 다른 미디어와 똑같이 다루고, key 가 같으면
  /// `overlay_js` 가 바뀌었을 때만 그걸 실행한다.
  Map<String, dynamic> toPageJson(ExportStyle style, {required bool windows}) {
    final url = overlayUrl(overlayPath!, windows: windows);
    final color = colorToHex(style.backgroundColor);
    // 시계 글자 그림도 가사 PNG 와 같은 폴더에 있다.
    final faces = [
      for (final c in clocks)
        {...c, 'atlas': overlayUrl(c['atlas'] as String, windows: windows)},
    ];
    // 시계가 없는 페이지로 넘어가면 둘째 값이 없어 시계가 지워진다.
    final extra = faces.isEmpty
        ? ''
        : ',${_js(jsonEncode({'clocks': faces, 'color': color}))}';
    return {
      'kind': 'video',
      'source': videoPath ?? '',
      'fade_in': fadeIn,
      // 시계만 있는 레이어는 바로 치운다(그림은 아래 슬라이드에도 있다).
      'fade_out': videoPath == null ? 0.0 : fadeOut,
      'key': key,
      'backdrop': true,
      'overlay_dir': File(overlayPath!).parent.path,
      // 레이어 페이지가 아직 안 떴으면 false — macOS 는 그걸 보고 잠시 뒤 다시 부른다.
      'overlay_js':
          'window.setOverlay?(setOverlay(${_js(url)}$extra),true):false',
      'html': backdropPlayerHtml(
        videoPath: videoPath,
        overlayUrl: url,
        color: color,
        dim: dim,
        clocks: faces,
        windows: windows,
      ),
    };
  }
}

// </script> 가 경로에 있어도 스크립트가 안 끊기게.
String _js(String value) => jsonEncode(value).replaceAll('<', r'\u003c');

/// 배경 영상 레이어 페이지. 네이티브가 부르는 것은 [mediaPlayerHtml] 과 같다 —
/// `fadeOut()`(다른 미디어로 바뀜)·`setBlack(on)`·`toggle()`, 그리고 `setOverlay(url)`.
/// 가사가 이 레이어 안에 있으므로 발표 보기 '영역 확대'·포인터도 여기서 그린다
/// (`setZoom(on,x,y,size)`·`setPtr(mode,x,y,size)` — 슬라이드 페이지와 같은 계산, macOS `pointerCSS`).
/// 소리는 늘 끄고 반복한다. 재생 위치는 보내지 않는다(발표 보기 재생바가 안 뜬다).
String backdropPlayerHtml({
  required String? videoPath,
  required String overlayUrl,
  required String color,
  required double dim,
  required bool windows,
  List<Map<String, dynamic>> clocks = const [],
}) {
  final src = videoPath == null
      ? null
      : windows
      ? 'https://$kWindowsMediaHost/'
            '${Uri.encodeComponent(videoPath.split(RegExp(r'[\\/]')).last)}'
      : Uri.file(videoPath).toString();
  final config = _js(
    jsonEncode({
      'src': src,
      'overlay': overlayUrl,
      'clocks': clocks,
      'windows': windows,
      'color': color,
      'dim': dim.clamp(0, SlideBackground.maxVideoDim),
      'fadeIn': SlideBackdrop.fadeIn,
      'fadeOut': SlideBackdrop.fadeOut,
    }),
  );
  return _backdropTemplate.replaceFirst(
    '/*CONFIG*/null',
    'JSON.parse($config)',
  );
}

const _backdropTemplate = r'''<!DOCTYPE html><html><head><meta charset="utf-8">
<style>
html,body{margin:0;width:100%;height:100%;overflow:hidden;background:transparent;}
#root,#v,#dim,#t,#c{position:absolute;left:0;top:0;width:100%;height:100%;}
#root{transform-origin:0 0;overflow:hidden;}
#ptr{position:absolute;display:none;pointer-events:none;z-index:99;
     transform:translate(-50%,-50%);line-height:1;text-align:center;}
#ptr.dot{border-radius:50%;
  background:radial-gradient(circle,rgba(255,64,64,.95) 0%,rgba(255,0,0,.55) 45%,rgba(255,0,0,0) 72%);}
#v{object-fit:cover;opacity:0;}
#dim{background:#000;}
/* 가사 PNG 는 16:9 로 굽는다. 화면 비율이 달라도 글자가 찌그러지지 않게 contain. */
#t,#c{object-fit:contain;}
</style></head><body>
<div id="root"><video id="v" muted loop playsinline preload="auto"></video><div id="dim"></div><img id="t" alt=""><canvas id="c" width="1920" height="1080"></canvas></div>
<div id="ptr"></div>
<script>
var C=/*CONFIG*/null;
var root=document.getElementById('root'), v=document.getElementById('v'), t=document.getElementById('t');
root.style.background=C.color;
document.getElementById('dim').style.opacity=C.dim;
var timers={};
// el 의 투명도를 지금 값에서 to 까지 secs 초 동안. 같은 el 에 하던 페이드는 이어받는다.
function ramp(el,to,secs,done){
  var id=el.id; clearInterval(timers[id]);
  // #v 는 CSS 로 0 에서 시작한다(인라인 값이 없으면 계산된 값).
  var from=parseFloat(el.style.opacity||getComputedStyle(el).opacity), t0=Date.now();
  if(!(secs>0)){ el.style.opacity=to; if(done) done(); return; }
  timers[id]=setInterval(function(){
    var k=Math.min(1,(Date.now()-t0)/(secs*1000));
    el.style.opacity=from+(to-from)*k;
    if(k>=1){ clearInterval(timers[id]); if(done) done(); }
  },40);
}
var black=false, paused=false;
// 다음 가사는 다 읽은 뒤에 바꾼다 — 바꾸는 사이 빈 화면이 깜빡이지 않게. 늦게 온 옛 요청은 버린다.
// 시계·타이머([opt] = JSON {clocks, color})는 그 그림과 같은 순간에 바뀐다.
var want='', seq=0;
window.setOverlay=function(url,opt){
  var o=opt?JSON.parse(opt):{}, n=++seq;
  want=url;
  var img=new Image();
  function show(ok){
    if(n!==seq) return;
    if(ok) t.src=url; else t.removeAttribute('src');
    if(o.color&&!C.src) root.style.background=o.color;
    setClocks(o.clocks||[]);
  }
  img.onload=function(){ show(true); };
  img.onerror=function(){ show(false); };
  img.src=url;
};
// ── 시계·타이머 ── 글자 그림(atlas)을 칸 폭대로 이어 붙이고 디자인(판·카드·링…)을 두른다.
var clocks=[], drawn=null, atlases={};
function setClocks(list){
  clocks=list;
  clocks.forEach(function(c){
    if(atlases[c.atlas]) return;
    var im=atlases[c.atlas]=new Image();
    im.onload=function(){ drawn=null; drawClocks(); };
    im.src=c.atlas;
  });
  drawn=null; drawClocks();
}
function two(n){ return (n<10?'0':'')+n; }
function span(ms){
  var s=ms<=0?0:Math.ceil(ms/1000), h=Math.floor(s/3600);
  return (h>0?h+':':'')+two(Math.floor(s/60)%60)+':'+two(s%60);
}
// Dart PageClockSpec.text 와 같은 규칙. c.since = 흐르기 시작한 시각(epoch ms, 멈춰 있으면 null).
function clockText(c,now){
  var d=new Date(now), ran=c.accumulated+(c.since==null?0:Math.max(0,now-c.since));
  if(c.clock==='countdown') return span(c.duration*1000-ran);
  if(c.clock==='countup') return span(Math.floor(ran/1000)*1000);
  var h=d.getHours(), m=d.getMinutes(), s=d.getSeconds();
  if(c.clock==='until'){
    var day=86400000, at=((h*60+m)*60+s)*1000+d.getMilliseconds();
    var left=((c.target*60000-at)%day+day)%day;
    return span(left>day/2?0:left);
  }
  return (c.hour12?(h<12?'오전 ':'오후 ')+(h%12||12):two(h))+':'+two(m)+(c.seconds?':'+two(s):'');
}
// Dart PageClockSpec.read 와 같은 규칙.
function reading(c,now){
  var d=new Date(now), ran=c.accumulated+(c.since==null?0:Math.max(0,now-c.since));
  var h=d.getHours(), m=d.getMinutes(), s=d.getSeconds(), day=(h*60+m)*60+s, f=s/60;
  if(c.clock==='countup') f=Math.floor(ran/1000)%60/60;
  if(c.clock==='countdown') f=Math.max(0,Math.ceil((c.duration*1000-ran)/1000))/c.duration;
  if(c.clock==='until'){
    var ms=((c.target*60000-day*1000-d.getMilliseconds())%86400000+86400000)%86400000;
    f=ms>43200000?0:Math.min(1,Math.ceil(ms/1000)/3600);
  }
  return {text:clockText(c,now), fraction:f, day:day};
}
function drawClocks(){
  var now=Date.now(), rs=clocks.map(function(c){ return reading(c,now); });
  var sig=JSON.stringify(rs);
  if(sig===drawn) return;
  drawn=sig;
  var g=document.getElementById('c').getContext('2d');
  g.setTransform(1,0,0,1,0,0);
  g.clearRect(0,0,1920,1080);
  clocks.forEach(function(c,i){
    g.save();
    g.translate((c.rect[0]+c.rect[2]/2)*1920,(c.rect[1]+c.rect[3]/2)*1080);
    g.rotate(c.rot*Math.PI/180);
    drawClock(g,c,rs[i],c.rect[2]*1920,c.rect[3]*1080);
    g.restore();
  });
}
// 상자 가운데가 (0,0). Dart PageClockGlyphs.paint 와 자리·크기가 같다.
function drawClock(g,c,r,bw,bh){
  var design=c.design||'plain', h=c.height, accent=c.accent, TAU=Math.PI*2;
  var chars=r.text.split('');
  function digit(ch){ return ch>='0'&&ch<='9'; }
  function glyph(ch,x,y){
    var im=atlases[c.atlas], q=c.cells[ch], p=c.pad, ch2=Math.ceil(h)+p*2;
    if(!q||!im||!im.complete||!im.naturalWidth) return;
    g.drawImage(im,q[0],q[1],q[2],ch2,x-p,y-p,q[2],ch2);
  }
  // canvas roundRect 는 옛 macOS WebView 에 없다.
  function round(x,y,w,hh,q){
    g.beginPath(); g.moveTo(x+q,y);
    g.arcTo(x+w,y,x+w,y+hh,q); g.arcTo(x+w,y+hh,x,y+hh,q); g.arcTo(x,y+hh,x,y,q); g.arcTo(x,y,x+w,y,q);
    g.closePath();
  }
  function box(x,y,w,hh,rad,color){ g.fillStyle=color; round(x,y,w,hh,rad); g.fill(); }
  function faint(draw){ g.save(); g.globalAlpha=0.25; draw(); g.restore(); }
  if(['ring','dots','dial','face','minimal'].indexOf(design)>=0){
    var d=Math.min(bw,bh);
    g.translate(c.align==='left'?(d-bw)/2:c.align==='right'?(bw-d)/2:0,0);
    if(design==='dots'){
      g.fillStyle=accent;
      for(var i=0;i<24;i++){
        var angle=i*TAU/24;
        g.beginPath(); g.arc(Math.sin(angle)*d*0.45,-Math.cos(angle)*d*0.45,d*0.025,0,TAU);
        if(i<r.fraction*24) g.fill(); else faint(function(){ g.fill(); });
      }
    }else if(design==='ring'){
      var t=d*0.07, rad=(d-t)/2;
      var arc=function(f){ g.beginPath(); g.arc(0,0,rad,-TAU/4,-TAU/4+TAU*f); g.stroke(); };
      g.strokeStyle=accent; g.lineWidth=t; g.lineCap='round';
      faint(function(){ arc(1); });
      if(r.fraction>0) arc(r.fraction);
    }else{
      drawDial(g,c,r,d/2,glyph); return;
    }
    var tw=chars.reduce(function(a,ch){ return a+c.cells[ch][3]; },0), tk=Math.min(1,d*0.74/tw,d*0.6/h), tx=-tw/2;
    g.scale(tk,tk);
    chars.forEach(function(ch){ glyph(ch,tx,-h/2); tx+=c.cells[ch][3]; });
    return;
  }
  var cards=design==='cards', segmented=design==='segments', progress=segmented||design==='bar';
  var padX=design==='panel'?h*0.35:design==='capsule'?h*0.48:0;
  function advance(ch){ return c.cells[ch][3]+(!cards?0:digit(ch)?h*0.32:h*0.06); }
  var w=chars.reduce(function(a,ch){ return a+advance(ch); },0)+padX*2;
  var tall={panel:h*1.2,cards:h*1.1,bar:h*1.2,capsule:h*1.32,segments:h*1.32}[design]||h;
  var k=Math.min(1,bw/w,bh/tall);
  g.save();
  g.translate(c.align==='left'?-bw/2:c.align==='right'?bw/2-w*k:-w*k/2,0);
  g.scale(k,k);
  if(design==='panel') box(0,-tall/2,w,tall,h/4,accent);
  if(design==='capsule'){
    var radius=Math.min(w,tall)/2, inset=h*0.0275;
    faint(function(){ box(0,-tall/2,w,tall,radius,accent); });
    g.strokeStyle=accent; g.lineWidth=h*0.055;
    round(inset,-tall/2+inset,w-2*inset,tall-2*inset,radius-inset); g.stroke();
  }
  var top=progress?-tall/2:-h/2, x=padX;
  chars.forEach(function(ch){
    var a=advance(ch), card=cards&&digit(ch);
    if(card) box(x+h*0.04,-tall/2,a-h*0.08,tall,h*0.12,accent);
    glyph(ch,x+(a-c.cells[ch][3])/2,top);
    if(card){ g.fillStyle='rgba(0,0,0,0.45)'; g.fillRect(x+h*0.04,-h*0.012,a-h*0.08,h*0.024); }
    x+=a;
  });
  g.restore();
  if(segmented){
    var step=bw/12, gap=Math.min(h*0.06*k,step*0.25), thick=h*0.14*k, y=tall*k/2-thick;
    var sw=step-gap, radius=Math.min(thick,sw)/2;
    for(var j=0;j<12;j++){
      var sx=-bw/2+j*step+gap/2, amount=Math.max(0,Math.min(1,r.fraction*12-j));
      if(amount===1){
        box(sx,y,sw,thick,radius,accent);
      }else{
        faint(function(){ box(sx,y,sw,thick,radius,accent); });
        if(amount>0){
          g.save(); g.clip(); g.fillStyle=accent; g.fillRect(sx,y,sw*amount,thick); g.restore();
        }
      }
    }
  }else if(progress){
    var th=h*0.12*k, y=tall*k/2-th;
    faint(function(){ box(-bw/2,y,bw,th,th/2,accent); });
    round(-bw/2,y,bw,th,th/2); g.clip();
    g.fillStyle=accent; g.fillRect(-bw/2,y,bw*r.fraction,th);
  }
}
function drawDial(g,c,r,R,glyph){
  var TAU=Math.PI*2, isClock=c.clock==='clock', face=c.design==='face', minimal=c.design==='minimal';
  var second=face?'#FF5A4F':c.accent; // PageClockDesign.dial.defaultAccent
  function at(turn,len){ return [Math.sin(turn*TAU)*R*len,-Math.cos(turn*TAU)*R*len]; }
  function line(a,b,width,color){
    g.strokeStyle=color; g.lineWidth=R*width; g.lineCap='round';
    g.beginPath(); g.moveTo(a[0],a[1]); g.lineTo(b[0],b[1]); g.stroke();
  }
  g.fillStyle=c.accent;
  if(face){ g.beginPath(); g.arc(0,0,R*0.97,0,TAU); g.fill(); }
  if(!isClock&&r.fraction>0){
    g.beginPath();
    if(r.fraction<1) g.moveTo(0,0);
    g.arc(0,0,R*0.78,-TAU/4,-TAU/4+TAU*Math.min(1,r.fraction)); g.closePath(); g.fill();
  }
  if(!minimal){
    g.strokeStyle=c.ink; g.lineWidth=R*0.05;
    g.beginPath(); g.arc(0,0,R*0.97,0,TAU); g.stroke();
  }
  for(var i=0;i<12;i+=minimal?3:1) line(at(i/12,0.88),at(i/12,face?0.87:i%3?0.82:0.76),i%3?0.025:0.045,c.ink);
  if(!isClock) return;
  if(face) for(var n=1;n<=12;n++){
    var chars=(''+n).split(''), k=R*0.27/c.height, o=at(n/12,0.67);
    var x=-chars.reduce(function(a,ch){ return a+c.cells[ch][3]; },0)/2;
    g.save(); g.translate(o[0],o[1]); g.scale(k,k);
    chars.forEach(function(ch){ glyph(ch,x,-c.height/2); x+=c.cells[ch][3]; });
    g.restore();
  }
  var s=r.day;
  line([0,0],at(s/43200,0.48),minimal?0.065:0.08,c.ink);
  line([0,0],at(Math.floor(s/60)/60,0.7),minimal?0.04:0.055,c.ink);
  if(c.seconds) line(at(s/60+0.5,0.15),at(s/60,0.76),0.025,second);
  g.fillStyle=second; g.beginPath(); g.arc(0,0,R*0.06,0,TAU); g.fill();
}
setInterval(drawClocks,100);
v.onplaying=function(){ if(!black) ramp(v,1,C.fadeIn); };
v.onerror=function(){ v.style.display='none'; }; // 영상을 못 열면 색 + 가사만
window.fadeOut=function(){
  if(!C.src){
    // 시계만: Windows 레이어는 바탕이 불투명 검정이라 지우면 검게 번쩍인다 — 네이티브가 치울 때까지 그대로 둔다.
    if(!C.windows) ramp(root,0,0.15);
    return;
  }
  ramp(root,0,C.fadeOut,function(){ v.pause(); });
};
window.setBlack=function(on){
  black=on;
  if(on) ramp(root,0,0.4,function(){ if(black) v.pause(); });
  else { if(!paused) v.play().catch(function(){}); ramp(root,1,0.4); }
};
// 발표 보기 미디어 버튼(이 페이지엔 안 뜨지만 단축키 등으로 오면): 영상만 멈추고 다시.
window.toggle=function(){
  if(black) return;
  paused=!paused;
  if(paused) v.pause(); else v.play().catch(function(){});
};
window.seek=function(){};
// 확대: 영역(0~1)을 창 가운데에 채운다. 포인터는 위치만 확대를 따라가고 크기는 그대로.
var Z={on:false,x:0,y:0,s:1}, P=null;
function zoomFit(){ return Z.on ? {k:1/Z.s, cx:Z.x+Z.s/2, cy:Z.y+Z.s/2} : {k:1,cx:0.5,cy:0.5}; }
window.setZoom=function(on,x,y,size){
  Z={on:on,x:x,y:y,s:Math.max(size,0.01)};
  var f=zoomFit();
  root.style.transform = on
    ? 'translate('+((0.5-f.k*f.cx)*100)+'vw,'+((0.5-f.k*f.cy)*100)+'vh) scale('+f.k+')'
    : 'none';
  if(P) setPtr(P[0],P[1],P[2],P[3]);
};
window.setPtr=function(mode,x,y,size){
  P=[mode,x,y,size];
  var e=document.getElementById('ptr');
  if(mode==='off'){ e.style.display='none'; return; }
  var f=zoomFit(), px=0.5+f.k*(x-f.cx), py=0.5+f.k*(y-f.cy);
  e.className=mode; e.style.display='block';
  e.style.left=(px*100)+'%'; e.style.top=(py*100)+'%';
  if(mode==='hand'){
    e.style.width='auto'; e.style.height='auto'; e.style.fontSize=size+'px'; e.textContent='\u{1F446}';
  } else {
    e.textContent=''; e.style.fontSize='0'; e.style.width=size+'px'; e.style.height=size+'px';
  }
};
t.src=C.overlay; want=C.overlay;
setClocks(C.clocks||[]);
if(C.src){ v.src=C.src; v.play().catch(function(){}); } else v.style.display='none';
</script></body></html>''';
