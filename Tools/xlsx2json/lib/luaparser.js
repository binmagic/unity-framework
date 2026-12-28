const config = require('../config.json');
const types = require('./types');
var _ = require('lodash');

const DataType = types.DataType;
const SheetType = types.SheetType;

function parseJsonObject(data) {
  var evil = eval;
  return evil("(" + data + ")");
}

// class StringBuffer {
//   constructor(str) {
//     this._str_ = [];
//     if (str) {
//       this.append(str);
//     }
//   }

//   toString() {
//     return this._str_.join("");
//   }

//   append(str) {
//     this._str_.push(str);
//   }
// }


/**
 * 解析workbook中所有sheet的设置
 * @param {*} workbook 
 */
function parseSettings(workbook) {

  /**
   * settings's schema
   * {
      type: SheetType.NORMAL,
      head: [{
          name: "json-key(column name)",
          type: "number/string/bool/data/id/[]/{}",
        }]
      ,
      slaves: [],
      master: {
        name: '',
        type: DataType.OBJECT
      },
    } 
   */

  let settings = {};

  workbook.forEach(sheet => {

    //叹号开头的sheet不输出
    if (sheet.name.startsWith('!')) {
      return;
    }

    let slave = sheet.name.indexOf('@') >= 0;
    let sheet_name = sheet.name;

    let sheet_setting = {
      type: SheetType.NORMAL,
      master: null,
      slaves: [],
      head: [],
	  desc:[],
    };

    if (slave) {
      sheet_setting.type = SheetType.SLAVE;
      let pair = sheet_name.split('@');
      sheet_name = pair[0].trim();
      sheet_setting.master = pair[1].trim();
      settings[sheet_setting.master].slaves.push(sheet_name);
    }

    let head_row = sheet.data[config.xlsx.head - 1];

    if (!head_row) {
      return;
    }

    //parsing head setting
    head_row.forEach(cell => {

      cell = cell.toString();

      let head_setting = {
        name: cell,
        type: DataType.UNKNOWN,
      };

      if (cell.indexOf('#') !== -1) {
        let pair = cell.split('#');
        let name = pair[0].trim();
        let type = pair[1].trim();

        head_setting.name = name;
        head_setting.type = type;

        if (!slave && type === DataType.ID) {
          sheet_setting.type = SheetType.MASTER;
        }
      }
      sheet_setting.head.push(head_setting);
    });

	
    let desc_row = sheet.data[config.xlsx.desc - 1];

    if (!desc_row) {
      return;
    }

    //parsing desc setting
    desc_row.forEach(cell => {
      cell = cell.toString();
      sheet_setting.desc.push(cell);
    });

    settings[sheet_name] = sheet_setting;
  });

  return settings;
}



/**
 * 解析一个表(sheet)
 *
 * @param sheet 表的原始数据
 * @param setting 表的设置
 * @return Array or Object
 */
function toLuaTypeString(type) {
  switch (type) {
    case DataType.NUMBER:
    case DataType.ID:
    case DataType.IDS:
      return 'number';
    case DataType.STRING:
      return 'string';
    case DataType.BOOL:
      return 'bool';
    case DataType.ARRAY:
      return 'array';
    case DataType.OBJECT:
      return 'table';
    default:
      return 'number';
  }
}

function parseSheet(sheet, setting) {
  let headIndex = config.xlsx.head;

  console.log('  * sheet:', sheet.name);

  let indexLines = '';
  setting.head.forEach((h, i) => {
    if (h.name.startsWith('!')) return;
    let typeStr = toLuaTypeString(h.type);
    indexLines += `["${h.name}"] = {${i + 1},"${typeStr}"},\n`;
  });

  let dataLines = '';
  for (let i_row = headIndex; i_row < sheet.data.length; i_row++) {
    let row = sheet.data[i_row];
    let { id, values } = parseRowPositional(row, i_row, setting.head);
    if (id !== null) {
      dataLines += `\t[${id}]={${values}},\n`;
    }
  }

  return `local et = {} \nlocal data_table = \n {\n ["index"] = {\n${indexLines}},\n["data"] = { \n${dataLines}},\n\n}\nreturn data_table`;
}

/**
 * 转成 lua 字符串字面量（转义 \ " 和控制字符）
 */
function luaString(value) {
  return '"' + String(value).replace(/[\\"\x00-\x1f]/g, ch => {
    switch (ch) {
      case '\\': return '\\\\';
      case '"': return '\\"';
      case '\n': return '\\n';
      case '\r': return '\\r';
      case '\t': return '\\t';
      default: return '\\' + ch.charCodeAt(0);
    }
  }) + '"';
}

/**
 * #string 列的值：以 " 开头时和导出 json 一样当作字符串字面量解析，去掉外层引号
 */
function stringValue(cell) {
  let str = cell.toString();
  if (str.startsWith('"')) {
    try {
      let value = parseJsonObject(str);
      if (typeof value === 'string') {
        return value;
      }
    } catch (err) {
      // 不是合法的字符串字面量，按原文输出
    }
  }
  return str;
}

/**
 * 解析一行 (positional format for index/data structure)
 * @param {*} row
 * @param {*} rowIndex
 * @param {*} head
 */
