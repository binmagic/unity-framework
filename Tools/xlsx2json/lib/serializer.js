const types = require('./types');

const DataType = types.DataType;

/**
 * 去掉 JSON 数组字符串的外层括号
 * [[1,2],[3,4]] -> [1,2],[3,4]
 */
function stripBrackets(str) {
  return str.substr(1, str.length - 2);
}

/**
 * 把 json 中的值按列类型转成单元格的值，是 parser.parseRow 的逆操作。
 * 返回 null 表示空单元格。
 *
 * @param {*} value json 中的值
 * @param {String} type 列类型 (types.DataType)
 */
function serializeCell(value, type) {

  if (value === null || value === undefined) {
    return null;
  }

  let cell;

  switch (type) {
    case DataType.ID:
    case DataType.IDS:
      // 导出时 id 会被转成字符串，规范整数写回数字和原表保持一致
      cell = /^-?(0|[1-9]\d{0,14})$/.test(String(value)) ? Number(value) : String(value);
      break;
    case DataType.STRING:
      cell = String(value);
      // 以 " 开头的字符串导出时会被 eval，需要再包一层
      if (cell.startsWith('"')) {
        cell = JSON.stringify(cell);
      }
      break;
    case DataType.BOOL:
      cell = value === true || String(value).toLowerCase() === 'true';
      break;
    case DataType.DATE:
      cell = value instanceof Date ? value.toISOString() : String(value);
      break;
    case DataType.ARRAY:
    case DataType.INT_ARRAY:
    case DataType.FLOAT_ARRAY:
    case DataType.OBJ_ARRAY:
      // 以 [ 开头时导出不会再补括号，嵌套数组也能还原
      cell = JSON.stringify(value);
      break;
    case DataType.ARRAY2:
    case DataType.FLOAT_ARRAY2:
    case DataType.STRING_ARRAY2:
      // 导出时总会在外层补一对括号
      cell = Array.isArray(value) ? stripBrackets(JSON.stringify(value)) : JSON.stringify(value);
      break;
    case DataType.STRING_ARRAY:
      cell = Array.isArray(value) ? value.join(',') : String(value);
      break;
    case DataType.OBJECT:
      cell = JSON.stringify(value);
      break;
    default:
      // number int float unknown
      cell = value;
      break;
  }

  // 单元格只能放标量
  if (cell !== null && typeof cell === 'object') {
    cell = JSON.stringify(cell);
  }

  return cell;
}

module.exports = {
  serializeCell: serializeCell
};
