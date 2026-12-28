# UI/
> L2 | 父级: ../../../CLAUDE.md

UI 窗口层。Config/ 下两张路由表登记窗口；业务窗口落在 UI/ 下对应目录。UIWindowNames 登记窗口名常量，UIConfig 把窗口名映射到 Config 类路径，二者配对供 UIManager:OpenWindow 使用。

## 注册规则
- UIWindowNames.lua：格式 `Name = "Name",`（key 与 value 同名），新增窗口先在此登记
- UIConfig.lua：格式 `[UIWindowNames.XXX] = "UI.路径.Config",`，据此定位窗口 Config 类
- Config 路径前缀仅允许 `UI.`，Demo 窗口统一用 `UI.Demo.` 前缀，禁止自创命名空间
- 窗口 Lua 放 UI/ 下，不可新建顶层目录
- 识图工具生成的窗口放 UI/Generated/，路由前缀 UI.Generated.，登记行写在两张表的「识图生成」锚点之间

## 成员清单
Config/UIWindowNames.lua: 窗口名常量表，ConstClass 只读并注入全局；按名引用窗口避免硬编码字符串；含识图工具锚点
Config/UIConfig.lua: 窗口路由表，ConstClass 只读，窗口名→Config 类 require 路径（Demo 统一 UI.Demo.XXX.Config）；含识图工具锚点
Generated/: 识图工具产物目录，每个窗口一套 Config/View/Ctrl，不手写业务
Demo/DemoLoading/: 加载界面（Config + DemoLoadingView，平铺模式）；显示共用背景，1.5s 后打开 DemoMain 并关闭自身
Demo/DemoMain/: 主界面（Config + DemoMainView，平铺模式）；共用背景，两个按钮：打开快捷模态 / 打开 DemoSecond
Demo/DemoQuick/: 快捷模态弹窗（Config + DemoQuickView，平铺模式，Dialog 层）；共用背景 + 半透明遮罩 + 面板，点击遮罩关闭自身
Demo/DemoSecond/: 第二个界面（Config + DemoSecondView，平铺模式）；共用背景，返回按钮关闭自身回到 DemoMain

[PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
