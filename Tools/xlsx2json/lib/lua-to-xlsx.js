const fs = require('fs');
const path = require('path');
var _ = require('lodash');
const config = require('../config.json');
const types = require('./types');
const lua = require('./lua-table');
const luaparser = require('./luaparser');
const jsonXlsx = require('./json-to-xlsx');

const DataType = types.DataType;
const LuaTable = lua.LuaTable;

/**
 * 读取 lua 数据表
 * @return {name, columns: [{name, pos, type}], rows: [[key, [值...]]]} 或 null
 */
function loadLua(file) {
  let result;
  try {
    result = lua.parse(fs.readFileSync(file, 'utf8'));
  } catch (err) {
    console.error('读取 lua 失败:', file, err.message);
    return null;
  }

  let index = lua.get(result.value, 'index');
  let data = lua.get(result.value, 'data');
  if (!(index instanceof LuaTable) || !(data instanceof LuaTable)) {
    console.error('lua 中没有 index / data 表，跳过:', file);
    return null;
  }

  let columns = [];
  for (let [name, def] of index.keyed) {
    if (!(def instanceof LuaTable) || typeof def.items[0] !== 'number') {
      console.error(`lua index 中 ${name} 格式错误，跳过:`, file);
      return null;
    }
    columns.push({ name: String(name), pos: def.items[0], type: String(def.items[1] || 'number') });
  }
  // data 中的值是按 index 序号顺序连续存放的
  columns.sort((a, b) => a.pos - b.pos);

  let rows = [];
  for (let [key, row] of data.keyed) {
    if (!(row instanceof LuaTable)) {
      console.error(`lua data 中 [${key}] 不是表，跳过:`, file);
      return null;
    }
    if (row.items.length !== columns.length) {
      console.warn(`  ${path.basename(file)}: [${key}] 有 ${row.items.length} 个值，index 有 ${columns.length} 列`);
    }
    rows.push([key, row.items]);
  }

  return { name: path.basename(file, '.lua'), columns: columns, rows: rows };
}

/**
 * 是否是只有位置元素、元素都是标量的 lua 表
 */
function isFlatArray(value) {
  return value instanceof LuaTable && value.keyed.length === 0 && value.items.every(v => !(v instanceof LuaTable));
}

/**
 * lua 值转成 js 对象字面量文本（导出 json 时会被 eval）
 */
function toJsLiteral(value) {
  if (value instanceof LuaTable) {
    if (value.keyed.length === 0) {
      return '[' + value.items.map(toJsLiteral).join(',') + ']';
    }
    let parts = value.items.map((v, i) => `${i + 1}:${toJsLiteral(v)}`);
    value.keyed.forEach(([k, v]) => parts.push(`${JSON.stringify(String(k))}:${toJsLiteral(v)}`));
    return '{' + parts.join(',') + '}';
  }
  return JSON.stringify(value);
}

/**
 * 把 lua 值按列类型写成单元格，是 luaparser.parseRowPositional 的逆操作
 */
function serializeLuaCell(value, type) {
  if (value === null || value === undefined) {
    return null;
  }

  if (value instanceof LuaTable) {
    // 空数组 / 空表用 [] 表示，导出 lua 为 {}
    if (value.items.length === 0 && value.keyed.length === 0) {
      return '[]';
    }
    if (isFlatArray(value)) {
      // 和原表写法一致: 1,2,3
      return value.items.map(v => JSON.stringify(v)).join(',');
    }
    return toJsLiteral(value);
  }

  switch (type) {
    case DataType.ARRAY:
      // -1 是导出 lua 时空单元格的占位
      return value === -1 ? null : value;
    case DataType.BOOL:
      return value === true;
    case DataType.STRING:
      if (value === '') {
        return null;
      }
      // 以 " 开头的字符串导出时会去掉外层引号，需要再包一层
      return String(value).startsWith('"') ? JSON.stringify(String(value)) : String(value);
    default:
      return value;
  }
}

/**
 * 单元格按列类型导出成 lua 后的值
 */
