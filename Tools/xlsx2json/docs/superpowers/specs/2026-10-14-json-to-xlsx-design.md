# json → xlsx 反向还原 设计

## 目标

把 `configs/*.json` 还原成 xlsx，还原出的表能直接用 `--export` 再导出，结果与原 json 一致。

## 命令与配置

- `node index.js --import`：还原 `config.xlsx.dest`（`./configs`）下全部 `*.json`。
- `node index.js --import <json文件...>`：只还原指定文件。
- `config.json` 新增 `xlsx.restore`，默认 `./restore`，目录不存在时自动创建。
- 新增 `import.bat`，写法同 `export.bat`。
- 不覆盖 `excel/` 下的原文件。原因：`node-xlsx` 写文件会丢失单元格样式（颜色、列宽）。

## 模块

- `lib/json-to-xlsx.js`：对外提供 `toXlsx(jsonFiles, templateFiles, dest)`，参数都是绝对路径（`templateFiles` 是数组，由 `index.js` 用 glob 展开），同步执行，返回写出的 xlsx 路径数组。
- `lib/serializer.js`：`serializeCell(value, type)`，把 JSON 值按列类型转成单元格值，是 `parser.js` 中 `parseRow` 的逆操作。
- `nameParse` 从 `xlsx-to-json.js` 导出复用，`parseRow` 从 `parser.js` 导出复用，不复制代码。

## 模板匹配

扫描 `config.xlsx.src` 匹配到的全部 xlsx，用 `parser.parseSettings` 读取每个 sheet 的表头。不以 `!` 开头、且 `nameParse(sheet名) === json文件名` 的 sheet 就是对应模板。匹配到多个时取第一个，并打印警告。

## 模板模式

- 原 sheet 的前 `config.xlsx.head` 行（标题、备注、描述、`列名#类型`）原样复制。
- 数据行处理：
  - 找到 `#id` 列，按 id 将 JSON 记录与原行对应。
  - id 在 JSON 中存在：先用 `parseRow` 解析原行；JSON 值与原解析值相同（`_.isEqual`）的单元格保留原样，不同的用 `serializeCell` 序列化后写入；JSON 记录里没有的列（含 `!` 列、类型无法识别的列）保留原值。因此 json 未改动时，输出的数据与原表完全一致。
  - 原行 id 为空：整行原样保留在原位置。
  - 原行 id 在 JSON 中不存在：删除该行。
  - JSON 中新增的 id：按 JSON 顺序追加到末尾，`#id` 列填记录的 id 字段（缺失时用 JSON 的 key），`!` 列和 JSON 里没有的列留空。
  - 原表中同一个 id 出现多次时（导出时后面的行覆盖前面的），JSON 值只写入最后一行，前面的行原样保留，并打印警告；该 id 在 JSON 中被删除时，所有重复行一起删除。
- 数组格式的 json（sheet 无 `#id` 列）：丢弃原数据行，按 JSON 顺序逐行写入。
- sheet 有 `#id` 列但 json 是数组（格式不一致）：打印错误，跳过该 json。
- JSON 记录中有、但表头里没有的字段：打印警告并忽略。
- 输出文件名用模板 xlsx 的文件名。同一个 xlsx 中还原的多个 sheet 写进同一个输出文件；本次没有还原的 sheet（`!` 开头的、无 json 的、未指定的）原样复制，输出文件是完整的工作簿。

## 推断模式（找不到模板）

- 第 1 行：sheet 名（取 json 文件名）。第 2 行留空。第 3 行：字段名。第 4 行：`字段名#类型`。
- 字段集合：所有记录字段的并集，按首次出现的顺序排列。
- 类型推断：
  - hash 格式时，第一个"每条记录的值都等于该记录 key（字符串）"的字段用 `id`。找不到时打印警告，按数组格式输出（不加 `#id`）。
  - 其他字段：值全为 null 时不声明类型（unknown）。否则按 `[]`、`{}`、`number`、`bool`、`string`、unknown 的顺序，跳过与非 null 值种类不符的候选（例如 `number` 要求全是数字），对该列每个值做 `serializeCell` → `parseRow` 往返验证，取第一个全部通过的。例如 number 列中有 null 时会选 unknown，因为只有 unknown 列的空单元格会导出成 null。
  - 没有候选能全部通过时，取通过数最多的（并列取靠前的），并打印警告。
