// xlsx 读写与表结构校验。
// 旁门仙路源表格式：第 1 行表名、第 2 行空行、第 3 行字段名、第 4 行「字段#类型」、第 5 行起数据。
import XLSX from 'xlsx';

const TYPE_RE = /^([^#]+)#(id|string|number|\[\]|\{\})$/;
const NUMBER_RE = /^-?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$/;

function text(value) {
  return String(value ?? '');
}

function coerceCell(value, type, label) {
  if (value === null || value === undefined) return '';
  if (type === 'number' || type === 'id') {
    if (typeof value === 'number') {
      if (Number.isFinite(value)) return value;
      throw new Error(`${label} 的数值非法：${value}`);
    }
    const s = text(value).trim();
    if (s === '') return '';
    if (!NUMBER_RE.test(s)) throw new Error(`${label} 需要数字，实际是「${s}」`);
    const n = Number(s);
    if (!Number.isFinite(n)) throw new Error(`${label} 的数值非法：${s}`);
    return n;
  }
  if (type === '{}') {
    if (text(value).trim() === '') return '';
    let obj;
    try {
      obj = JSON.parse(text(value));
    } catch {
      throw new Error(`${label} 需要 JSON 对象，实际是「${text(value)}」`);
    }
    if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
      throw new Error(`${label} 需要 JSON 对象，实际是「${text(value)}」`);
    }
    return obj;
  }
  // string / [] 保留原始文本（[] 的逗号、竖线、范围写法由业务侧解析）
  return text(value);
}

function validateTypeCells(headers, typeCells, filePath) {
  if (typeCells.length !== headers.length) {
    throw new Error(`${filePath} 第 4 行类型数量（${typeCells.length}）与第 3 行字段数量（${headers.length}）不一致`);
  }
  return typeCells.map((cell, i) => {
    const m = TYPE_RE.exec(cell);
    if (!m) throw new Error(`${filePath} 第 4 行第 ${i + 1} 列类型格式非法：「${cell}」`);
    if (m[1] !== headers[i]) {
      throw new Error(`${filePath} 第 4 行第 ${i + 1} 列类型指向「${m[1]}」，但第 3 行字段名是「${headers[i]}」`);
    }
    return m[2];
  });
}

/** 读取 4 行表头的 xlsx 源表。 */
export function readXlsxTable(filePath, options = {}) {
  const wb = XLSX.readFile(filePath, { cellDates: false, raw: true });
  const sheetName = options.sheetName || wb.SheetNames[0];
  const ws = wb.Sheets[sheetName];
  if (!ws) throw new Error(`${filePath} 缺少工作表「${sheetName}」`);
  const aoa = XLSX.utils.sheet_to_json(ws, { header: 1, raw: true, defval: '', blankrows: true });
  if (aoa.length < 4) throw new Error(`${filePath} 少于 4 行表头`);
  const title = text(aoa[0]?.[0]).trim();
  if (!title) throw new Error(`${filePath} 第 1 行 A1 缺少表名`);
  const blankRow = (aoa[1] || []).some((v) => text(v).trim() !== '');
  if (blankRow) throw new Error(`${filePath} 第 2 行必须为空`);
  const headers = (aoa[2] || []).map((v) => text(v).trim());
  if (!headers.length || headers.some((h) => !h)) throw new Error(`${filePath} 第 3 行存在空字段名`);
  const types = validateTypeCells(headers, (aoa[3] || []).map((v) => text(v).trim()), filePath);

  const rows = [];
  for (let r = 4; r < aoa.length; r++) {
    const cells = aoa[r] || [];
    if (cells.every((v) => text(v).trim() === '')) continue;
    const extra = cells.slice(headers.length).filter((v) => text(v).trim() !== '');
    if (extra.length) throw new Error(`${filePath} 第 ${r + 1} 行字段数超过表头`);
    const row = { __line: r + 1 };
    headers.forEach((h, i) => {
      row[h] = coerceCell(cells[i], types[i], `${filePath} 第 ${r + 1} 行 ${h}`);
    });
    rows.push(row);
  }
  return { sheetName, title, headers, types, rows };
}
