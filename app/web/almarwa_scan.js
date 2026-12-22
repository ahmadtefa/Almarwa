// قراءة الباركود بالجافاسكريبت لوحدها، من غير أي اعتماد على BarcodeDetector بتاع المتصفح.
//
// المتصفح مش مضمون: BarcodeDetector مش موجود في كل النسخ، وممكن يكون موجود ومش بيفك الأنواع اللي
// عندنا. الملف ده بيشتغل بمكتبة ZXing (zxing.min.js، مضمّنة في نفس المجلد) على نفس إطار الفيديو،
// وبيرجّع نفس الشكل: نص الكود + نوعه، أو null لو مفيش قراءة في الإطار ده.
//
// الاستخدام من Dart: window.almarwaScan.available() و window.almarwaScan.decode(imageData, attempt)
//
// المكتبة: @zxing/library 0.21.3 (رخصة Apache-2.0)، مأخوذة من
// https://unpkg.com/@zxing/library@0.21.3/umd/index.min.js ومحفوظة في zxing.min.js جنب الملف ده،
// فمفيش أي اعتماد على إنترنت وقت التشغيل. الفحص: node app/tool/check_scan_js.js
//
// ليه بنحاول حتة واحدة في كل إطار: قارئ الباركود الخطي في ZXing بيعيّن خطوط قليلة في نص الصورة،
// فالكود اللي فوق أو تحت أو مايل ما بيتقراش لو الإطار اتقدم زي ما هو. بدل ما نجرّب كل الحتات في
// كل إطار (وده كان بيخلي الإطار ياخد ٧٠-١٢٠ مللي ثانية)، كل إطار بيجرّب حتة واحدة بالتناوب:
// النص، فوق، وسط، تحت، مدوّر ٩٠°، معكوس. الدورة كلها بتخلص في أقل من ثانية ونص على ٤ إطارات في
// الثانية، وكل إطار لوحده رخيص.
(function (root) {
  'use strict';

  var ZX = null;
  var reader = null;

  // الأنواع اللي المحل بيحتاجها: علب (EAN/UPC)، ملصقات (Code128/Code39/ITF)، وQR لو حب.
  var FORMATS = ['EAN_13', 'EAN_8', 'UPC_A', 'UPC_E', 'CODE_128', 'CODE_39', 'ITF', 'CODABAR', 'QR_CODE', 'CODE_93', 'DATA_MATRIX', 'PDF_417'];

  /** أسماء المحاولات بالترتيب اللي بيتلف عليه كل إطار. */
  var ATTEMPTS = ['full', 'top', 'middle', 'bottom', 'rotated', 'inverted'];

  function lib() {
    if (ZX) return ZX;
    if (typeof root.ZXing !== 'undefined') ZX = root.ZXing;
    return ZX;
  }

  function ensureReader(Z) {
    if (reader) return reader;
    var hints = new Map();
    var formats = [];
    for (var i = 0; i < FORMATS.length; i++) {
      var f = Z.BarcodeFormat[FORMATS[i]];
      if (f !== undefined) formats.push(f);
    }
    hints.set(Z.DecodeHintType.POSSIBLE_FORMATS, formats);
    hints.set(Z.DecodeHintType.TRY_HARDER, true);
    // بعض الملصقات مطبوعة أبيض على أسود (أو صورة الكاميرا مقلوبة): ZXing بيقراها بالعلم ده.
    if (Z.DecodeHintType.ALSO_INVERTED !== undefined) hints.set(Z.DecodeHintType.ALSO_INVERTED, true);
    reader = new Z.MultiFormatReader();
    reader.setHints(hints);
    return reader;
  }

  /** إضاءة كل نقطة من RGBA: قناة واحدة لكل بكسل، أسرع بكتير من تمرير RGBA للمكتبة. */
  function luminanceOf(rgba, width, height) {
    var count = width * height;
    var lum = new Uint8ClampedArray(count);
    for (var i = 0, j = 0; i < count; i++, j += 4) {
      lum[i] = (rgba[j] * 299 + rgba[j + 1] * 587 + rgba[j + 2] * 114) / 1000;
    }
    return lum;
  }

  /** شريحة أفقية من مصفوفة الإضاءة: من صف start لصف start+rows. */
  function band(lum, width, start, rows) {
    var out = new Uint8ClampedArray(width * rows);
    out.set(lum.subarray(start * width, (start + rows) * width));
    return out;
  }

  /** الصورة مدوّرة ٩٠°: الكود اللي ماسك الموبايل بالطول بيبان أفقي بعد الدوران. */
  function rotate90(lum, width, height) {
    var out = new Uint8ClampedArray(width * height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        out[x * height + (height - 1 - y)] = lum[y * width + x];
      }
    }
    return out;
  }

  function tryDecode(Z, lum, width, height, region) {
    try {
      var source = new Z.RGBLuminanceSource(lum, width, height);
      var bitmap = new Z.BinaryBitmap(new Z.HybridBinarizer(source));
      var result = ensureReader(Z).decode(bitmap);
      if (!result) return null;
      var text = result.getText();
      if (!text) return null;
      return { text: text, format: String(result.getBarcodeFormat()), region: region };
    } catch (e) {
      // إطار من غير كود: ZXing بيرمي NotFoundException، وده طبيعي مش خطأ
      return null;
    }
  }

  var api = {
    // هل المكتبة موجودة؟ لو لأ، مسار القراءة ده بيتقفل والبرنامج بيكمل بالـ native.
    available: function () {
      return !!lib();
    },

    /** أسماء المحاولات، عشان اللي بيستدعي يعرف يلف عليها. */
    attempts: ATTEMPTS.slice(),

    // imageData: أي كائن فيه data (RGBA) و width و height — زي ImageData بتاع الكانفس.
    // attempt: رقم المحاولة (بيتلف كل إطار). بيرجّع { text, format, region } أو null.
    decode: function (imageData, attempt) {
      var Z = lib();
      if (!Z || !imageData || !imageData.data) return null;
      var width = imageData.width | 0;
      var height = imageData.height | 0;
      if (width <= 0 || height <= 0) return null;
      var region = ATTEMPTS[Math.abs(attempt | 0) % ATTEMPTS.length] || 'full';
      var rgba = imageData.data;
      var lum = luminanceOf(rgba, width, height);
      if (region === 'full') return tryDecode(Z, lum, width, height, 'full');
      if (region === 'rotated') return tryDecode(Z, rotate90(lum, width, height), height, width, 'rotated');
      if (region === 'inverted') {
        for (var i = 0; i < lum.length; i++) lum[i] = 255 - lum[i];
        return tryDecode(Z, lum, width, height, 'inverted');
      }
      // فوق/وسط/تحت: شريحة بتلت الارتفاع
      var rows = Math.max(24, Math.round(height / 3));
      var start = region === 'top' ? 0 : region === 'bottom' ? height - rows : Math.round((height - rows) / 2);
      return tryDecode(Z, band(lum, width, start, rows), width, rows, region);
    }
  };

  if (typeof module === 'object' && module.exports) module.exports = api;
  root.almarwaScan = api;
})(typeof window !== 'undefined' ? window : globalThis);
