/**
 * json -> xlsx 还原的测试
 * 运行: node test/roundtrip.js
 */
const assert = require('assert');
const parser = require('../lib/parser');
const serializer = require('../lib/serializer');

const tests = [];

function test(name, fn) {
  tests.push({ name: name, fn: fn });
}

/************************** serializeCell **************************/

test('serializeCell: 各类型输出', () => {
  const s = serializer.serializeCell;
  assert.strictEqual(s(null, 'number'), null);
  assert.strictEqual(s(undefined, 'string'), null);
  assert.strictEqual(s('12', 'id'), 12);
  assert.strictEqual(s('007', 'id'), '007');
  assert.strictEqual(s('!! 备注', 'id'), '!! 备注');
  assert.strictEqual(s(5, 'number'), 5);
  assert.strictEqual(s('abc', 'string'), 'abc');
  assert.strictEqual(s('"x"', 'string'), '"\\"x\\""');
  assert.strictEqual(s(true, 'bool'), true);
  assert.strictEqual(s([1, 2, 3], '[]'), '[1,2,3]');
  assert.strictEqual(s([[1, 2], [3, 4]], '[][]'), '[1,2],[3,4]');
  assert.strictEqual(s(['a', 'b'], 'string[]'), 'a,b');
  assert.strictEqual(s({ a: 1 }, '{}'), '{"a":1}');
  assert.strictEqual(s({ a: 1 }, 'unknown'), '{"a":1}');
});

test('serializeCell: 经 parseRow 往返不变', () => {
  const cases = [
    ['12', 'id'], ['007', 'id'], ['!! 备注', 'id'],
    [5, 'number'], [1.5, 'float'], [3, 'int'],
    ['abc', 'string'], ['"quoted', 'string'], ['', 'string'], ['420112', 'string'],
    [true, 'bool'], [false, 'bool'],
    [[1, 2, 3], '[]'], [[], '[]'], [[[1], [2, 3]], '[]'], [[{ a: 1 }], 'obj[]'], [[1.5], 'float[]'],
    [[[1, 2], [3, 4]], '[][]'], [[[1.5]], 'float[][]'], [[['a', 'b']], 'string[][]'],
    [['a', 'b'], 'string[]'], [[], 'string[]'],
    [{ a: 1, b: [2] }, '{}'],
    [7, 'unknown'], ['text', 'unknown'], [true, 'unknown'], [null, 'unknown'], [null, '[]'],
  ];
  cases.forEach(([value, type]) => {
    let cell = serializer.serializeCell(value, type);
    let parsed = parser.parseRow([cell], 0, [{ name: 'f', type: type }]);
    assert.deepStrictEqual(parsed.f, value, `${type} ${JSON.stringify(value)}`);
  });
});

/************************** json -> xlsx **************************/

const fs = require('fs');
const os = require('os');
const path = require('path');
const xlsx = require('node-xlsx');
const jsonToXlsx = require('../lib/json-to-xlsx');
const nameParse = require('../lib/xlsx-to-json').nameParse;

const EXCEL_DIR = path.join(__dirname, '..', 'excel');
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), 'xlsx2json-test-'));

/**
 * 与 --export 相同的解析：xlsx -> { json名: json数据 }
 */
function exportXlsx(file) {
  let workbook = xlsx.parse(file);
  let settings = parser.parseSettings(workbook);
  let parsed = parser.parseWorkbook(workbook, settings);
  let result = {};
  for (let name in parsed) {
    // 和写文件一样经过一次 JSON 序列化
    result[nameParse(name)] = JSON.parse(JSON.stringify(parsed[name]));
  }
  return result;
}

/**
 * 写 json 文件，返回路径列表
 */
function writeJsons(dir, jsons) {
  fs.mkdirSync(dir, { recursive: true });
  return Object.keys(jsons).map(name => {
    let file = path.join(dir, name + '.json');
    fs.writeFileSync(file, JSON.stringify(jsons[name]));
    return file;
  });
}

/**
 * 去掉行尾空单元格和末尾空行，便于比较原始单元格
 */
