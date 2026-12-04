import re, sys, json
src, out = sys.argv[1], sys.argv[2]
s = open(src, encoding='utf-8').read()
head = s.split('<helmet>')[1].split('</helmet>')[0]
body = s.split('</helmet>')[1].split('</x-dc>')[0]
blobs = {'984e2ed848649693cd2c590b3ed023ca':'logo','168ba69241dde1b0180dcd98c31bf155':'lab_run','814c08ba5366e9f6c36858f8ec92b167':'schem_run',
 'c3ed19f3457ea7631e6765ab69014166':'contactor_exploded','1d80028ce4ce665e6d641aa54eb3094d':'lab_machines','91312fc9bdf2865c95c9103e011c940c':'motor','700c760d413b55d585de3ac93072b52a':'panel'}
for k,v in blobs.items(): body = body.replace('/_blob/'+k, 'img/%s.webp'%v)
assert '/_blob/' not in body

def block(name):
    m = re.search(r'<sc-for list="\{\{%s\}\}"[^>]*>(.*?)</sc-for>' % re.escape(name), body, re.S); return m
feats = [('01','محاكاة واقعية','قواطع تفصل، وأوفرلود يفصل، ومحرك يدور'),('02','كشف أخطاء التوصيل','مكان الخطأ وسببه وطريقة إصلاحه'),('03','دوائر جاهزة','تشغيل مباشر وعكس حركة وستار دلتا'),('04','أعطال كما في الواقع','شرر القصر واحتراق السلك والملف'),('05','شرح صوتي','بالعربية الفصحى لكل مكوّن وأجزائه'),('06','يعمل دون إنترنت','وتحديثات صغيرة تصل تلقائيًا')]
faq = [('كيف أحصل على رقم الجهاز؟','افتح التطبيق، فتظهر شاشة التفعيل وفيها رقم جهازك مع زر للنسخ.'),('هل أحتاج إلى الإنترنت أثناء الاستخدام؟','لا، يعمل التطبيق دون إنترنت. يلزم الإنترنت فقط لتنزيل التحديثات.'),('كيف أجدد اشتراكي؟','حوّل قيمة الخطة عبر إنستاباي أو المحفظة، وأرسل صورة التحويل ورقم جهازك عبر واتساب.'),('هل يعمل الكود على أكثر من جهاز؟','كل كود مرتبط برقم جهاز واحد. لكل جهاز إضافي كود مستقل.')]
m = block('feats'); t = m.group(1)
body = body.replace(m.group(0), ''.join(t.replace('{{f.n}}',a).replace('{{f.t}}',b).replace('{{f.d}}',c) for a,b,c in feats))
m = block('faq'); t = m.group(1)
body = body.replace(m.group(0), ''.join(t.replace('{{q.q}}',a).replace('{{q.a}}',b) for a,b in faq))
# tabs / dots / points / terms -> empty containers filled by JS
body = body.replace(block('tabs').group(0), '').replace('role="tablist"', 'role="tablist" id="tabs"')
body = body.replace(block('dots').group(0), '<span id="dots" style="display:inline-flex;gap:8px"></span>')
body = body.replace(block('cur.points').group(0), '').replace('font-size:14px;color:#E6EEF9">\n', 'font-size:14px;color:#E6EEF9" id="cur-points">\n',1)
body = body.replace(block('terms').group(0), '').replace('aria-label="مدة الاشتراك"', 'aria-label="مدة الاشتراك" id="terms"')
rep = {'src="{{cur.img}}" alt="{{cur.title}}"':'id="cur-img" src="img/lab_run.webp" alt=""',
 '>{{cur.title}}<':' id="cur-title"><', '>{{cur.body}}<':' id="cur-body"><',
 'onClick="{{prev}}"':'id="prev"','onClick="{{next}}"':'id="next"',
 '>{{price}}<':' id="price">350<','>{{per}}<':' id="per"><',
 'value="{{device}}" onInput="{{onDevice}}"':'autocomplete="off"','onClick="{{request}}"':'id="req"',
 '<span dir="ltr" style="color:#fff">{{device}}</span>':'<span dir="ltr" style="color:#fff" id="dev-echo"></span>'}
for a,b in rep.items():
    assert a in body, a; body = body.replace(a,b)
body = re.sub(r'<sc-if value="\{\{showErr\}\}"[^>]*>(.*?)</sc-if>', lambda m: m.group(1).replace('<div role="alert"','<div id="err" hidden role="alert"'), body, flags=re.S)
body = re.sub(r'<sc-if value="\{\{showCode\}\}"[^>]*>(.*?)</sc-if>', lambda m: m.group(1).replace('<div role="status"','<div id="ok" hidden role="status"'), body, flags=re.S)
body = re.sub(r'(<h3[^>]*?) id="cur-title">', r'\1 id="cur-title">', body)
assert '{{' not in body and 'sc-' not in body, re.findall(r'.{40}(?:\{\{|sc-).{40}', body)[:5]
js = open(sys.argv[3], encoding='utf-8').read()
html = f'''<!doctype html>
<html lang="ar" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Control Academy — أكاديمية التحكم الكهربائي</title>
<meta name="description" content="معمل افتراضي لتعلّم وتصميم ومحاكاة دوائر التحكم الآلي للمحركات الكهربائية — ويندوز وأندرويد.">
<meta property="og:title" content="Control Academy — أكاديمية التحكم الكهربائي">
<meta property="og:description" content="صمّم دوائر القوى والتحكم وشغّلها في معمل لوحات افتراضي. جرّبه مجانًا 5 أيام.">
<meta property="og:image" content="https://control-academy.pages.dev/img/og.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:url" content="https://control-academy.pages.dev/">
<meta property="og:type" content="website">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="img/logo.webp">
{head}
<style>[hidden]{{display:none!important}}html{{scroll-behavior:smooth}}</style>
</head>
<body>{body}
<script>
{js}
</script>
</body>
</html>
'''
open(out,'w',encoding='utf-8').write(html)
print('ok', len(html))
