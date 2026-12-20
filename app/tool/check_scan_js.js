// فحص مسار القراءة بالجافاسكريبت من غير متصفح: بنولّد باركود EAN-13 حقيقي بنفسنا،
// بنحوّله لنفس شكل إطار الكاميرا (RGBA)، وبعدها بنقراه بالملف اللي بيشتغل في المتصفح.
//
// التشغيل: node app/tool/check_scan_js.js
'use strict';

const path = require('path');

// zxing.min.js ملف UMD: في المتصفح بيرمي ZXing على window، وفي node بيرجّعه من require.
// الملف اللي بيشتغل في المتصفح بياخده من window، فبنحطه على globalThis هنا.
const ZXing = require(path.join(__dirname, '..', 'web', 'zxing.min.js'));
globalThis.ZXing = ZXing;
const scan = require(path.join(__dirname, '..', 'web', 'almarwa_scan.js'));

// جداول EAN-13: كل رقم ليه ٧ بتات، والرقم الأول بيحدد ترتيب L/G للنص الشمال.
const L = ['0001101', '0011001', '0010011', '0111101', '0100011', '0110001', '0101111', '0111011', '0110111', '0001011'];
const G = ['0100111', '0110011', '0011011', '0100001', '0011101', '0111001', '0000101', '0010001', '0001001', '0010111'];
const R = ['1110010', '1100110', '1101100', '1000010', '1011100', '1001110', '1010000', '1000100', '1001000', '1110100'];
const PARITY = ['LLLLLL', 'LLGLGG', 'LLGGLG', 'LLGGGL', 'LGLLGG', 'LGGLLG', 'LGGGLL', 'LGLGLG', 'LGLGGL', 'LGGLGL'];

function ean13CheckDigit(digits12) {
  let sum = 0;
  for (let i = 0; i < 12; i++) sum += Number(digits12[i]) * (i % 2 === 0 ? 1 : 3);
  return String((10 - (sum % 10)) % 10);
}

function ean13Bits(digits13) {
  const parity = PARITY[Number(digits13[0])];
  let bits = '101';
  for (let i = 0; i < 6; i++) {
    const d = Number(digits13[i + 1]);
    bits += parity[i] === 'L' ? L[d] : G[d];
  }
  bits += '01010';
  for (let i = 7; i < 13; i++) bits += R[Number(digits13[i])];
  return bits + '101';
}

// بيرسم الباركود كصورة رمادي (RGBA) بعرض وارتفاع زي إطار الكاميرا.
function frame(digits13, width, height) {
  const bits = ean13Bits(digits13);
  const margin = Math.round(width * 0.08);
  const module = Math.max(1, Math.floor((width - margin * 2) / bits.length));
  const data = new Uint8ClampedArray(width * height * 4).fill(255);
  for (let x = 0; x < width; x++) {
    const index = Math.floor((x - margin) / module);
    const dark = index >= 0 && index < bits.length && bits[index] === '1';
    if (!dark) continue;
    for (let y = 0; y < height; y++) {
      const i = (y * width + x) * 4;
      data[i] = 0; data[i + 1] = 0; data[i + 2] = 0; data[i + 3] = 255;
    }
  }
  return { data: data, width: width, height: height };
}

let failures = 0;
function check(name, ok, detail) {
  console.log((ok ? 'OK   ' : 'FAIL ') + name + (detail ? ' -> ' + detail : ''));
  if (!ok) failures++;
}

check('ZXing متاحة للـ JS', scan.available() === true);

// الرقم اللي على العلبة: آخر رقم لازم يكون رقم التحقق
const base = '622107703301';
const ean = base + ean13CheckDigit(base);
check('رقم تحقق EAN-13', ean === '6221077033010', ean);

// ١) إطار كامل زي الكاميرا
const full = frame(ean, 720, 182);
const r1 = scan.decode(full);
check('قراءة EAN-13', !!r1 && r1.text === ean, r1 && r1.text + ' / ' + r1.format);

// ٢) إطار صغير (الكاميرا بعيدة): لازم برضه تتقرا
const small = scan.decode(frame(ean, 360, 90));
check('EAN-13 في إطار صغير', !!small && small.text === ean, small && small.text);

// ٣) إطار أبيض فاضي: مفيش قراءة ومفيش استثناء
const blank = { data: new Uint8ClampedArray(720 * 182 * 4).fill(255), width: 720, height: 182 };
check('إطار من غير كود', scan.decode(blank) === null);