function normalize(data) {
  let rows = data.map(row => {
    row = JSON.parse(JSON.stringify(row || []));
    while (row.length > 0 && (row[row.length - 1] === null || row[row.length - 1] === '')) {
      row.pop();
    }
    return row;
  });
  while (rows.length > 0 && rows[rows.length - 1].length === 0) {
    rows.pop();
  }
  return rows;
}

function excelFiles() {
  return fs.readdirSync(EXCEL_DIR)
    .filter(f => f.endsWith('.xlsx') && !f.startsWith('~$'))
    .map(f => path.join(EXCEL_DIR, f));
}

/**
 * 导出 -> 还原 -> 再导出，与原 json 比较
 */
function roundTrip(dir, templates) {
  let files = excelFiles();
  let expected = {};
  files.forEach(f => Object.assign(expected, exportXlsx(f)));
  assert.ok(Object.keys(expected).length > 0, '没有可测试的表');

  let jsonFiles = writeJsons(path.join(dir, 'json'), expected);
  let written = jsonToXlsx.toXlsx(jsonFiles, templates ? files : [], path.join(dir, 'out'));

  let actual = {};
  written.forEach(f => Object.assign(actual, exportXlsx(f)));
  for (let name in expected) {
    assert.ok(name in actual, `${name} 没有还原出来`);
    assert.deepStrictEqual(actual[name], expected[name], `${name} 往返后不一致`);
  }
  return written;
}

test('模板模式: 导出 -> 还原 -> 导出 结果一致', () => {
  roundTrip(path.join(TMP, 'template'), true);
});

test('模板模式: json 未改动时原始单元格与原表一致', () => {
  let written = roundTrip(path.join(TMP, 'raw'), true);
  written.forEach(file => {
    let origin = xlsx.parse(path.join(EXCEL_DIR, path.basename(file)));
    let restored = xlsx.parse(file);
    assert.deepStrictEqual(restored.map(s => s.name), origin.map(s => s.name), path.basename(file));
    origin.forEach((sheet, i) => {
      assert.deepStrictEqual(normalize(restored[i].data), normalize(sheet.data), `${path.basename(file)} ${sheet.name}`);
    });
  });
});

test('推断模式: 不用模板也能往返一致', () => {
  roundTrip(path.join(TMP, 'infer'), false);
});

test('推断模式: 混合类型数组 json', () => {
  let dir = path.join(TMP, 'mixed');
  let json = [
    { n: 1, s: 'a', q: '"quoted', d: '123', b: true, arr: [[1], [2, 3]], obj: { a: [1] }, opt: 5, list: [{ x: 1 }] },
    { n: 2.5, s: '', q: 'plain', d: 'TRUE', b: false, arr: [], obj: { b: 'x' }, opt: null, list: [] },
  ];
  let files = writeJsons(path.join(dir, 'json'), { MixedSample: json });
  let written = jsonToXlsx.toXlsx(files, [], path.join(dir, 'out'));
  assert.strictEqual(written.length, 1);
  assert.strictEqual(xlsx.parse(written[0])[0].name, 'Mixed_Sample');
  assert.deepStrictEqual(exportXlsx(written[0]).MixedSample, json);
});