- json 没有任何记录、或记录不是对象时：打印错误，跳过。
- `config.xlsx.head` / `desc` 非 4 / 3 时，按配置的行号放置表头行和描述行，其余行留空。
- 输出 `<json名>.xlsx`。sheet 名要保证 `nameParse(sheet名) === json名`（`nameParse` 会把名字转成小写再按 `_` 拼接），所以在大写字母前插入 `_`，例如 `ChapterConfig` → `Chapter_Config`；超过 Excel 的 31 字符限制时截断，此时打印警告。

## 错误处理

- json 读取或解析失败、顶层不是对象/数组、格式与模板不一致：打印错误，跳过该文件，继续处理其他文件。
- 写输出文件失败（例如文件正在 Excel 中打开）：打印错误，继续。

## 值序列化（serializeCell）

| 列类型 | JSON 值 | 单元格 |
|---|---|---|
| 任意 | null / undefined | 空 |
| id / id[] | 字符串 | 规范整数（如 `"12"`）转成数字，其余（如 `"007"`、`"!! 备注"`）保持字符串 |
| number / int / float / unknown | 原值 | 原值 |
| string | 字符串 | 原值；值以 `"` 开头时（导出时会被 eval 处理）用 `JSON.stringify` 包一层 |
| bool | true/false | 布尔单元格 |
| date | 字符串/日期 | ISO 字符串 |
| `[]` / `int[]` / `float[]` / `obj[]` | 数组 | `JSON.stringify`，如 `[1,2,3]`（以 `[` 开头时导出不再补括号，嵌套数组也安全） |
| `[][]` / `float[][]` / `string[][]` | 二维数组 | 去掉外层括号，如 `[1,2],[3,4]` |
| `string[]` | 数组 | `a,b`（`join(",")`） |
| `{}` | 对象 | `JSON.stringify` |
| 任意 | 序列化后仍是对象或数组 | `JSON.stringify`（单元格只能放标量） |

已知不能完全无损的情况：`[][]` 列的空数组会还原成 null；`{}` 列的 null 会还原成 `{}`；`string[]` 元素含逗号时会被拆开；导出时 `number` 列的空单元格会变成 0，`string` 列的空单元格会变成 `""`。还原后这些单元格写成 0 或空，再次导出结果仍然一致。

## 测试

新增 `test/roundtrip.js`（`node test/roundtrip.js`，不额外引入依赖）：

1. 用 `excel/` 下的原表在临时目录生成 json（不依赖被 gitignore 的 `configs/`），对每个 json 执行还原。
2. 用 `parser.parseSettings` + `parseWorkbook` 解析还原出的 xlsx。
3. 与原 json 做深比较，打印差异；同时检查 json 未改动时还原表的原始单元格与原表一致；有任何失败时退出码为 1。
4. 推断模式：模板列表传空数组再走一遍往返比较。
5. 编辑场景：删除一条、修改一条、新增一条后还原，检查导出结果与修改后的 json 一致，且 `!` 列原值保留。
6. `serializeCell` 各类型的单元测试写在同一个脚本里。

`package.json` 的 `test` 脚本改为 `node test/roundtrip.js`（原来指向的 `test/test.js` 不存在）。

## 不在范围内

- 主从表（`@`）的拆分还原。
- 保留单元格样式。
- 生成 lua / ts / cs / java。

## 补充：lua → xlsx（2026-10-15）

- `--import` 同时处理 `.lua`：默认读 `config.xlsx.dest1`（`./lua`），参数可传文件或目录；`import.bat` / `import.sh` 透传参数，相对路径按调用目录解析。
- `lib/lua-table.js`：只认表结构的解析器，不执行 lua。支持注释、`local` 变量（`et`）、字符串转义、长字符串、数字、`true/false/nil`、数组和键值表；兼容现有 `luaparser.js` 未转义的 `""...""` 字符串。
- `lib/lua-to-xlsx.js` 输出两份：
  - `restore/lua_new/<lua名>.xlsx`：`index` 按序号排序后与每行的值一一对应；序号空缺处插入 `!colN` 占位列；值等于 data key 的列为 `#id`；其他列在 lua 类型对应的候选类型中选能经 `parseRowPositional` 无损往返的；`-1`（数组）、`""`（字符串）还原为空单元格；嵌套表/键值表写成 `#{}` 对象字面量。
  - `restore/lua_template/<原xlsx名>.xlsx`：lua 文件名与原表 sheet 名一致（不区分大小写）时，复用 json 模板模式的 `mergeRows` 按 id 合并；值没变的单元格保留原样；lua 无数据时不输出。
- 测试：解析器单测、`excel/` 导出 lua 的往返（新表、模板）、序号空缺样例、模板增删改与空 lua。
