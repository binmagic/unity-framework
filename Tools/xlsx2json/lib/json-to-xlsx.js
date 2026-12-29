const xlsx = require('node-xlsx');
const fs = require('fs');
const path = require('path');
var _ = require('lodash');
const config = require('../config.json');
const types = require('./types');
const parser = require('./parser');
const serializer = require('./serializer');
const nameParse = require('./xlsx-to-json').nameParse;

const DataType = types.DataType;

// 推断模式的候选类型，按优先级排列
const CANDIDATES = [
  { type: DataType.ARRAY, match: v => Array.isArray(v) },
  { type: DataType.OBJECT, match: v => _.isPlainObject(v) },
  { type: DataType.NUMBER, match: v => typeof v === 'number' },
  { type: DataType.BOOL, match: v => typeof v === 'boolean' },
  { type: DataType.STRING, match: v => typeof v === 'string' },
  { type: DataType.UNKNOWN, match: () => true },
];

/**
 * 读取 json 文件
 * @return {name, data} 或 null(读取失败)
 */
function loadJson(file) {
  let data;
  try {
    data = JSON.parse(fs.readFileSync(file, 'utf8').replace(/^﻿/, ''));
  } catch (err) {
    console.error('读取 json 失败:', file, err.message);
    return null;
  }

  if (data === null || typeof data !== 'object') {
    console.error('json 顶层必须是对象或数组:', file);
    return null;
  }

  return { name: path.basename(file, '.json'), data: data };
}

/**
 * 读取模板 xlsx，建立 json名 -> sheet 的索引
 */
function loadTemplates(templateFiles) {
  let workbooks = {};
  let index = {};
  let byName = {}; // sheet名(小写) -> 模板

  templateFiles.forEach(file => {
    let workbook;
    let settings;
    try {
      workbook = xlsx.parse(file);
      settings = parser.parseSettings(workbook);
    } catch (err) {
      console.error('读取模板失败:', file, err.message || err);
      return;
    }

    workbooks[file] = workbook;

    workbook.forEach((sheet, i) => {
      if (sheet.name.startsWith('!') || sheet.name.indexOf('@') >= 0 || !settings[sheet.name]) {
        return;
      }

      // windows 下文件名不区分大小写，按小写匹配
      let json_name = nameParse(sheet.name).toLowerCase();
      if (index[json_name]) {
        console.warn(`${sheet.name} 匹配到多个模板，使用 ${path.basename(index[json_name].file)}`);
        return;
      }
      index[json_name] = { file: file, index: i, setting: settings[sheet.name] };
      byName[sheet.name.toLowerCase()] = index[json_name];
    });
  });

  return { workbooks: workbooks, index: index, byName: byName };
}

/**
 * 按表头把一条 json 记录写成一行
 * @param {Array} origin 原表中的行，新行传 []
 * @param {Object} record json 记录
 * @param {Array} head 表头设置
 * @param {Number} idCol id 列序号，没有为 -1
 * @param {String} key 记录在 json 中的 key
 */
function buildRow(origin, record, head, idCol, key) {
  let row = origin.slice();
  let parsed = origin.length > 0 ? parser.parseRow(origin, 0, head) : null;

  for (let i = 0; i < head.length; i++) {
    let name = head[i].name;
    if (name.startsWith('!')) {
      continue;
    }

    if (!(name in record)) {
      if (i === idCol && key != null && row[i] == null) {
        row[i] = serializer.serializeCell(key, DataType.ID);
      }
      continue;
    }

    let value = record[name];
    // 值没变的单元格保留原样
    if (parsed && _.isEqual(parsed[name], value)) {
      continue;
    }
    row[i] = serializer.serializeCell(value, head[i].type);
  }

  return row;
}

/**
 * 检查 json 记录里有、表头里没有的字段
 */
function warnUnknownFields(sheetName, records, head) {
  let names = new Set(head.map(h => h.name));
  let unknown = new Set();
  records.forEach(record => {
    Object.keys(record).forEach(k => {
      if (!names.has(k)) {
        unknown.add(k);
      }
    });
  });
  if (unknown.size > 0) {
    console.warn(`  ${sheetName}: 表头中没有这些字段，已忽略: ${[...unknown].join(', ')}`);
  }
}

/**
 * 模板模式：用 json 数据替换模板 sheet 的数据行
 * @return 新的 sheet 数据，格式不一致时返回 null
 */
