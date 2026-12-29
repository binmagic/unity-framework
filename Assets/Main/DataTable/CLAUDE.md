# DataTable 运行库规则

本文件约束 `Assets/Main/DataTable/` 下运行库数据的使用与修改。JSON 只是离线中间产物，运行时读取的是 Lua 数据表。

## 真源与生成关系

- 唯一源表是 `Assets/Resources/DataTables/` 根目录及确有二级功能分组需求时创建的二级功能子目录中的 `*.xlsx`。
- 默认直接把 `.xlsx` 放在根目录；子目录只用于组织文件，不改变表身份。
- 源文件名主干、Sheet 名、表名、Lua 文件名主干和派生 JSON 名称必须跨不同子目录全局唯一；禁止通过不同子目录隔离同名表。
- JSON 与 Lua 均扁平输出，不保留源目录层级；运行时按表名读取，不依赖源表所在子目录。
- `Assets/Main/DataTable/Lua/LuaDatatable/*.lua` 是导出后同步到运行库的生成副本，禁止手工修改。
- 修改数据或表结构的正确顺序是：编辑源工作簿，使用项目根目录 `export_datatables.bat` 导出，再核对工具 Lua 与运行库副本。
- 如果只改运行库 Lua，下一次导出会覆盖改动，并且与源表不一致。
- 运行时读取入口是 [LocalController.lua](../LuaScripts/Common/LocalController.lua)，业务代码不要自行拼路径加载表。
- 完整契约见 [数据表通用规范](../../.claude/datatable-pipeline.md)。

## 命名契约

- `TableName == Sheet 名 == Lua 文件名主干`；这三个名称以及源 `.xlsx` 文件名主干和派生 JSON 名称，都必须在所有源表子目录间全局唯一。
- 源表所在子目录不参与表名和运行时寻址，禁止用不同子目录隔离同名表。
- 调用 `LocalController` 时使用与生成文件完全一致的名称，不猜测大小写转换结果。
- 业务字段名必须与源表第 4 行、Lua `index` 中的键一致。
- 表名或字段改名属于完整迁移，必须同步源表、生成物、运行库副本和所有调用方。

## 读取接口

常用入口如下：

```lua
LocalController:getValue(tableName, id, field, defaultValue)
LocalController:getIntValue(tableName, id, field, defaultValue)
LocalController:getStrValue(tableName, id, field, defaultValue)
LocalController:getLine(tableName, id)
LocalController:visitTable(tableName, callback)
LocalController:HasTableInMem(tableName)
LocalController:LoadTable(tableName)
LocalController:getTable(tableName)
LocalController:GetTableLength(tableName)
LocalController:get_array_s_data(tableName, id, field, separator)
LocalController:get_array_i_data(tableName, id, field, separator)
LocalController:get_array_f_data(tableName, id, field, separator)
```

全局辅助入口包括 `GetTableData`、`GetTableDataLine`、`GetTableNumber`、`GetTableString` 和对应的 `GetTable_array_*`。新增调用前先阅读 `LocalController.lua` 的当前实现，不根据函数名猜测边界行为。

## 加载与缓存

- `LoadTable` 通过 `pcall` 和 `require` 加载同名 Lua；失败时返回 `nil`。
- `getTable` 首次读取后缓存结果，后续读取复用缓存。
- 磁盘上的 Lua 变化不会自动刷新已经缓存的数据；需要明确的刷新、重启或重新加载流程。
- `HasTableInMem` 只反映当前缓存状态，不能据此断定磁盘上是否存在对应表。
- 不直接从业务代码拼接文件路径，以保持加载、缓存和错误处理一致。

## 取值语义

顶层接口：

- `getValue` 缺表或结果为空时返回 `defValue or es`；`es` 是空字符串。缺行先按原始键查找，再尝试 `tonumber(id)`；缺字段先按原始字段键查找，再尝试 `tostring(field)`。真实的 `false`、`0` 和非空字符串会保留。
- `getValue` 内部使用真值回退，`defValue = false` 不能可靠返回 `false`；需要区分真假时显式判断原始值。
- `getIntValue` 调用 `getValue`；空字符串返回 `defValue or 0`，否则返回 `tonumber(rValue) or defValue or 0`。
- `getStrValue` 调用 `getValue` 后执行 `tostring(rValue)`；真实的 `false` 会得到 `"false"`。
- `getLine` 先把 `id` 转成数字再读取，缺行返回 `nil`；缺表时内部继续访问表的 `data` 或 `index`，可能报错。调用前必须确保表、主键和字段与生成文件完全一致。

行访问器：

- `_getValue` 在字段和行都存在时保留原始值，包括 `false`、`0`、`""`；不存在且没有 `defValue` 时返回 `nil`；字段存在但原始值为 `nil` 时也返回 `nil`。
- `_getIntValue` 返回 `tonumber(val) or defValue or 0`。
- `_getStrValue` 只在 `val` 为真值时执行 `tostring(val)`；`false`、`nil` 回退到 `defValue or es`；`0` 得到 `"0"`，`""` 保持空字符串。