test('模板模式: 删除、修改、新增记录', () => {
  let dir = path.join(TMP, 'edit');
  fs.mkdirSync(dir, { recursive: true });
  let template = path.join(dir, 'edit.xlsx');
  fs.writeFileSync(template, xlsx.build([
    { name: 'Edit_Sample', data: [
      ['标题'], ['备注'], ['id', '备注', '名字', '数量', '列表'],
      ['id#id', '!beizhu', 'name#string', 'count#number', 'list#[]'],
      [1, '注释1', 'a', 10, '1,2'],
      [null, '分隔行'],
      [2, '注释2', 'b', 20, '3'],
      [3, '注释3', 'c', 30, '4,5'],
    ] },
    { name: '!备注', data: [['说明文字']] },
  ]));

  let json = exportXlsx(template).EditSample;
  delete json['2'];
  json['1'].name = 'a2';
  json['4'] = { id: '4', name: 'd', count: 40, list: [6] };

  let files = writeJsons(path.join(dir, 'json'), { EditSample: json });
  let written = jsonToXlsx.toXlsx(files, [template], path.join(dir, 'out'));
  assert.strictEqual(written.length, 1);

  assert.deepStrictEqual(exportXlsx(written[0]).EditSample, json);

  let restored = xlsx.parse(written[0]);
  assert.deepStrictEqual(restored.map(s => s.name), ['Edit_Sample', '!备注']);
  assert.deepStrictEqual(normalize(restored[1].data), [['说明文字']]);
  assert.deepStrictEqual(normalize(restored[0].data).slice(4), [
    [1, '注释1', 'a2', 10, '1,2'],
    [null, '分隔行'],
    [3, '注释3', 'c', 30, '4,5'],
    [4, null, 'd', 40, '[6]'],
  ]);
});

test('模板模式: json 文件名大小写不同也能匹配模板', () => {
  let dir = path.join(TMP, 'case');
  let template = excelFiles()[0];
  let jsons = exportXlsx(template);
  let name = Object.keys(jsons)[0];
  let files = writeJsons(path.join(dir, 'json'), { [name.toUpperCase()]: jsons[name] });
  let written = jsonToXlsx.toXlsx(files, [template], path.join(dir, 'out'));
  assert.deepStrictEqual(written.map(f => path.basename(f)), [path.basename(template)]);
});

test('模板模式: json 格式与模板不一致时跳过', () => {
  let dir = path.join(TMP, 'mismatch');
  let template = excelFiles()[0];
  let name = Object.keys(exportXlsx(template))[0];
  let files = writeJsons(path.join(dir, 'json'), { [name]: [{ id: '1' }] });
  let written = jsonToXlsx.toXlsx(files, [template], path.join(dir, 'out'));
  assert.deepStrictEqual(written, []);
});

/************************** lua -> xlsx **************************/

test('lua 导出: 字符串转义，" 开头的字符串与 json 导出一致去掉外层引号', () => {
  let head = [
    { name: 'a', type: 'string' }, { name: 'b', type: 'string' },
    { name: 'c', type: 'unknown' }, { name: 'd', type: 'string' }, { name: 'e', type: 'string' },
  ];
  let special = 'x\\y"z\nw\t';
  let row = ['"101001,2|1020013,1"', special, 'q"r', '"bad', 'plain'];
  let values = luaparser.parseRowPositional(row, 0, head).values;
  let parsed = luaTable.parse('return {' + values + '}');
  assert.strictEqual(parsed.lenient, 0, values);
  assert.deepStrictEqual(luaTable.toJs(parsed.value), ['101001,2|1020013,1', special, 'q"r', '"bad', 'plain']);

  // #string 列与 json 导出结果一致
  // ("bad 不是合法的字符串字面量，json 导出会报错，不参与比较)
  let json = parser.parseRow(row.slice(0, 3), 0, head.slice(0, 3));
  assert.deepStrictEqual([json.a, json.b], ['101001,2|1020013,1', special]);
});

test('lua 导出: excel 原表导出的 lua 都是合法 lua', () => {
  excelFiles().forEach(file => {
    let luas = exportLua(file);
    for (let name in luas) {
      let parsed = luaTable.parse(luas[name]);
      assert.strictEqual(parsed.lenient, 0, `${name} 有未转义的字符串`);
    }
  });
});

const luaTable = require('../lib/lua-table');
const luaparser = require('../lib/luaparser');
const luaToXlsx = require('../lib/lua-to-xlsx');

/**
 * 与 --export 相同的 lua 导出：xlsx -> { sheet名: lua文本 }
 */
function exportLua(file) {
  let workbook = xlsx.parse(file);
  let settings = luaparser.parseSettings(workbook);
  return luaparser.parseWorkbook(workbook, settings);
}

/**
 * lua 文本 -> { index: [[列名, 序号, 类型]], data: [[key, 值数组]] }
 */