function restoreFromTemplate(sheet, setting, json) {
  let head = setting.head;
  let headIndex = config.xlsx.head;
  let idCol = _.findIndex(head, h => h.type === DataType.ID && !h.name.startsWith('!'));
  let isHash = !Array.isArray(json);

  if ((idCol >= 0) !== isHash) {
    console.error(`  ${sheet.name}: json 格式与模板不一致(模板${idCol >= 0 ? '有' : '没有'} #id 列，json 是${isHash ? '对象' : '数组'})，跳过`);
    return null;
  }

  let records = isHash ? _.values(json) : json;
  if (records.some(r => !_.isPlainObject(r))) {
    console.error(`  ${sheet.name}: json 记录必须是对象，跳过`);
    return null;
  }
  warnUnknownFields(sheet.name, records, head);

  let result = sheet.data.slice(0, headIndex).map(row => (row || []).slice());

  if (!isHash) {
    return result.concat(json.map(record => buildRow([], record, head, -1, null)));
  }

  let pairs = Object.keys(json).map(key => [key, json[key]]);
  return mergeRows(sheet, setting, pairs, (origin, record, key) => buildRow(origin, record, head, idCol, key));
}

/**
 * 按 id 把记录合并进模板 sheet 的数据行
 * - id 为空的行原样保留
 * - 记录中没有的 id 删除整行
 * - id 重复时只更新最后一行(导出以最后一行为准)
 * - 新增的记录追加到末尾
 *
 * @param {Object} sheet 模板 sheet {name, data}
 * @param {Object} setting 模板 sheet 的设置
 * @param {Array} pairs 按顺序排列的 [id字符串, 记录]
 * @param {Function} build (原行或[], 记录, id) => 新行
 * @return 新的 sheet 数据
 */
function mergeRows(sheet, setting, pairs, build) {
  let headIndex = config.xlsx.head;
  let idCol = _.findIndex(setting.head, h => h.type === DataType.ID && !h.name.startsWith('!'));
  let records = new Map(pairs);

  let result = sheet.data.slice(0, headIndex).map(row => (row || []).slice());
  let dataRows = sheet.data.slice(headIndex).map(row => row || []);

  let idOf = row => {
    let cell = row[idCol];
    return cell == null || String(cell) === '' ? null : String(cell);
  };

  let lastRow = {};
  dataRows.forEach((row, i) => {
    let id = idOf(row);
    if (id === null) {
      return;
    }
    if (id in lastRow) {
      console.warn(`  ${sheet.name}: id ${id} 重复，只更新最后一行`);
    }
    lastRow[id] = i;
  });

  dataRows.forEach((row, i) => {
    let id = idOf(row);
    if (id === null) {
      result.push(row.slice());
    } else if (!records.has(id)) {
      // 记录中已删除
    } else if (lastRow[id] === i) {
      result.push(build(row, records.get(id), id));
    } else {
      result.push(row.slice());
    }
  });

  pairs.forEach(([key, record]) => {
    if (!(key in lastRow)) {
      result.push(build([], record, key));
    }
  });

  return result;
}

/**
 * 值经过 serializeCell -> parseRow 后是否不变
 */
function isRoundTrip(value, type) {
  let cell = serializer.serializeCell(value, type);
  let parsed = parser.parseRow([cell], 0, [{ name: 'f', type: type }]);
  return parsed !== null && _.isEqual(parsed.f, value);
}

/**
 * 推断一列的类型
 */
function inferType(values) {
  let nonNull = values.filter(v => v !== null);
  if (nonNull.length === 0) {
    return { type: DataType.UNKNOWN, lossless: true };
  }

  let best = null;
  for (let candidate of CANDIDATES) {
    if (!nonNull.every(candidate.match)) {
      continue;
    }
    let pass = values.filter(v => isRoundTrip(v, candidate.type)).length;
    if (pass === values.length) {
      return { type: candidate.type, lossless: true };
    }
    if (!best || pass > best.pass) {
      best = { type: candidate.type, pass: pass };
    }
  }
  return { type: best.type, lossless: false };
}

/**
 * json 名转 sheet 名，保证 nameParse(sheet名) === json名
 * ChapterConfig -> Chapter_Config
 */
function toSheetName(jsonName) {
  let name = jsonName.replace(/(?!^)([A-Z])/g, '_$1');
  if (nameParse(name) !== jsonName) {
    console.warn(`  ${jsonName}: 生成的 sheet 名 ${name} 再导出时文件名会变成 ${nameParse(name)}`);
  }
  if (name.length > 31) {
    console.warn(`  ${jsonName}: sheet 名超过 31 个字符，已截断`);
    name = name.substr(0, 31);
  }
  return name;
}

