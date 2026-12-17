// قراءة الباركود بالجافاسكريبت لوحدها، من غير أي اعتماد على BarcodeDetector بتاع المتصفح.
//
// المتصفح مش مضمون: BarcodeDetector مش موجود في كل النسخ، وممكن يكون موجود ومش بيفك الأنواع اللي
// عندنا. الملف ده بيشتغل بمكتبة ZXing (zxing.min.js، مضمّنة في نفس المجلد) على نفس إطار الفيديو،
// وبيرجّع نفس الشكل: نص الكود + نوعه، أو null لو مفيش قراءة في الإطار ده.
//
// الاستخدام من Dart: window.almarwaScan.available() و window.almarwaScan.decode(imageData)
//
// المكتبة: @zxing/library 0.21.3 (رخصة Apache-2.0)، مأخوذة من
// https://unpkg.com/@zxing/library@0.21.3/umd/index.min.js ومحفوظة في zxing.min.js جنب الملف ده،
// فمفيش أي اعتماد على إنترنت وقت التشغيل. الفحص: node app/tool/check_scan_js.js
(function (root) {
  'use strict';

  var ZX = null;
  var reader = null;

  // الأنواع اللي المحل بيحتاجها: علب (EAN/UPC)، ملصقات (Code128/Code39/ITF)، وQR لو حب.
  var FORMATS = ['EAN_13', 'EAN_8', 'UPC_A', 'UPC_E', 'CODE_128', 'CODE_39', 'ITF', 'CODABAR', 'QR_CODE'];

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
    reader = new Z.MultiFormatReader();
    reader.setHints(hints);
    return reader;
  }

  var api = {
    // هل المكتبة موجودة؟ لو لأ، مسار القراءة ده بيتقفل والبرنامج بيكمل بالـ native.
    available: function () {
      return !!lib();
    },

    // imageData: أي كائن فيه data (RGBA) و width و height — زي ImageData بتاع الكانفس.
    decode: function (imageData) {
      var Z = lib();
      if (!Z || !imageData || !imageData.data) return null;
      try {
        // ZXing هنا بياخد مصفوفة إضاءة (بكسل واحد لكل نقطة)، مش RGBA، فبنحوّل الأول.
        var rgba = imageData.data;
        var width = imageData.width;
        var height = imageData.height;
        var count = width * height;
        var lum = new Uint8ClampedArray(count);
        for (var i = 0, j = 0; i < count; i++, j += 4) {
          lum[i] = (rgba[j] * 299 + rgba[j + 1] * 587 + rgba[j + 2] * 114) / 1000;
        }
        var source = new Z.RGBLuminanceSource(lum, width, height);
        var bitmap = new Z.BinaryBitmap(new Z.HybridBinarizer(source));
        var result = ensureReader(Z).decode(bitmap);
        if (!result) return null;
        var text = result.getText();
        if (!text) return null;
        return { text: text, format: String(result.getBarcodeFormat()) };
      } catch (e) {
        // إطار من غير كود: ZXing بيرمي NotFoundException، وده طبيعي مش خطأ
        return null;
      }
    }
  };

  if (typeof module === 'object' && module.exports) module.exports = api;
  root.almarwaScan = api;
})(typeof window !== 'undefined' ? window : globalThis);