function luaData(text) {
  let value = luaTable.parse(text).value;
  return {
    index: luaTable.get(value, 'index').keyed.map(([k, v]) => [k, v.items[0], v.items[1]]),
    data: luaTable.get(value, 'data').keyed.map(([k, v]) => [k, luaTable.toJs(v)]),
  };
}

function writeLuas(dir, luas) {
  fs.mkdirSync(dir, { recursive: true });
  return Object.keys(luas).map(name => {
    let file = path.join(dir, name + '.lua');
    fs.writeFileSync(file, luas[name]);
    return file;
  });
}

/**
 * excel 原表导出的 lua
 */
function excelLuas() {
  let result = {};
  excelFiles().forEach(file => Object.assign(result, exportLua(file)));
  return result;
}

test('lua 解析: 注释、et、键值表、负数、转义、长字符串', () => {
  let text = [
    '--[[ 头部',
    '  注释 ]]',
    'local et = {} -- 空表',
    'local data_table = {',
    '  ["index"] = { ["id"] = {1,"number"}, ["name"] = {2,"string"} },',
    '  ["data"] = {',
    '    [1]={1,"a\\"b\\\\c",-0.5,et,{[50006]=300,[50007]=0.1},{1,2},true,nil,[[long',
    'text]]},',
    '  },',
    '}',
    'return data_table',
  ].join('\n');
  let value = luaTable.parse(text).value;
  let row = luaTable.get(luaTable.get(value, 'data'), 1);
  assert.deepStrictEqual(luaTable.toJs(row), [1, 'a"b\\c', -0.5, [], { 50006: 300, 50007: 0.1 }, [1, 2], true, null, 'long\ntext']);
  assert.deepStrictEqual(luaTable.get(value, 'index').keyed.map(([k]) => k), ['id', 'name']);
});

test('lua 解析: 兼容现有导出未转义的 " 字符串', () => {
  let result = luaTable.parse('return {""101001,2|1020013,1"",""}');
  assert.deepStrictEqual(luaTable.toJs(result.value), ['"101001,2|1020013,1"', '']);
  assert.strictEqual(result.lenient > 0, true);
});

test('lua 新表模式: 导出 lua -> 还原 -> 导出 lua 结果一致', () => {
  let dir = path.join(TMP, 'lua-new');
  let luas = excelLuas();
  assert.ok(Object.keys(luas).length > 0, '没有可测试的 lua');

  let files = writeLuas(path.join(dir, 'lua'), luas);
  let result = luaToXlsx.toXlsx(files, [], path.join(dir, 'new'), path.join(dir, 'template'));
  assert.strictEqual(result.created.length, files.length);
  assert.deepStrictEqual(result.templated, []);

  let actual = {};
  result.created.forEach(f => Object.assign(actual, exportLua(f)));
  for (let name in luas) {
    assert.ok(name in actual, `${name} 没有还原出来`);
    assert.deepStrictEqual(luaData(actual[name]), luaData(luas[name]), `${name} 往返后不一致`);
  }
});

test('lua 模板模式: 原始单元格与原表一致', () => {
  let dir = path.join(TMP, 'lua-template');
  let luas = excelLuas();
  let files = writeLuas(path.join(dir, 'lua'), luas);
  let result = luaToXlsx.toXlsx(files, excelFiles(), path.join(dir, 'new'), path.join(dir, 'template'));
  assert.ok(result.templated.length > 0);

  result.templated.forEach(file => {
    let origin = xlsx.parse(path.join(EXCEL_DIR, path.basename(file)));
    let restored = xlsx.parse(file);
    assert.deepStrictEqual(restored.map(s => s.name), origin.map(s => s.name));
    origin.forEach((sheet, i) => {
      // 只比较本次还原的 sheet 和原样复制的 sheet，非法 lua 跳过的 sheet 也是原样复制
      assert.deepStrictEqual(normalize(restored[i].data), normalize(sheet.data), `${path.basename(file)} ${sheet.name}`);
    });
  });
});

