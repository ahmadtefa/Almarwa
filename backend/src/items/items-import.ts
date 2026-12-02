import { fail } from '../common/errors';

/** CSV in and out for the items list: Excel's "Save as CSV UTF-8", comma or semicolon, Arabic digits. */
export const HEADERS_AR = ['الاسم', 'الباركود', 'التصنيف', 'سعر البيع', 'التكلفة', 'الرصيد', 'حد الطلب', 'الوحدة', 'المكان'];

const AR_DIGITS = '٠١٢٣٤٥٦٧٨٩';
export const normalizeDigits = (v: string) => [...v].map(c => { const i = AR_DIGITS.indexOf(c); return i >= 0 ? `${i}` : c; }).join('');

/** Split a CSV body into rows, honouring quotes, BOM and either delimiter. */
export function parseCsv(text: string): string[][] {
  const body = text.replace(/^\uFEFF/, '');
  const firstLine = body.split(/\r?\n/).find(l => l.trim().length > 0) ?? '';
  const delim = (firstLine.match(/;/g)?.length ?? 0) > (firstLine.match(/,/g)?.length ?? 0) ? ';' : ',';
  const rows: string[][] = [];
  let row: string[] = [], cell = '', quoted = false;
  for (let i = 0; i < body.length; i++) {
    const c = body[i];
    if (quoted) {
      if (c === '"' && body[i + 1] === '"') { cell += '"'; i++; }
      else if (c === '"') quoted = false;
      else cell += c;
    } else if (c === '"') quoted = true;
    else if (c === delim) { row.push(cell); cell = ''; }
    else if (c === '\n') { row.push(cell); rows.push(row); row = []; cell = ''; }
    else if (c !== '\r') cell += c;
  }
  if (cell.length || row.length) { row.push(cell); rows.push(row); }
  return rows.filter(r => r.some(x => x.trim().length > 0));
}

