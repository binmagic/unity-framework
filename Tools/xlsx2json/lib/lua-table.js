/**
 * 只认表结构的 Lua 解析器，不执行任何 Lua 代码。
 * 支持: local x = <expr> / return x、表构造器、字符串、数字、true/false/nil、注释。
 *
 * 表解析为 LuaTable: { items: [位置值...], keyed: [[key, value]...] }，keyed 保持文件中的顺序。
 */

class LuaTable {
  constructor() {
    this.items = [];
    this.keyed = [];
  }
}

class Parser {
  constructor(text) {
    this.s = text;
    this.i = 0;
    this.vars = {};
    // 未转义的 "" 字符串出现次数（现有 lua 导出没有转义以 " 开头的字符串）
    this.lenient = 0;
  }

  error(msg) {
    let line = this.s.slice(0, this.i).split('\n').length;
    throw new Error(`lua 解析错误(第 ${line} 行): ${msg}`);
  }

  skip() {
    let s = this.s;
    for (;;) {
      while (this.i < s.length && /\s/.test(s[this.i])) {
        this.i++;
      }
      if (s.startsWith('--', this.i)) {
        this.i += 2;
        let level = this.longBracketLevel();
        if (level >= 0) {
          this.readLongString(level);
        } else {
          while (this.i < s.length && s[this.i] !== '\n') {
            this.i++;
          }
        }
        continue;
      }
      return;
    }
  }

