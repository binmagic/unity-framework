/**
 * [INPUT]: 依赖 NUnit.Framework 的 Test/Assert —— 本文件存在的唯一目的就是验证这条依赖在 Assembly-CSharp-Editor 里可用
 * [OUTPUT]: 对外提供 SmokeTest.Sanity 与 NUnitIsAvailable 两个 EditMode 测试用例
 * [POS]: UIRecognize 测试层的架构探针(spike),不测任何业务逻辑;它变绿即证明「零 asmdef 方案」成立——测试与被测代码可同放 Assets/Editor/ 并同进 Assembly-CSharp-Editor,从而能直接引用 Assembly-CSharp 里的 NewButton/NewTMPText。变红则须回退到独立 asmdef 方案。验证通过后本文件可删
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using NUnit.Framework;

/// <summary>
/// 架构探针：验证 Assembly-CSharp-Editor 能承载 NUnit 测试。
///
/// 背景：Unity 的通用规则是「自定义 asmdef 无法引用 predefined assembly」，
/// 据此推论「测试必须建独立 asmdef，但那样就引用不到 Assets/Editor/ 里的被测代码」。
/// 而本工程的编译命令行显示这条推论不适用于 Editor 侧：
///     Library/Bee/artifacts/*/Assembly-CSharp-Editor.rsp  ->  nunit 引用数 1
///     Library/Bee/artifacts/*/Assembly-CSharp.rsp         ->  nunit 引用数 0
/// 即 Unity 对 Assembly-CSharp-Editor 做了特殊处理，自动注入了
/// nunit.framework.dll / UnityEditor.TestRunner / UnityEngine.TestRunner。
///
/// 但那是「编译时」证据，不等于 Test Runner「运行时」愿意收集 predefined assembly 里的测试。
/// 本文件就是补上这一步验证，成本 5 分钟，避免在错误的架构上铺开十几个文件。
/// </summary>
public class SmokeTest
{
    /// <summary>
    /// 最小用例：能被 Test Runner 发现并执行，即说明 predefined assembly 里的测试会被收集。
    /// </summary>
    [Test]
    public void Sanity()
    {
        Assert.Pass("Assembly-CSharp-Editor 可承载 EditMode 测试，零 asmdef 方案成立。");
    }

    /// <summary>
    /// 断言 NUnit 断言本身可用（而非仅仅编译通过）。
    /// 与 Sanity 分开，是为了区分两种失败：编译不过（两个都不出现）
    /// 与 收集不到（两个都出现但不执行）。
    /// </summary>
    [Test]
    public void NUnitIsAvailable()
    {
        Assert.That(1 + 1, Is.EqualTo(2));
    }
}