test('lua 新表模式: 序号空缺、空值占位、id 不在第一列', () => {
  let dir = path.join(TMP, 'lua-sample');
  let text = [
    'local et = {} ',
    'local data_table = {',
    '["index"] = {',
    '["key"] = {1,"number"},',
    '["id"] = {3,"number"},',
    '["name"] = {4,"string"},',
    '["list"] = {5,"array"},',
    '["mixed"] = {6,"number"},',
    '},',
    '["data"] = {',
    '\t[7]={0,7,"",{1,2},5},',
    '\t[8]={1,8,"b",-1,"x"},',
    '},',
    '}',
    'return data_table',
  ].join('\n');
  let files = writeLuas(path.join(dir, 'lua'), { Sample_Config: text });
  let result = luaToXlsx.toXlsx(files, [], path.join(dir, 'new'), path.join(dir, 'template'));
  assert.strictEqual(result.created.length, 1);

  let sheet = xlsx.parse(result.created[0])[0];
  assert.strictEqual(sheet.name, 'Sample_Config');
  assert.deepStrictEqual(sheet.data[3], ['key#number', '!col2', 'id#id', 'name#string', 'list#[]', 'mixed']);
  assert.deepStrictEqual(normalize(sheet.data).slice(4), [
    [0, null, 7, null, '1,2', 5],
    [1, null, 8, 'b', null, 'x'],
  ]);

  let exported = exportLua(result.created[0]).Sample_Config;
  assert.deepStrictEqual(luaData(exported), luaData(text));
});

test('lua 模板模式: 删除、修改、新增，空 lua 不覆盖原表', () => {
  let dir = path.join(TMP, 'lua-edit');
  fs.mkdirSync(dir, { recursive: true });
  let template = path.join(dir, 'edit.xlsx');
  fs.writeFileSync(template, xlsx.build([
    { name: 'Edit_Config', data: [
      ['标题'], ['备注'], ['id', '备注', '名字', '数量', '列表'],
      ['id#id', '!beizhu', 'name#string', 'count#number', 'list#[]'],
      [1, '注释1', 'a', 10, '1,2'],
      [null, '分隔行'],
      [2, '注释2', 'b', 20, '3'],
    ] },
    { name: 'Empty_Config', data: [
      ['标题'], ['备注'], ['id'], ['id#id'],
      [1],
    ] },
  ]));

  let lua = exportLua(template).Edit_Config
    .replace('[2]={2,"b",20,{3}},', '[3]={3,"c",30,{4,5}},')
    .replace('"a"', '"a2"');
  let empty = 'return {["index"]={["id"]={1,"number"}},["data"]={}}';
  let files = writeLuas(path.join(dir, 'lua'), { Edit_Config: lua, Empty_Config: empty });
  let result = luaToXlsx.toXlsx(files, [template], path.join(dir, 'new'), path.join(dir, 'template'));
  assert.strictEqual(result.templated.length, 1);

  let restored = xlsx.parse(result.templated[0]);
  assert.deepStrictEqual(normalize(restored[0].data).slice(4), [
    [1, '注释1', 'a2', 10, '1,2'],
    [null, '分隔行'],
    [3, null, 'c', 30, '4,5'],
  ]);
  assert.deepStrictEqual(normalize(restored[1].data).slice(4), [[1]]);
  assert.deepStrictEqual(luaData(exportLua(result.templated[0]).Edit_Config), luaData(lua));
});

/************************** run **************************/

const log = console.log;
const warn = console.warn;
const error = console.error;
let failed = 0;

tests.forEach(t => {
  // 屏蔽被测代码的日志输出
  console.log = console.warn = console.error = () => {};
  try {
    t.fn();
    console.log = log;
    log('ok   -', t.name);
  } catch (err) {
    console.log = log;
    failed++;
    log('FAIL -', t.name);
    log('      ', err.stack || err);
  } finally {
    console.log = log;
    console.warn = warn;
    console.error = error;
  }
});

fs.rmSync(TMP, { recursive: true, force: true });

log(`\n${tests.length - failed}/${tests.length} passed`);
process.exitCode = failed > 0 ? 1 : 0;
