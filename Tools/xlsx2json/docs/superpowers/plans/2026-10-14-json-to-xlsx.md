# json → xlsx 反向还原 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 新增 `node index.js --import`，把 `configs/*.json` 还原成 xlsx，还原出的表再走 `--export` 结果与原 json 一致。

**Architecture:** `lib/serializer.js` 负责单个值 → 单元格（`parser.parseRow` 的逆操作）；`lib/json-to-xlsx.js` 负责找模板、按 id 合并行（模板模式）或推断表头（推断模式），并写出 xlsx；`index.js` 增加 `--import` 命令。测试 `test/roundtrip.js` 用 `excel/` 原表做 xlsx → json → xlsx → json 往返比较。

**Tech Stack:** Node.js（v24 已验证）、node-xlsx 0.21、lodash、glob 7，不新增依赖。

## Global Constraints

- 不覆盖 `excel/` 下的原文件，输出到 `config.xlsx.restore`（默认 `./restore`）。
- 不新增 npm 依赖；测试用 `node test/roundtrip.js` 直接运行。
- 复用 `xlsx-to-json.js` 的 `nameParse` 和 `parser.js` 的 `parseRow`，不复制代码。
- 代码风格跟随现有 lib：CommonJS、2 空格缩进、`let`、中文注释。
- 主从表（`@`）、单元格样式、lua/ts/cs/java 不在范围内。
- 提交前需用户同意（当前在 master 分支）。

---

### Task 1: serializer + parseRow/nameParse 导出

**Files:**
- Create: `lib/serializer.js`
- Modify: `lib/parser.js`（module.exports 增加 `parseRow`）
- Modify: `lib/xlsx-to-json.js`（module.exports 增加 `nameParse`）
- Create: `test/roundtrip.js`（测试骨架 + serializeCell 测试）

**Interfaces:**
- Produces: `serializer.serializeCell(value, type) -> 标量 | null`；`parser.parseRow(row, rowIndex, head) -> Object | null`；`require('./xlsx-to-json').nameParse(name) -> String`

- [ ] Step 1: 写 `test/roundtrip.js` 骨架与 serializeCell 两个测试（逐值断言 + `parseRow(serializeCell(v))` 往返断言），运行 `node test/roundtrip.js`，预期失败（模块不存在）。
- [ ] Step 2: 实现 `lib/serializer.js`（类型对照见 spec「值序列化」表），导出 `parseRow`、`nameParse`。
- [ ] Step 3: 运行 `node test/roundtrip.js`，预期 serializeCell 两个测试 ok。

### Task 2: json-to-xlsx（模板模式 + 推断模式）

**Files:**
- Create: `lib/json-to-xlsx.js`
- Modify: `test/roundtrip.js`（增加往返、原始单元格、推断、编辑、格式不一致测试）

**Interfaces:**
- Consumes: Task 1 的三个函数
- Produces: `toXlsx(jsonFiles: String[], templateFiles: String[], dest: String) -> String[]`（写出的 xlsx 绝对路径）

- [ ] Step 1: 增加测试：
  - 模板模式往返：`excel/` 每个 xlsx 用 `parseSettings + parseWorkbook` 导出 json 到临时目录 → `toXlsx` → 再导出 → 与原 json 深比较。
  - json 未改动时，输出工作簿每个 sheet 的原始单元格与原表一致（忽略行尾空单元格）。
  - 推断模式：模板传 `[]` 再做一遍往返；另加混合类型的数组格式 json（嵌套数组、对象、null、`"` 开头字符串、数字样式字符串、布尔），检查 sheet 名为 `Mixed_Sample`。
  - 编辑场景：测试中构造带 `!beizhu` 列、分隔行、`!备注` sheet 的模板；删 id 2、改 id 1、增 id 4 后还原，检查导出结果、原始单元格（`!` 列保留、分隔行保留、新行追加）、sheet 顺序。
  - 格式不一致：hash 模板配数组 json，返回 `[]`。
- [ ] Step 2: 运行，预期失败（`json-to-xlsx` 不存在）。
- [ ] Step 3: 实现 `lib/json-to-xlsx.js`：`loadJson`、`loadTemplates`、`restoreFromTemplate`、`buildRow`、`inferSheet`、`inferType`（候选 `[]`/`{}`/`number`/`bool`/`string`/unknown，`serializeCell → parseRow` 往返验证）、`toSheetName`、`writeXlsx`、`toXlsx`。
- [ ] Step 4: 运行 `node test/roundtrip.js`，预期全部 ok、退出码 0。

### Task 3: CLI、配置、脚本、文档

**Files:**
- Modify: `index.js`（`--import` / `-i` 命令、`importJson`、help 示例）
- Modify: `config.json`（`xlsx.restore: "./restore"`）
- Create: `import.bat`
- Modify: `package.json`（`test` 改为 `node test/roundtrip.js`）
- Modify: `.gitignore`（加 `restore/`）
- Modify: `README.md`（新增「json 还原 xlsx」一节）

- [ ] Step 1: 实现上述修改。json 默认列表用 `glob.sync(config.xlsx.dest + '/*.json', { cwd: __dirname })`（glob 7 中反斜杠是转义符，不能用 `path.join`）；命令行参数用 `path.resolve(__dirname, item)`。
- [ ] Step 2: `node index.js --export` 生成 `configs/`，再 `node index.js --import`，检查 `restore/` 下生成的文件；`node index.js --import configs/ChapterConfig.json` 只生成一个文件；`node index.js -h` 显示新命令。
- [ ] Step 3: `npm test` 通过。清理 `restore/`。