调用方必须明确设计缺表、缺行、缺字段和默认值，不要把字段缺失、空字符串、数值 `0` 与布尔 `false` 混为同一种业务含义。


## 只读与共享结构

- 表、数组、对象和行访问器均按只读数据处理。
- 不向返回值写入初始化为空的共享数组；空数组可能由多次调用共享。
- 不修改从 `getTable`、`getValue`、`getLine` 或数组接口取得的对象。
- 如果业务需要可变集合，先复制成业务自己的数据，再修改副本。

## 遍历与数组

- `visitTable` 使用 `pairs`，遍历顺序不稳定；需要稳定顺序时先收集主键再排序。
- `visitTable` 的回调复用同一个行访问器，不要把访问器保存到外部或跨回调复用。
- 回调返回真值会立即停止遍历。
- `GetTableLength` 返回表的数据条目数量，不代表键的顺序。
- `get_array_*` 默认以 `|` 分隔，并按表、主键、字段缓存结果。
- 同一字段首次解析使用的分隔符会决定后续缓存；不要在不同调用点混用分隔符。
- 只读数组接口返回的共享空表禁止写入。

## 复合字符串字段的解析

复合 `#string` 字段在运行库 Lua 中仍是**原始字符串**，分隔符不会在导出期被拆开。必须调用 [StringUtil.lua](../LuaScripts/Common/StringUtil.lua) 提供的方法解析后使用。

```lua
-- 运行时调用 StringUtil 中的方法，解析后使用
if goods.para1 ~= nil and goods.para1 ~= "" then
    local para1 = goods.para1
    local temp = string.split(para1, ';')
    if temp ~= nil and #temp > 1 then
        oneData.itemFlag = temp[1] .. temp[2]
    end
end
```

解析规则：

- **必须用 `StringUtil`**，禁止在业务代码里手写 `string.gsub`、`string.find` 切分或逐字符解析。
- **先判空再解析**：`string.split` 对 `nil` 会断言失败，空串返回空表。统一用 `if x ~= nil and x ~= "" then` 或 `string.IsNullOrEmpty(x)` 守卫。
- **判长度再取下标**：避免越界取到 `nil`。
- **分隔符显式写出**：不要依赖默认分隔符，`string2table_*` 默认内层是 `=` 而非 `,`。
- **注意参数顺序相反**：`string2table_*(str, 外层分隔符, 内层分隔符)`；`string2array2d_*(str, 内层分隔符, 外层分隔符)`。写错不报错但结果全错。
- **`string2array_s` 不传第二个参数**：传 `sep2` 会触发 `Logger.Error`，二维场景改用 `string2array2d_s`。
- **解析结果只读**：返回值可能被共享或缓存，业务需要修改时先复制。
- **一次解析、就近缓存**：同一字段在多处使用时解析一次并复用，不要在循环内重复解析。
- **字段引用走读取入口**：先用 `LocalController` / `GetTableData` 取出原始字符串，再交给 `StringUtil` 解析。

源表侧的分隔符层级规则（`|` 最外、`;` 中间、`,` 最内）和合法写法示例见 [数据表通用规范](../../.claude/datatable-pipeline.md) 第 3.6 节。

## 枚举字段

字段值是枚举编号时，代码侧必须有对应枚举定义，读取方用枚举常量比较，不写魔法数字。

```lua
BuildingUnlockConditionType =
{
    Always = 1,              -- 无条件（始终解锁）
    BuildingCompleted = 2,   -- 建筑完成（"2;建筑ID"）
    PlayerLevel = 3,         -- 玩家等级（"3;等级"）
    BuildingLevel = 4,       -- 建筑等级（"4;建筑ID,等级"）
    ItemPossession = 5,      -- 物品持有（"5;物品ID,数量"）
    Hero = 6,                -- 英雄条件（"6;英雄ID"）
    TechnologyCompleted = 7, -- 科技完成（"7;科技ID"）
}
```

- 不同枚举值允许有不同数量的参数，解析方必须按枚举值分支处理，不能假设参数个数固定。
- 解析后必须校验枚举值是否已定义，未知值要有明确兜底，不能静默当成"无条件"。
- 新增枚举值时同步更新枚举定义、源表第 3 行说明和所有分支代码。

## 修改与回归

- 新增或修改读取逻辑时，同步核对源表第 4 行、Lua `index`、调用方键名、默认值和空行分支。
- 修改数据后核对主键唯一性、行数、必填字段、数组或对象结构以及调用方受影响记录。
- 复合字符串字段修改后，核对分隔符层级、解析方法参数顺序和判空守卫是否同步更新。
- 枚举字段修改后，核对枚举定义、源表说明行和所有分支代码是否一致。
- 只有用户明确授权时才运行 Unity、Node、导出命令或测试；未授权时做静态检查并在交付中说明。
