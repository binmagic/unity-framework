/**
 * [INPUT]: 依赖 System 的 Exception
 * [OUTPUT]: 对外提供 RecognizeUiError 错误码、RecognizeUiException、RecognizeUiErrorText 用户文案
 * [POS]: UIRecognize 流水线的失败语义出口,窗口与事务层只抛/只展示这些码,避免把异常原文直接给人看
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;

/// <summary>
/// 识图流水线的失败原因。码与用户文案一一对应,写在 RecognizeUiErrorText 里。
/// </summary>
public enum RecognizeUiError
{
    InvalidSelection = 1,
    UnsupportedFormat = 2,
    AssetReadFailed = 3,
    InvalidWindowName = 4,
    NameTaken = 5,
    PathExists = 6,
    ProviderNotConfigured = 7,
    ProviderAuthFailed = 8,
    ProviderUnavailable = 9,
    NetworkFailed = 10,
    ModelImageUnsupported = 11,
    MalformedResponse = 12,
    RecognitionEmpty = 13,
    RegistryAnchorMissing = 14,
    WriteFailed = 15,
}

/// <summary>
/// 带错误码的流水线异常。Message 给人看,Code 给调用方分支。
/// </summary>
public sealed class RecognizeUiException : Exception
{
    public RecognizeUiError Code { get; }

    public RecognizeUiException(RecognizeUiError code, string message)
        : base(message)
    {
        Code = code;
    }
}

/// <summary>
/// 错误码到用户可见中文的唯一映射,避免窗口各处手写文案。
/// </summary>
public static class RecognizeUiErrorText
{
    public static string ToUserMessage(RecognizeUiError code)
    {
        switch (code)
        {
            case RecognizeUiError.InvalidSelection:
                return "请先在 Project 里选中一张界面截图";
            case RecognizeUiError.UnsupportedFormat:
                return "这个功能只识别图片,请选中 png / jpg / tga 贴图";
            case RecognizeUiError.AssetReadFailed:
                return "无法读取这张图片,请确认文件完整后重试";
            case RecognizeUiError.InvalidWindowName:
                return "窗口名需为大写字母开头的英文数字组合,如 ShopMain";
            case RecognizeUiError.NameTaken:
                return "UIWindowNames 里已有同名窗口,请换一个名字或先删除旧窗口";
            case RecognizeUiError.PathExists:
                return "目标位置已有文件,请换名字或手动清理后重试";
            case RecognizeUiError.ProviderNotConfigured:
                return "请先在「模型设置」里填写 endpoint、model 与 API Key";
            case RecognizeUiError.ProviderAuthFailed:
                return "模型鉴权失败,请检查 API Key";
            case RecognizeUiError.ProviderUnavailable:
                return "识别请求失败:模型服务不可用。检查网络后重试";
            case RecognizeUiError.NetworkFailed:
                return "识别请求失败:网络中断。检查网络后重试";
            case RecognizeUiError.ModelImageUnsupported:
                return "当前模型不支持图片输入,请换一个多模态模型";
            case RecognizeUiError.MalformedResponse:
                return "模型返回格式异常,请重试";
            case RecognizeUiError.RecognitionEmpty:
                return "没有识别到可用的界面组件,换一张更清楚的界面截图再试";
            case RecognizeUiError.RegistryAnchorMissing:
                return "注册表缺少工具锚点注释,请先补上锚点再生成";
            case RecognizeUiError.WriteFailed:
                return "写入工程失败,已回滚本次生成";
            default:
                return "识别失败,请重试";
        }
    }

    public static bool IsRetryable(RecognizeUiError code)
    {
        return code == RecognizeUiError.ProviderUnavailable
            || code == RecognizeUiError.NetworkFailed;
    }
}