function exportLuaCell(cell, type) {
  let parsed = luaparser.parseRowPositional([cell], 0, [{ name: 'f', type: type }]);
  try {
    return lua.parseValue(String(parsed.values));
  } catch (err) {
    return undefined;
  }
}

/**
 * 值经过 serializeLuaCell -> 导出 lua 后是否不变
 */
function isLuaRoundTrip(value, type) {
  return _.isEqual(lua.toJs(exportLuaCell(serializeLuaCell(value, type), type)), lua.toJs(value));
}

/**
 * lua index 类型 -> 候选列类型
 */
function candidatesOf(luaType) {
  switch (luaType) {
    case 'string':
      return [DataType.STRING, DataType.UNKNOWN];
    case 'bool':
      return [DataType.BOOL];
    case 'array':
    case 'table':
      return [DataType.ARRAY, DataType.OBJECT];
    default:
      return [DataType.NUMBER, DataType.UNKNOWN];
  }
}

/**
 * 推断一列的类型
 */
function inferLuaType(name, luaType, values) {
  let tables = values.filter(v => v instanceof LuaTable);
  let nested = tables.filter(v => !isFlatArray(v));
  if (nested.length > 0) {
    // lua 导出不支持嵌套表/键值表，写成对象字面量，导出 json 时可用
    console.warn(`  ${name}: 含嵌套表或键值表，写成 #{} 对象字面量，现有 lua 导出无法还原这一列`);
    return DataType.OBJECT;
  }
  if (tables.length > 0) {
    return DataType.ARRAY;
  }

  let best = null;
  for (let type of candidatesOf(luaType)) {
    let pass = values.filter(v => isLuaRoundTrip(v, type)).length;
    if (pass === values.length) {
      return type;
    }
    if (!best || pass > best.pass) {
      best = { type: type, pass: pass };
    }
  }
  console.warn(`  ${name}: ${values.length - best.pass} 个值无法无损还原，使用 ${best.type}`);
  return best.type;
}

/**
 * 新表模式：根据 lua 的 index 生成表头
 */
function buildNewSheet(table) {
  let columns = table.columns;
  let rows = table.rows;

  // 值等于 data key 的列作为 id 列
  let idIndex = _.findIndex(columns, (c, i) => rows.length > 0 && rows.every(([key, values]) => values[i] === key));
  if (idIndex < 0) {
    idIndex = 0;
    if (rows.length > 0) {
      console.warn(`  ${table.name}: 找不到值与 key 一致的列，使用第一列 ${columns[0].name} 作为 id`);
    }
  }

  let head = [];
  let types = columns.map((c, i) => {
    if (i === idIndex) {
      return DataType.ID;
    }
    return inferLuaType(`${table.name}.${c.name}`, c.type, rows.map(([, values]) => values[i] === undefined ? null : values[i]));
  });

  // 在 index 序号空缺处插入 ! 占位列，保证再导出时序号不变
  let layout = []; // 每一列对应的 columns 下标，占位列为 -1
  columns.forEach((c, i) => {
    while (layout.length + 1 < c.pos) {
      layout.push(-1);
    }
    layout.push(i);
  });

  layout.forEach((ci, col) => {
    if (ci < 0) {
      head.push({ title: '', name: `!col${col + 1}` });
    } else {
      head.push({ title: columns[ci].name, name: columns[ci].name, type: types[ci] });
    }
  });

  let data = [];
  for (let i = 0; i < config.xlsx.head; i++) {
    data.push([]);
  }
  data[0] = [table.name];
  data[config.xlsx.desc - 1] = head.map(h => h.title);
  data[config.xlsx.head - 1] = head.map(h => (!h.type || h.type === DataType.UNKNOWN) ? h.name : `${h.name}#${h.type}`);

  rows.forEach(([, values]) => {
    data.push(layout.map(ci => (ci < 0 ? null : serializeLuaCell(values[ci], types[ci]))));
  });

  let name = table.name;
  if (name.length > 31) {
    console.warn(`  ${name}: sheet 名超过 31 个字符，已截断`);
    name = name.substr(0, 31);
  }
  return { name: name, data: data };
}

