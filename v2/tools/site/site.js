(function(){
var T=[
{label:'المحاكاة',title:'المحاكاة التفاعلية',img:'img/lab_run.webp',body:'شاهد دائرتك وهي تعمل: يتلوّن كل سلك بلون فازته، ويظهر الجهد حيثما وصل، ويدور المحرك ستار ثم دلتا.',points:['تشغيل العناصر وفصلها','ضغط يدوي على الكونتاكتور لاختبار القوى','إشعارات بالأعطال وطرق إصلاحها']},
{label:'تصميم الدوائر',title:'رسم الدوائر بالرموز',img:'img/schem_run.webp',body:'ارسم دائرتي القوى والتحكم بالرموز الكلاسيكية وشغّلها، ثم صدّرها ملف PDF بإطار ولوحة بيانات.',points:['ترقيم تلقائي للأسلاك','تتبّع مسار التيار في الرسم','تصدير PDF للطباعة']},
{label:'المكونات',title:'المكونات من الداخل',img:'img/contactor_exploded.webp',body:'كل مكوّن مجسّم يُفكّ إلى أجزائه بأسمائها بالعربية والإنجليزية، مع شرح صوتي لكل جزء.',points:['أكثر من 75 مكونًا مجسّمًا','تفكيك وتركيب','شرح صوتي بالفصحى']},
{label:'خطوط الإنتاج',title:'خطوط إنتاج حقيقية',img:'img/lab_machines.webp',body:'اربط لوحتك بماكينات تعمل بالحساسات ومفاتيح النهاية، وشاهد نتيجة توصيلك على الخط.',points:['سيور وفرز وتعبئة','إشارات مرور ومصاعد','دوائر جاهزة للتدريب']}];
var TERMS=[{label:'3 شهور',price:'150',per:'50 جنيهًا في الشهر'},{label:'6 شهور',price:'250',per:'نحو 42 جنيهًا في الشهر'},{label:'سنة',price:'350',per:'نحو 29 جنيهًا في الشهر'}];
var $=function(id){return document.getElementById(id)},tab=0,term=2;
function el(tag,css,txt){var e=document.createElement(tag);if(css)e.style.cssText=css;if(txt!=null)e.textContent=txt;return e}
function check(){var s=el('span');s.innerHTML='<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="#3FE08E" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" style="flex:none"><path d="M20 6 9 17l-5-5"/></svg>';return s.firstChild}
function renderTab(){var c=T[tab];$('cur-img').src=c.img;$('cur-img').alt=c.title;$('cur-title').textContent=c.title;$('cur-body').textContent=c.body;
 var ul=$('cur-points');ul.innerHTML='';c.points.forEach(function(p){var li=el('li','display:flex;gap:8px;align-items:center');li.appendChild(check());li.appendChild(document.createTextNode(p));ul.appendChild(li)});
 var tb=$('tabs');tb.innerHTML='';T.forEach(function(t,k){var b=el('button',"font-family:Alexandria,sans-serif;font-size:14.5px;font-weight:600;cursor:pointer;padding:10px 8px;border-radius:10px;"+(k===tab?'background:linear-gradient(180deg,#22D3EE,#0EA5E9);color:#032030;border:1px solid #22D3EE;box-shadow:0 0 20px -6px rgba(34,211,238,.8)':'background:rgba(4,10,24,.5);color:#B9C6DE;border:1px solid rgba(56,189,248,.25)'),t.label);b.type='button';b.setAttribute('role','tab');b.setAttribute('aria-selected',k===tab);b.onclick=function(){tab=k;renderTab()};tb.appendChild(b)});
 var d=$('dots');d.innerHTML='';T.forEach(function(t,k){d.appendChild(el('span','display:inline-block;width:'+(k===tab?'22px':'8px')+';height:8px;border-radius:8px;background:'+(k===tab?'#22D3EE':'rgba(185,198,222,.35)')))})}
function renderTerm(){var x=TERMS[term];$('price').textContent=x.price;$('per').textContent=x.per;var g=$('terms');g.innerHTML='';
 TERMS.forEach(function(t,k){var b=el('button','flex:1;font-family:inherit;font-size:13px;font-weight:700;cursor:pointer;padding:7px 4px;border-radius:8px;'+(k===term?'background:#FF9F1C;color:#1C0E00;border:1px solid #FF9F1C':'background:transparent;color:#E6EEF9;border:1px solid rgba(255,159,28,.4)'),t.label);b.type='button';b.setAttribute('role','radio');b.setAttribute('aria-checked',k===term);b.onclick=function(){term=k;renderTerm()};g.appendChild(b)})}
$('prev').onclick=function(){tab=(tab+T.length-1)%T.length;renderTab()};$('next').onclick=function(){tab=(tab+1)%T.length;renderTab()};
var dev=$('dev');dev.oninput=function(){dev.value=dev.value.toUpperCase();$('err').hidden=true;$('ok').hidden=true};
$('req').onclick=function(){var v=dev.value.trim(),ok=/^[A-Z2-7]{5}-[A-Z2-7]{5}$/.test(v);$('err').hidden=ok;$('ok').hidden=!ok;$('dev-echo').textContent=v};
renderTab();renderTerm();
})();
