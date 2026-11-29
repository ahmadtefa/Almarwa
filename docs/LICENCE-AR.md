# إصدار مفاتيح «المروه لايت» بنفس مولّد كيان

المولّد هو نفسه (`tools/license-generator/kayan-license.mjs` في مستودع كيان)، لكن بمفتاح منفصل وبادئة منفصلة: مفاتيح كيان (KYN) مش بتفتح المروه لايت، ومفاتيح المروه لايت (ALM1) مش بتفتح كيان.

## مرة واحدة: تجهيز المفتاح (على جهازك أنت فقط)
في PowerShell، من مجلد المولّد:

```
$env:KAYAN_LICENSE_HOME = "D:\almarwa-license-home"
$env:KAYAN_KEY_PREFIX = "ALM1"
$env:KAYAN_REQUEST_PREFIX = "ALMREQ1"
node kayan-license.mjs init
```

- ده بيعمل مفتاح خاص جديد في المجلد `D:\almarwa-license-home`. **المفتاح الخاص ده سر: متبعتوش لأي حد ومتحطوش في GitHub ولا في الشات.** خد نسخة احتياطية منه في مكان آمن (`node kayan-license.mjs backup --out ...`).
- هيطبعلك المفتاح العام (`-----BEGIN PUBLIC KEY-----`). ده الوحيد اللي يتحط في المستودع: احفظه في ملف اسمه `distribution/public-key.pem` جوه مستودع Almarwa وابعتني أو ارفعه.

> لازم المتغيرات التلاتة تتكتب في **كل** نافذة PowerShell قبل أي أمر للمروه لايت. من غيرهم المولّد هيصدر مفاتيح كيان.

## لكل عميل
1. أنشئ ترخيص: 
   `node kayan-license.mjs licence create --ref "اسم المحل" --seats 2 --term 1y`
   (هيطبع رقم الترخيص `lic_...`). مدة التجربة والمدد: `15d` أو `1m` أو `6m` أو `1y` أو `P` (دائم).
2. العميل يفتح البرنامج ← زر «تفعيل» ← ينسخ **كود الطلب** (يبدأ بـ `ALMREQ1.`) ويبعتهولك.
3. أصدر كود التفعيل:
   `node kayan-license.mjs issue activation --licence lic_xxx --request ALMREQ1.…`
   وابعت للعميل الكود الطالع (يبدأ بـ `ALM1.`).
4. العميل يلصقه في خانة التفعيل ← تفعيل.

## بعد كده
- تجديد: `node kayan-license.mjs issue renewal --licence lic_xxx --term 1y`
- زيادة مستخدمين: `node kayan-license.mjs issue seats --licence lic_xxx --increase 2`
- نقل لجهاز تاني: العميل يبعت كود الطلب من الجهاز الجديد، وأنت: `node kayan-license.mjs issue transfer --licence lic_xxx --request ALMREQ1.…`
- كل كود يشتغل مرة واحدة بس على الجهاز. لو ضاع ابعت كود جديد.
- قبل ما تبعت أي كود تقدر تعاينه من غير إصدار بـ `--dry-run`.

## لو فيه مشكلة
- البرنامج بيقول «الكود ده لبرنامج تاني»: الكود اتصدر من غير المتغيرات (طلع KYN). اكتبها وأصدر تاني.
- «التفعيل غير مجهز على النسخة دي»: نسخة التثبيت اتبنت من غير `distribution/public-key.pem`.