/**
 * 模板模式：按 id 把 lua 数据合并进原表
 * @return 新的 sheet 数据，无法合并时返回 null
 */
function restoreFromTemplate(sheet, setting, table) {
  let head = setting.head;

  if (!head.some(h => h.type === DataType.ID && !h.name.startsWith('!'))) {
    console.error(`  ${sheet.name}: 模板没有 #id 列，跳过`);
    return null;
  }
  if (table.rows.length === 0) {
    console.warn(`  ${sheet.name}: lua 中没有数据，跳过模板输出(否则会删除原表全部数据)`);
    return null;
  }

  let colOf = {}; // 列名 -> lua 值下标
  table.columns.forEach((c, i) => {
    colOf[c.name] = i;
  });

  let names = new Set(head.map(h => h.name));
  let unknown = table.columns.map(c => c.name).filter(n => !names.has(n));
  if (unknown.length > 0) {
    console.warn(`  ${sheet.name}: 原表中没有这些列，已忽略: ${unknown.join(', ')}`);
  }

  let build = (origin, values) => {
    let row = origin.slice();
    head.forEach((h, i) => {
      if (h.name.startsWith('!') || !(h.name in colOf)) {
        return;
      }
      let value = values[colOf[h.name]];
      if (value === undefined) {
        return;
      }
      // 值没变的单元格保留原样
      if (origin.length > 0 && _.isEqual(lua.toJs(exportLuaCell(origin[i], h.type)), lua.toJs(value))) {
        return;
      }
      row[i] = serializeLuaCell(value, h.type);
    });
    return row;
  };

  let pairs = table.rows.map(([key, values]) => [String(key), values]);
  return jsonXlsx.mergeRows(sheet, setting, pairs, build);
}

module.exports = {

  serializeLuaCell: serializeLuaCell,

  /**
   * 把 lua 数据表还原成 xlsx
   * @param {Array} luaFiles lua 文件的绝对路径
   * @param {Array} templateFiles 作为模板的 xlsx 文件绝对路径
   * @param {String} destNew 新表模式输出目录
   * @param {String} destTemplate 模板模式输出目录
   * @return {{created: Array, templated: Array}} 写出的 xlsx 路径
   */
  toXlsx: function (luaFiles, templateFiles, destNew, destTemplate) {

    let templates = jsonXlsx.loadTemplates(templateFiles);
    let created = [];
    let outputs = {}; // 模板输出路径 -> sheets

    luaFiles.forEach(file => {
      let table = loadLua(file);
      if (!table) {
        return;
      }

      console.log('restoring lua:', path.basename(file));

      fs.mkdirSync(destNew, { recursive: true });
      let out_file = path.resolve(destNew, table.name + '.xlsx');
      if (jsonXlsx.writeXlsx(out_file, [buildNewSheet(table)])) {
        created.push(out_file);
      }

      // lua 文件名就是原表的 sheet 名
      let template = templates.byName[table.name.toLowerCase()];
      if (!template) {
        return;
      }

      let template_file = path.resolve(destTemplate, path.basename(template.file));
      if (!outputs[template_file]) {
        outputs[template_file] = templates.workbooks[template.file].map(sheet => ({ name: sheet.name, data: sheet.data }));
      }
      let sheet = outputs[template_file][template.index];
      let data = restoreFromTemplate(sheet, template.setting, table);
      if (data) {
        sheet.data = data;
        sheet.restored = true;
      }
    });

    let templated = [];
    for (let file in outputs) {
      let sheets = outputs[file];
      if (!sheets.some(s => s.restored)) {
        continue;
      }
      fs.mkdirSync(destTemplate, { recursive: true });
      if (jsonXlsx.writeXlsx(file, sheets.map(s => ({ name: s.name, data: s.data })))) {
        templated.push(file);
      }
    }

    return { created: created, templated: templated };
  }
};