export const toCsv = (rows: (string | number | null | undefined)[][]) =>
  '\uFEFF' + rows.map(r => r.map(v => {
    const t = `${v ?? ''}`;
    return /[",;\n]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
  }).join(',')).join('\r\n') + '\r\n';

/** Money as piasters: "25.50", "25,50", "٢٥٫٥٠", "1,250". Null when it is not a number. */
export function parseMoneyCell(v: string): number | null {
  let t = normalizeDigits(`${v ?? ''}`).trim().replace(/٫/g, '.').replace(/[,\s]/g, '');
  if (!t) return null;
  t = t.replace(/(\.\d{2})\d+$/, '$1'); // keep two decimals
  if (!/^\d+(\.\d{1,2})?$/.test(t)) return null;
  const [whole, frac = ''] = t.split('.');
  return Number(whole) * 100 + Number(frac.padEnd(2, '0'));
}

export function parseQtyCell(v: string): number | null {
  const t = normalizeDigits(`${v ?? ''}`).trim().replace(/[,\s]/g, '');
  if (!t) return null;
  return /^\d+$/.test(t) ? Number(t) : null;
}

export interface ImportRow {
  row: number; // the line in the file, for the message
  name: string;
  barcode: string | null;
  category: string | null;
  pricePiasters: number | null;
  costPiasters: number | null;
  stock: number | null;
  minStock: number;
  unitType: 'PIECE' | 'WEIGHT';
  shelf: string | null;
  error?: string; // Arabic, with what to fix
}

/** Column positions from the header row when the file has one; otherwise the documented order. */
export function mapColumns(header: string[] | undefined): Record<string, number> {
  const names: Record<string, string[]> = {
    name: ['الاسم', 'اسم الصنف', 'name', 'item'],
    barcode: ['الباركود', 'باركود', 'barcode'],
    category: ['التصنيف', 'الفئة', 'التصنيف/الفئة', 'category'],
    price: ['سعر البيع', 'السعر', 'price'],
    cost: ['التكلفة', 'سعر التكلفة', 'cost'],
    stock: ['الرصيد', 'الكمية', 'الرصيد الافتتاحي', 'stock', 'qty'],
    minStock: ['حد الطلب', 'حد الطلب (تنبيه نقص)', 'min', 'minstock'],
    unit: ['الوحدة', 'unit'],
    shelf: ['المكان', 'الرف', 'shelf'],
  };
  const found: Record<string, number> = {};
  if (header) {
    header.forEach((h, i) => {
      const clean = `${h ?? ''}`.trim().toLowerCase();
      for (const [key, aliases] of Object.entries(names)) {
        if (found[key] === undefined && aliases.some(a => a.toLowerCase() === clean)) found[key] = i;
      }
    });
  }
  return { name: found.name ?? 0, barcode: found.barcode ?? 1, category: found.category ?? 2, price: found.price ?? 3,
    cost: found.cost ?? 4, stock: found.stock ?? 5, minStock: found.minStock ?? 6, unit: found.unit ?? 7, shelf: found.shelf ?? 8 };
}

const looksLikeHeader = (r: string[]) => `${r[0] ?? ''}`.trim() === HEADERS_AR[0] || `${r[0] ?? ''}`.trim().toLowerCase() === 'name';

/** Turn file rows into import rows, each one either usable or carrying the Arabic reason it is not. */
export function readImportRows(rows: string[][]): ImportRow[] {
  if (!rows.length) fail('الملف فاضي.', 'افتح الملف في إكسل وتأكد إن فيه أصناف، وبعدين احفظه CSV UTF-8.');
  const start = looksLikeHeader(rows[0]) ? 1 : 0;
  const col = mapColumns(start === 1 ? rows[0] : undefined);
  const out: ImportRow[] = [];
  const seenBarcode = new Map<string, number>(), seenName = new Map<string, number>();
  for (let i = start; i < rows.length; i++) {
    const r = rows[i], line = i + 1;
    const cell = (k: string) => `${r[col[k]] ?? ''}`.trim();
    const name = cell('name');
    const unitRaw = cell('unit');
    const isWeight = /كيلو|كجم|kg|kilo/i.test(unitRaw);
    const row: ImportRow = {
      row: line, name, barcode: cell('barcode') || null, category: cell('category') || null,
      pricePiasters: parseMoneyCell(cell('price')), costPiasters: cell('cost') === '' ? null : parseMoneyCell(cell('cost')),
      stock: cell('stock') === '' ? null : parseQtyCell(cell('stock')), minStock: parseQtyCell(cell('minStock')) ?? 0,
      unitType: isWeight ? 'WEIGHT' : 'PIECE', shelf: cell('shelf') || null,
    };
    if (!name) row.error = `السطر ${line}: الاسم فاضي. اكتب اسم الصنف.`;
    else if (row.pricePiasters === null) row.error = `السطر ${line}: سعر البيع مش رقم. اكتب رقم زي 25.50.`;
    else if (row.costPiasters === null && cell('cost') !== '') row.error = `السطر ${line}: التكلفة مش رقم. اكتب رقم زي 20 أو 20.50.`;
    else if (row.stock === null && cell('stock') !== '') row.error = `السطر ${line}: الرصيد مش عدد صحيح. اكتب عدد زي 12 أو سيب الخانة فاضية.`;
    else if (row.barcode && seenBarcode.has(row.barcode)) row.error = `السطر ${line}: الباركود ${row.barcode} مكرر في الملف (السطر ${seenBarcode.get(row.barcode)}). خلي باركود كل صنف مختلف.`;
    else if (seenName.has(name)) row.error = `السطر ${line}: «${name}» مكرر في الملف (السطر ${seenName.get(name)}). اجمعهم في سطر واحد.`;
    if (row.barcode) seenBarcode.set(row.barcode, seenBarcode.get(row.barcode) ?? line);
    seenName.set(name, seenName.get(name) ?? line);
    out.push(row);
  }
  if (out.length > 5000) fail('الملف فيه أكتر من 5000 صنف.', 'قسّمه على ملفين.');
  return out;
}