/**
 * 推断模式：没有模板时根据 json 数据生成表头和数据
 * @return {name, data} 或 null
 */
function inferSheet(jsonName, json) {
  let isHash = !Array.isArray(json);
  let keys = isHash ? Object.keys(json) : null;
  let records = isHash ? _.values(json) : json;

  if (records.length === 0 || records.some(r => !_.isPlainObject(r))) {
    console.error(`  ${jsonName}: json 没有记录或记录不是对象，跳过`);
    return null;
  }

  let fields = [];
  records.forEach(record => {
    Object.keys(record).forEach(k => {
      if (fields.indexOf(k) < 0) {
        fields.push(k);
      }
    });
  });

  let idField = null;
  if (isHash) {
    idField = _.find(fields, f => records.every((r, i) => r[f] === keys[i]));
    if (!idField) {
      console.warn(`  ${jsonName}: 找不到值与 key 一致的 id 字段，按数组格式输出`);
    }
  }

  let fieldTypes = fields.map(f => {
    if (f === idField) {
      return DataType.ID;
    }
    let values = records.map(r => (r[f] === undefined ? null : r[f]));
    let inferred = inferType(values);
    if (!inferred.lossless) {
      console.warn(`  ${jsonName}.${f}: 推断类型 ${inferred.type}，部分值无法无损还原`);
    }
    return inferred.type;
  });

  let headRow = fields.map((f, i) => (fieldTypes[i] === DataType.UNKNOWN ? f : `${f}#${fieldTypes[i]}`));
  let data = [];
  for (let i = 0; i < config.xlsx.head; i++) {
    data.push([]);
  }
  data[0] = [jsonName];
  data[config.xlsx.desc - 1] = fields.slice();
  data[config.xlsx.head - 1] = headRow;

  records.forEach(record => {
    data.push(fields.map((f, i) => serializer.serializeCell(record[f], fieldTypes[i])));
  });

  return { name: toSheetName(jsonName), data: data };
}

/**
 * 写出 xlsx
 */
function writeXlsx(file, sheets) {
  try {
    fs.writeFileSync(file, xlsx.build(sheets));
    console.log('restored xlsx  -->  ', path.basename(file));
    return true;
  } catch (err) {
    console.error('写入失败(文件是否在 Excel 中打开?):', file, err.message);
    return false;
  }
}

module.exports = {

  loadTemplates: loadTemplates,
  mergeRows: mergeRows,
  toSheetName: toSheetName,
  writeXlsx: writeXlsx,

  /**
   * 把 json 还原成 xlsx
   * @param {Array} jsonFiles json 文件的绝对路径
   * @param {Array} templateFiles 作为模板的 xlsx 文件绝对路径
   * @param {String} dest 输出目录
   * @return {Array} 写出的 xlsx 路径
   */
  toXlsx: function (jsonFiles, templateFiles, dest) {

    fs.mkdirSync(dest, { recursive: true });

    let templates = loadTemplates(templateFiles);
    let outputs = {}; // 输出路径 -> sheets

    jsonFiles.forEach(file => {
      let json = loadJson(file);
      if (!json) {
        return;
      }

      console.log('restoring json:', path.basename(file));

      let template = templates.index[json.name.toLowerCase()];

      if (template) {
        let out_file = path.resolve(dest, path.basename(template.file));
        if (!outputs[out_file]) {
          outputs[out_file] = templates.workbooks[template.file].map(sheet => ({ name: sheet.name, data: sheet.data }));
        }
        let sheet = outputs[out_file][template.index];
        let data = restoreFromTemplate(sheet, template.setting, json.data);
        if (data) {
          sheet.data = data;
          sheet.restored = true;
        }
      } else {
        console.log('  没有找到模板，按 json 推断表头');
        let sheet = inferSheet(json.name, json.data);
        if (sheet) {
          sheet.restored = true;
          outputs[path.resolve(dest, json.name + '.xlsx')] = [sheet];
        }
      }
    });

    let written = [];
    for (let file in outputs) {
      let sheets = outputs[file];
      if (!sheets.some(s => s.restored)) {
        continue;
      }
      if (writeXlsx(file, sheets.map(s => ({ name: s.name, data: s.data })))) {
        written.push(file);
      }
    }
    return written;
  }
};