  /**
   * 当前位置是 [[ 或 [==[ 时返回 = 的个数，否则返回 -1
   */
  longBracketLevel() {
    let m = /^\[(=*)\[/.exec(this.s.slice(this.i, this.i + 64));
    return m ? m[1].length : -1;
  }

  readLongString(level) {
    let open = '[' + '='.repeat(level) + '[';
    let close = ']' + '='.repeat(level) + ']';
    this.i += open.length;
    // 紧跟的第一个换行不算内容
    if (this.s[this.i] === '\r') this.i++;
    if (this.s[this.i] === '\n') this.i++;
    let end = this.s.indexOf(close, this.i);
    if (end < 0) {
      this.error('长字符串没有结束');
    }
    let str = this.s.slice(this.i, end);
    this.i = end + close.length;
    return str;
  }

  peek(ch) {
    this.skip();
    return this.s.startsWith(ch, this.i);
  }

  expect(ch) {
    if (!this.peek(ch)) {
      this.error(`应为 "${ch}"，实际为 "${this.s.substr(this.i, 20)}"`);
    }
    this.i += ch.length;
  }

  name() {
    this.skip();
    let m = /^[A-Za-z_][A-Za-z0-9_]*/.exec(this.s.slice(this.i, this.i + 256));
    if (!m) {
      return null;
    }
    this.i += m[0].length;
    return m[0];
  }

  string(quote) {
    let s = this.s;
    let out = '';
    this.i++;
    for (;;) {
      if (this.i >= s.length) {
        this.error('字符串没有结束');
      }
      let c = s[this.i];
      if (c === quote) {
        // 后面不是分隔符时当作字符串内容（兼容未转义的 "）
        let next = s[this.i + 1];
        if (quote === '"' && next !== undefined && !/[\s,;}\]=)]/.test(next)) {
          this.lenient++;
          out += c;
          this.i++;
          continue;
        }
        this.i++;
        return out;
      }
      if (c === '\\') {
        let e = s[this.i + 1];
        let map = { n: '\n', t: '\t', r: '\r', a: '\x07', b: '\b', f: '\f', v: '\v', '\\': '\\', '"': '"', "'": "'", '\n': '\n' };
        if (e in map) {
          out += map[e];
          this.i += 2;
        } else if (/\d/.test(e)) {
          let m = /^\d{1,3}/.exec(s.slice(this.i + 1, this.i + 4));
          out += String.fromCharCode(Number(m[0]));
          this.i += 1 + m[0].length;
        } else {
          out += e;
          this.i += 2;
        }
        continue;
      }
      out += c;
      this.i++;
    }
  }

  number() {
    let m = /^-?\s*(0[xX][0-9a-fA-F]+|(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?)/.exec(this.s.slice(this.i, this.i + 64));
    if (!m) {
      return undefined;
    }
    this.i += m[0].length;
    let text = m[0].replace(/\s/g, '');
    return Number(text);
  }

  value() {
    this.skip();
    let c = this.s[this.i];
    if (c === '{') {
      return this.table();
    }
    if (c === '"' || c === "'") {
      return this.string(c);
    }
    if (c === '[') {
      let level = this.longBracketLevel();
      if (level >= 0) {
        return this.readLongString(level);
      }
    }
    if (c === '-' || c === '.' || /\d/.test(c)) {
      let n = this.number();
      if (n !== undefined) {
        return n;
      }
    }
    let id = this.name();
    if (id === null) {
      this.error(`无法识别的值 "${this.s.substr(this.i, 20)}"`);
    }
    if (id === 'true') return true;
    if (id === 'false') return false;
    if (id === 'nil') return null;
    if (id in this.vars) {
      return this.vars[id];
    }
    this.error(`未定义的变量 ${id}`);
  }

  table() {
    let t = new LuaTable();
    this.expect('{');
    for (;;) {
      if (this.peek('}')) {
        this.i++;
        return t;
      }
      if (this.s[this.i] === '[' && this.longBracketLevel() < 0) {
        this.i++;
        let key = this.value();
        this.expect(']');
        this.expect('=');
        t.keyed.push([key, this.value()]);
      } else {
        let save = this.i;
        let id = this.name();
        if (id !== null && this.peek('=') && !this.s.startsWith('==', this.i)) {
          this.i++;
          t.keyed.push([id, this.value()]);
        } else {
          this.i = save;
          t.items.push(this.value());
        }
      }
      if (this.peek(',') || this.peek(';')) {
        this.i++;
      } else if (!this.peek('}')) {
        this.error(`表中应为 "," 或 "}"，实际为 "${this.s.substr(this.i, 20)}"`);
      }
    }
  }

  /**
   * 解析整个文件，返回 return 的值
   */
  chunk() {
    for (;;) {
      this.skip();
      if (this.i >= this.s.length) {
        this.error('没有 return 语句');
      }
      let word = this.name();
      if (word === 'local') {
        let name = this.name();
        this.expect('=');
        this.vars[name] = this.value();
      } else if (word === 'return') {
        return this.value();
      } else if (word !== null && this.peek('=')) {
        this.i++;
        this.vars[word] = this.value();
      } else {
        this.error(`无法识别的语句 "${this.s.substr(this.i, 20)}"`);
      }
    }
  }
}

/**
 * 解析 lua 文件内容
 * @return {{value: *, lenient: Number}}
 */
function parse(text) {
  let parser = new Parser(text.replace(/^﻿/, ''));
  let value = parser.chunk();
  return { value: value, lenient: parser.lenient };
}

/**
 * 解析单个 lua 表达式（用于比较导出结果）
 */
function parseValue(text) {
  let parser = new Parser(text);
  return parser.value();
}

/**
 * LuaTable 转成 js 值：只有位置元素的转数组，否则转对象
 */
function toJs(value) {
  if (!(value instanceof LuaTable)) {
    return value;
  }
  if (value.keyed.length === 0) {
    return value.items.map(toJs);
  }
  let obj = {};
  value.items.forEach((v, i) => {
    obj[i + 1] = toJs(v);
  });
  value.keyed.forEach(([k, v]) => {
    obj[k] = toJs(v);
  });
  return obj;
}

/**
 * 在 LuaTable 中按 key 取值
 */
function get(table, key) {
  if (!(table instanceof LuaTable)) {
    return undefined;
  }
  let found;
  table.keyed.forEach(([k, v]) => {
    if (k === key) {
      found = v;
    }
  });
  return found;
}

module.exports = {
  LuaTable: LuaTable,
  parse: parse,
  parseValue: parseValue,
  toJs: toJs,
  get: get
};
