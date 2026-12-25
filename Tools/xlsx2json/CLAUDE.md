# xlsx2json 工具规则

本文件约束 `Tools/xlsx2json/` 下的工具使用、导出和修改。规则面向通用数据表链路，不绑定任何具体业务模块或表集合。

## 规范优先级

1. 用户对当前任务的明确要求。
2. 当前工具源码与 `Tools/xlsx2json/config.json` 的实际行为。
3. [数据表通用规范](../../Assets/.claude/datatable-pipeline.md)。
4. 局部规则与工具说明，包括本文件与 [工具说明](README.md)。

相关规则：

- [源表目录规则](../../Assets/Resources/DataTables/CLAUDE.md)
- [运行库数据规则](../../Assets/Main/DataTable/CLAUDE.md)

## 工具职责与配置

`xlsx2json` 只负责把输入工作簿转换为 JSON 和 Lua，不承担业务语义，也不定义某一张表的结构。

开始修改或导出前先读取 `config.json` 和对应源码。当前配置约定为：

- `xlsx.head = 4`：第 4 行是字段定义行。
- `xlsx.desc = 3`：第 3 行是字段说明行。
- `xlsx.src = "./excel/**/[^~$]*.xlsx"`：递归匹配工具输入目录及子目录中的工作簿，并排除 `~$*.xlsx` 临时锁文件。
- `xlsx.dest = "./configs"`：JSON 输出目录。
- `xlsx.dest1 = "./lua"`：Lua 输出目录。
- `lua = true`：导出 Lua。

文档、注释或示例与源码、配置冲突时，以源码和配置的实际行为为准，不凭旧文档猜测。

## 标准导出流程

优先从项目根目录运行：

```bat
export_datatables.bat
```

标准流程是：

1. 检查 Node、源目录、工具目录和 `index.js` 可用；递归确认源目录至少存在一个 `.xlsx`。
2. 递归检查源目录与 `Tools/xlsx2json/excel/` 不存在 `~$*.xlsx` 锁文件。
3. 确保 `excel/` 与运行库 Lua 目录存在，但不清理历史内容。
4. 把 `Assets/Resources/DataTables/` 根目录及按需二级功能子目录中的 `.xlsx` 递归复制到 `Tools/xlsx2json/excel/`，保留相对目录结构，跳过 `~$*.xlsx`。
5. 在工具目录执行 `node index.js --export`。
6. 等待 Node 完全退出并检查退出码。
7. 仅在导出成功后，把 `Tools/xlsx2json/lua/*.lua` 复制到 `Assets/Main/DataTable/Lua/LuaDatatable/`。
8. 精确核对本次受影响源表对应的 JSON、工具 Lua、运行库 Lua 和读取代码；JSON 与 Lua 均扁平输出，不保留输入目录层级。

源表目录约定：默认直接把 `.xlsx` 放在 `Assets/Resources/DataTables/` 根目录；只有确有二级功能分组需求时，才创建相应的二级功能子目录。子目录只用于组织文件，不改变表身份；`.xlsx` 文件名主干、Sheet 名、表名、Lua 文件名主干和派生 JSON 名称必须跨不同子目录全局唯一，禁止用不同子目录隔离同名表。导出时 JSON 与 Lua 均扁平输出，不保留输入目录层级。

标准批处理不会清理 `Tools/xlsx2json/excel/`；无参数 `node index.js --export` 会按 `xlsx.src` 匹配 `excel/` 及子目录中的全部 `.xlsx`，包括历史残留。批处理还会把 `Tools/xlsx2json/lua/*.lua` 中匹配到的全部文件复制到运行库，包括历史 Lua。输出目录存在 `.lua` 不能单独证明本次导出成功。

直接执行 `node index.js --export` 只在任务明确要求、或标准入口不能满足需要且已理解影响范围时进行：

- 无参数会导出 `xlsx.src` 匹配到的全部输入，包括 `excel/` 及子目录中的历史残留。
- 传具体路径时只处理指定文件，例如 `node index.js --export ./excel/example_table.xlsx`。
- 命令必须在 `Tools/xlsx2json/` 下执行。
- 文件写入是异步的，必须等待 Node 进程完全退出后再检查结果。
- 单表或限定范围任务优先使用明确的单文件导出，或在取得授权后精确限定导出、复制与核对范围；禁止用自动清空目录规避历史残留。

## 禁止事项与安全边界

- 不调用 `Tools/xlsx2json/export.bat`、`export_noupdata.bat`、`import.bat` 或任何带 `pause` 的交互包装脚本；自动化流程不得依赖人工按键。
- 未经用户对具体目标的明确授权，不执行 `node index.js --import`。导入会生成或覆盖 xlsx，模板合并也可能改写行数据；不得把它当作只读检查。
- `--export` 不清理历史产物。无参数导出会匹配 `excel/` 及子目录中的全部工作簿，标准批处理又会把 `lua/*.lua` 中全部匹配文件复制到运行库，历史残留也包括在内。不能因为目录里已有同名旧文件就认定本次成功，也不能整目录清理、还原或覆盖无关产物；禁止用自动清空目录规避风险。
- 历史暂存输入或历史 Lua 需要处理时，必须取得对具体目标的明确授权并逐项核对，不得把已有输出当作本次成功证据。
- 不手工修改 `Tools/xlsx2json/configs/`、`Tools/xlsx2json/lua/`、`Tools/xlsx2json/restore/` 或运行库副本。
- 不修改 `excel/` 中的历史暂存文件来绕过源表编辑；源表只有 `Assets/Resources/DataTables/` 根目录及按需二级功能子目录中的 `.xlsx`。
- 不因输出为空、字段缺失或出现警告而继续复制成功态副本。
- 只有任务明确要求时才修改解析器、序列化器、`config.json` 或依赖；修改后评估 JSON 与 Lua 两条路径的兼容性。

## 精确核对

导出后至少确认：

- 进程退出码为 `0`。
- 目标 Sheet 未被静默跳过。
- 目标 JSON 按工具规则生成且可解析。
- 目标 Lua 存在，包含预期的 `index` 和 `data`。
- 工具 Lua 与运行库同名 Lua 内容一致。
- 第 4 行字段与 Lua `index` 的列位置、类型一一对应。
- 数据行数、主键集合、必填值和复杂字面量符合任务要求。
- 已区分本次产物与历史暂存输入、历史工具 Lua，没有把目录中已有文件当作成功证据。
- 没有新增 `~$*.xlsx`、临时文件、意外改名文件或额外表。

## 嵌套仓库边界

`Tools/xlsx2json` 可能是嵌套 Git 仓库。开始前查看其独立状态，只改动当前任务需要的文件。已有无关修改和未跟踪文件必须保留，不得清理、还原、暂存或提交，除非用户明确授权。

如果任务只要求静态修改且明确禁止运行程序，则只做静态检查，并在交付中说明未执行导出或测试。