// ٤) إطار رمادي مش واضح: مفيش قراءة ومفيش استثناء
const noise = { data: new Uint8ClampedArray(720 * 182 * 4), width: 720, height: 182 };
for (let i = 0; i < noise.data.length; i += 4) {
  const v = (i / 4) % 7 < 3 ? 120 : 140;
  noise.data[i] = v; noise.data[i + 1] = v; noise.data[i + 2] = v; noise.data[i + 3] = 255;
}
check('إطار مش واضح', scan.decode(noise) === null);

// ٥) رقم تحقق غلط (زي 6221077033018): ZXing بيرفضه، وده اللي بيحصل مع الملصقات الغلط
const bad = scan.decode(frame('6221077033018', 720, 182));
check('باركود برقم تحقق غلط مايتقراش', bad === null, bad && bad.text);

// ٦) الحتة اللي الكود فيها مش في نص الصورة: كل محاولة (فوق/وسط/تحت) بتقرا شريطها.
// ده اللي كان بيوقع القراءة على الموبايل: الكود فوق الشاشة أو تحت، وقارئ ZXing بيعيّن نص الصورة.
function frameAt(digits13, width, height, centerY, opts) {
  const bits = ean13Bits(digits13);
  const barWidth = (opts && opts.barWidth) || Math.round(width * 0.55);
  const barHeight = (opts && opts.barHeight) || Math.round(height * 0.18);
  const margin = Math.round(barWidth * 0.08);
  const mod = Math.max(1, Math.floor((barWidth - margin * 2) / bits.length));
  const data = new Uint8ClampedArray(width * height * 4).fill((opts && opts.inverted) ? 0 : 255);
  for (let i = 3; i < data.length; i += 4) data[i] = 255;
  const x0 = Math.round((width - barWidth) / 2);
  const y0 = Math.round(centerY - barHeight / 2);
  for (let x = 0; x < barWidth; x++) {
    const index = Math.floor((x - margin) / mod);
    const dark = index >= 0 && index < bits.length && bits[index] === '1';
    if (!dark) continue;
    for (let y = 0; y < barHeight; y++) {
      const px = x0 + x, py = y0 + y;
      if (px < 0 || py < 0 || px >= width || py >= height) continue;
      const i = (py * width + px) * 4;
      const v = (opts && opts.inverted) ? 255 : 0;
      data[i] = v; data[i + 1] = v; data[i + 2] = v; data[i + 3] = 255;
    }
  }
  return { data: data, width: width, height: height };
}

const W = 720, H = 1280;
const top = frameAt(ean, W, H, Math.round(H * 0.12));
const bottom = frameAt(ean, W, H, Math.round(H * 0.88));
const middle = frameAt(ean, W, H, Math.round(H * 0.5));
const tiny = frameAt(ean, W, H, Math.round(H * 0.5), { barWidth: Math.round(W * 0.35) });
const inverted = frameAt(ean, W, H, Math.round(H * 0.5), { inverted: true });

const byAttempt = (frame, name) => {
  for (let a = 0; a < scan.attempts.length; a++) {
    const hit = scan.decode(frame, a);
    if (hit && hit.text === ean) return hit.region;
  }
  return null;
};

check('كود فوق الشاشة بيتقرا', byAttempt(top, 'top') !== null, byAttempt(top, 'top'));
check('كود تحت الشاشة بيتقرا', byAttempt(bottom, 'bottom') !== null, byAttempt(bottom, 'bottom'));
check('كود في النص بيتقرا', byAttempt(middle, 'middle') !== null, byAttempt(middle, 'middle'));
check('كود صغير (٣٥٪ من العرض) بيتقرا', byAttempt(tiny, 'tiny') !== null, byAttempt(tiny, 'tiny'));
check('كود أبيض على أسود بيتقرا', byAttempt(inverted, 'inverted') !== null, byAttempt(inverted, 'inverted'));
check('كل محاولة لوحدها رخيصة (أقل من ١٥٠ مللي)', (function () {
  const t0 = Date.now();
  for (let a = 0; a < scan.attempts.length; a++) scan.decode(middle, a);
  const per = (Date.now() - t0) / scan.attempts.length;
  return per < 150;
})(), 'متوسط ' + (function () {
  const t0 = Date.now();
  for (let a = 0; a < scan.attempts.length; a++) scan.decode(middle, a);
  return ((Date.now() - t0) / scan.attempts.length).toFixed(1) + ' مللي/إطار';
})());

console.log(failures === 0 ? 'كل الفحوصات نجحت' : failures + ' فحص فشل');
process.exit(failures === 0 ? 0 : 1);