function parseRowPositional(row, rowIndex, head) {
  let id = null;
  let parts = [];
  for (let i = 0; i < head.length; i++) {
    let cell = row[i];
    let name = head[i].name;
    let type = head[i].type;
    if (name.startsWith('!')) continue;

    if (cell === null || cell === undefined) {
      // 空的 #[] / #{} 导成空表，避免运行时读取时对空值执行 # 或 ipairs 产生错误
      parts.push(type === DataType.STRING ? '""' : (type === DataType.NUMBER || type === DataType.INT || type === DataType.FLOAT) ? '0' : ((type === DataType.OBJECT || type === DataType.ARRAY) ? '{}' : '-1'));
      continue;
    }

    switch (type) {
      case DataType.ID:
      case DataType.IDS:
        id = cell;
        parts.push(Number(cell));
        break;
      case DataType.NUMBER:
        parts.push(isNumber(cell) ? Number(cell) : -1);
        break;
      case DataType.STRING:
        parts.push(luaString(stringValue(cell)));
        break;
      case DataType.BOOL:
        parts.push(toBoolean(cell));
        break;
      case DataType.ARRAY: {
        let s = cell.toString();
        if (!s.startsWith('[')) s = `[${s}]`;
        parts.push(s.replace('[', '{').replace(']', '}'));
        break;
      }
      case DataType.OBJECT:
        parts.push(luaTableLiteral(cell));
        break;
      case DataType.UNKNOWN:
        if (isNumber(cell)) parts.push(Number(cell));
        else parts.push(luaString(cell));
        break;
      default:
        parts.push(luaString(cell));
    }
  }
  return { id, values: parts.join(',') };
}

/**
 * #{} 列：把 JSON 对象文本转换为 Lua 表，数字键写成 [n]=
 */
function luaValueLiteral(value) {
  if (value === null || value === undefined) return '""';
  if (typeof value === 'number') return String(value);
  if (typeof value === 'boolean') return value ? 'true' : 'false';
  if (typeof value === 'string') return luaString(value);
  if (Array.isArray(value)) return '{' + value.map(luaValueLiteral).join(',') + '}';
  let parts = Object.keys(value).map(k => {
    let key = isNumber(k) ? '[' + Number(k) + ']' : '[' + luaString(k) + ']';
    return key + '=' + luaValueLiteral(value[k]);
  });
  return '{' + parts.join(',') + '}';
}

function luaTableLiteral(cell) {
  let str = cell.toString().trim();
  if (str === '') return '{}';
  try {
    return luaValueLiteral(parseJsonObject(str));
  } catch (err) {
    console.error('  #{} 列不是合法的对象字面量，按字符串输出:', str);
    return luaString(str);
  }
}

/**
 * convert value to boolean.
 */
function toBoolean(value) {
  return value.toString().toLowerCase() === 'true';
}

/**
 * is a number.
 */
function isNumber(value) {

  if (typeof value === 'number') {
    return true;
  }

  if (value) {
    return !isNaN(+value.toString());
  }

  return false;
}

/**
 * boolean type check.
 */
function isBoolean(value) {

  if (typeof (value) === "undefined") {
    return false;
  }

  if (typeof value === 'boolean') {
    return true;
  }

  let b = value.toString().trim().toLowerCase();

  return b === 'true' || b === 'false';
}

//fuck node-xlsx's bug
var basedate = new Date(1899, 11, 30, 0, 0, 0); // 2209161600000
// var dnthresh = basedate.getTime() + (new Date().getTimezoneOffset() - basedate.getTimezoneOffset()) * 60000;
var dnthresh = basedate.getTime() + (new Date().getTimezoneOffset() - basedate.getTimezoneOffset()) * 60000;
// function datenum(v, date1904) {
// 	var epoch = v.getTime();
// 	if(date1904) epoch -= 1462*24*60*60*1000;
// 	return (epoch - dnthresh) / (24 * 60 * 60 * 1000);
// }

function numdate(v) {
  var out = new Date();
  out.setTime(v * 24 * 60 * 60 * 1000 + dnthresh);
  return out;
}
//fuck over


module.exports = {

  parseSettings: parseSettings,

  parseRowPositional: parseRowPositional,

  toLuaTypeString: toLuaTypeString,

  parseWorkbook: function (workbook, settings) {

    // console.log('settings >>>>>', JSON.stringify(settings, null, 2));

    let parsed_workbook = {};

    workbook.forEach(sheet => {

      if (sheet.name.startsWith('!')) {
        return;
      }
      let sheet_name = sheet.name;

      let isSlave = sheet_name.indexOf('@') >= 0;

      if (isSlave) {
        sheet_name = sheet_name.split('@')[0].trim();
      }

      let sheet_setting = settings[sheet_name];

      if (!sheet_setting) {
        return;
      }

      let parsed_sheet = parseSheet(sheet, sheet_setting);

      parsed_workbook[sheet_name] = parsed_sheet;

    });

    for (let name in settings) {
      if (settings[name].type === SheetType.MASTER) {

        let master_sheet = parsed_workbook[name];

        settings[name].slaves.forEach(slave_name => {

          let slave_setting = settings[slave_name];
          let slave_sheet = parsed_workbook[slave_name];

          let key_cell = _.find(slave_setting.head, item => {
            return item.type === DataType.ID || item.type === DataType.IDS;
          });

          //slave 表中所有数据
          slave_sheet.forEach(row => {
            let id = row[key_cell.name];
            delete row[key_cell.name];
            if (key_cell.type === DataType.IDS) { //array
              master_sheet[id][slave_name] = master_sheet[id][slave_name] || [];
              master_sheet[id][slave_name].push(row);
            } else { //hash
              master_sheet[id][slave_name] = row;
            }
          });

          delete parsed_workbook[slave_name];
        });
      }
    }

    return parsed_workbook;
  }
};