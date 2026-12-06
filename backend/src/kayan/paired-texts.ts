/**
 * The words a paired till uses. Two lines, the problem then the fix, each
 * under 120 characters (decisions 1035, 1064, 1066). Every refusal the
 * owner's scenarios name is here verbatim; the ones the scenarios left open
 * are written in the same shape and reported to him as written-by-us.
 *
 * Nothing here is shown when the till is standalone: standalone Lite behaves
 * exactly as it always did (scenario 6).
 */
export const PairedText = {
  /** 1.2: a price or any item edit from the till while paired. */
  priceEdit:
    'المشكلة: أسعار الأصناف بتيجي من المروه، وتعديلها من اللايت مقفول.\n' +
    'طريقة التصحيح: عدّل السعر في المروه، وبعد التحديث هتلاقيه هنا.',
  /** 1.3: adding an item from the till while paired. */
  addItem:
    'المشكلة: إضافة الأصناف من اللايت مقفولة، والأصناف بتتضاف في المروه.\n' +
    'طريقة التصحيح: ضيف الصنف في المروه، وبعد التحديث هتلاقيه في القايمة.',
  /** 1.4: deleting or deactivating an item from the till while paired. */
  removeItem:
    'المشكلة: حذف الأصناف وإيقافها من المروه بس، واللايت بيقرأ منها.\n' +
    'طريقة التصحيح: وقّف الصنف من شاشة الأصناف في المروه.',
  /** 2.2: selling from a warehouse that is not the shop store. */
  otherWarehouse:
    'المشكلة: البيع من مخزن المحل بس، ومخزن الفرع للعرض مش للبيع.\n' +
    'طريقة التصحيح: اختار مخزن المحل في شاشة الكاشير، وبعدها كمّل البيع.',
  /** 2.2 (second half): changing a quantity in a warehouse that is not the shop store. */
  otherWarehouseEdit:
    'المشكلة: مخازن المروه للعرض في اللايت، وتعديل الكمية بيتم في المروه.\n' +
    'طريقة التصحيح: عدّل الكمية في المروه، أو حوّل لمخزن المحل الأول.',
  /** 3.4: a cashier approving a receipt. */
  receiptPermission:
    'المشكلة: اعتماد الاستلام محتاج صلاحية اعتماد الاستلامات، وحساب الكاشير مفيهوش.\n' +
    'طريقة التصحيح: اطلب من المسؤول يعتمد الاستلام، أو يديك الصلاحية.',
  /** 3.6: the same transfer received twice. */
  receiptTwice: (ref: string) =>
    `المشكلة: التحويل ${ref} اتستلم قبل كده، ومش هيتسجل مرتين.\n` +
    'طريقة التصحيح: راجع الاستلامات السابقة، ولو الرصيد ناقص كلّم المسؤول.',
  /** 3.7: the person who created the transfer approving it, with another manager on the system. */
  creatorApprove:
    'المشكلة: مش ممكن مستخدم يعتمد استلام أنشأه بنفسه وفيه مسؤول تاني.\n' +
    'طريقة التصحيح: اعتماد الاستلام من مسؤول تاني، أو سجّل اعتمادك لو مفيش مسؤول.',
  /** 3.3: a rejection with no reason. */
  rejectNeedsReason:
    'المشكلة: رفض الاستلام محتاج سبب مكتوب عشان يرجع للمروه.\n' +
    'طريقة التصحيح: اكتب سبب الرفض في الخانة، وبعدها اضغط رفض.',
  /** 5.7: the read itself failed. */
  refreshFailed:
    'المشكلة: اللايت مش قادر يقرأ من المروه، والنسخة المحلية هي اللي شغالة.\n' +
    'طريقة التصحيح: راجع الاتصال بالمروه، والتحديث هيرجع لوحده بعد ما يتصل.',
  /** 5.8: the customer copy is older than 409 row 165's 24 hours. A notice, not a lock. */
  stale24h:
    'المشكلة: بيانات العملاء قديمة، وعدّى 24 ساعة على آخر مزامنة.\n' +
    'طريقة التصحيح: وصّل اللايت بالمروه وزامن، وبعدها راجع رصيد العميل.',
  /** 5.6: the office does not recognise this device. */
  deviceNotPaired:
    'المشكلة: الجهاز مش مقترن بالمروه، والبيع مش ممكن قبل الاقتران.\n' +
    'طريقة التصحيح: اقترن الجهاز بكود الاقتران من المسؤول، وبعدها ابدأ البيع.',
  /** 3.8: the transfer was cancelled at the office before it was received here. */
  transferCancelled: (ref: string) =>
    `المشكلة: التحويل ${ref} اتلغى في المروه قبل الاعتماد، ومفيش حاجة تتعتمد.\n` +
    'طريقة التصحيح: راجع التحويل مع المروه، ولو البضاعة وصلت سجّل استلام جديد.',
  /** 4.1: the transfer did not reach the office. */
  transferFailed:
    'المشكلة: التحويل مش اتسجل في المروه، والرصيد هنا ما اتغيرش.\n' +
    'طريقة التصحيح: راجع الاتصال ورصيد المخزن، وبعدها جرّب التحويل تاني من شاشة المخازن.',
  /** 4.7: an open stock count on the warehouse the transfer leaves (409 row 56). */
  countOpen: (warehouse: string) =>
    `المشكلة: فيه جرد مفتوح على مخزن ${warehouse}، والتحويل مش ممكن قبل إغلاقه.\n` +
    'طريقة التصحيح: اقفل الجرد الأول، وبعدها اعمل التحويل.',
  /** 6.4: local items collide with the office catalogue, and the merge is not decided. */
  mergePending:
    'المشكلة: فيه أصناف محلية بنفس أكواد أصناف المروه، والدمج محتاج قرار المسؤول.\n' +
    'طريقة التصحيح: راجع الأصناف دي مع المسؤول قبل ما تبدأ البيع من نسخة المروه.',
  /** 409 row 42, verbatim: a quantity above the shop store's balance. */
  overStock: (item: string) =>
    `الكمية المطلوبة أكبر من الرصيد المتاح من ${item}، والبيع بالسالب مش ممكن. تقليل الكمية، أو مراجعة رصيد الصنف، أو استلام بضاعة الأول.`,
  /** 409 row 70, verbatim: a stopped item in an invoice. */
  stoppedItem: (item: string) =>
    `الصنف ${item} موقوف، ومش هينفع يتباع. حذف الصنف من الفاتورة، أو تفعيله من شاشة الأصناف لو مسموح.`,
  /** The alert the office raises when a line was sold at a price the office has since changed. */
  oldPriceNotice: (item: string, sold: string, now: string, diff: string) =>
    `الصنف ${item} اتباع بسعر ${sold} ج.م، والسعر في المروه بقى ${now} ج.م، والفرق ${diff} ج.م.`,
} as const;
