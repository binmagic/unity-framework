/**
 * [INPUT]: 依赖 SlicePlan 的计划,依赖 SliceRedraw 的重绘请求,依赖生图配置
 * [OUTPUT]: 对外提供 SliceWriter,读原图、裁剪、逐张重绘并写 png
 * [POS]: 切图的落盘,自持一个请求逐张排队,不走 EditorHttpPump
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEngine;
using UnityEngine.Networking;

/// <summary>
/// 按计划裁剪、重绘、写盘。重绘失败的那张用裁剪原样落盘。
/// </summary>
public sealed class SliceWriter
{
    readonly List<SliceItem> items;
    readonly Texture2D source;
    readonly Action<string> report;
    UnityWebRequest request;
    int index;
    readonly List<string> fallen = new List<string>();

    public SliceWriter(List<SliceItem> items, Texture2D source, Action<string> report)
    {
        this.items = items;
        this.source = source;
        this.report = report;
    }

    public static Texture2D LoadSource(Texture2D image)
    {
        var assetPath = image == null ? string.Empty : AssetDatabase.GetAssetPath(image);
        if (string.IsNullOrEmpty(assetPath))
        {
            return null;
        }

        var bytes = File.ReadAllBytes(Path.GetFullPath(assetPath));
        var texture = new Texture2D(2, 2);
        if (!texture.LoadImage(bytes))
        {
            UnityEngine.Object.DestroyImmediate(texture);
            return null;
        }

        return texture;
    }

    public void Run()
    {
        if (items.Count == 0)
        {
            report("没有可切的组件");
            return;
        }

        UnityWebRequest probe;
        string error;
        if (!SliceRedraw.Build(ModelSettings.Load(ModelKind.Image), new byte[] { 0 }, 1, 1, false, out probe, out error))
        {
            report(error);
            return;
        }

        probe.Dispose();
        var directory = Path.GetDirectoryName(items[0].fileName);
        if (!string.IsNullOrEmpty(directory))
        {
            Directory.CreateDirectory(directory);
        }

        Next();
    }

    void Next()
    {
        if (index >= items.Count)
        {
            Finish();
            return;
        }

        var item = items[index];
        report("正在重绘 " + (index + 1) + "/" + items.Count);
        UnityWebRequest next;
        string error;
        var crop = Crop(item);
        if (!SliceRedraw.Build(ModelSettings.Load(ModelKind.Image), crop, item.w, item.h, item.shadow, out next, out error))
        {
            fallen.Add(item.name);
            File.WriteAllBytes(item.fileName, crop);
            index++;
            Next();
            return;
        }

        request = next;
        request.SendWebRequest();
        EditorApplication.update += Tick;
    }

    void Tick()
    {
        if (request == null || !request.isDone)
        {
            return;
        }

        EditorApplication.update -= Tick;
        var done = request;
        request = null;
        var item = items[index];
        byte[] png;
        var body = done.downloadHandler == null ? string.Empty : done.downloadHandler.text;
        if (!StyleImageResponse.TryReadPng(body, out png) || !SameSize(png, item))
        {
            png = Crop(item);
            fallen.Add(item.name);
        }

        done.Dispose();
        File.WriteAllBytes(item.fileName, png);
        index++;
        Next();
    }

    void Finish()
    {
        AssetDatabase.Refresh();
        for (var i = 0; i < items.Count; i++)
        {
            ApplyImport(items[i]);
        }

        var text = "已切 " + items.Count + " 张";
        if (fallen.Count > 0)
        {
            text += "，以下用切图原样：" + string.Join("、", fallen.ToArray());
        }

        report(text);
    }

    byte[] Crop(SliceItem item)
    {
        var top = source.height - item.y - item.h;
        var pixels = source.GetPixels(item.x, top, item.w, item.h);
        var texture = new Texture2D(item.w, item.h);
        texture.SetPixels(pixels);
        texture.Apply();
        var png = texture.EncodeToPNG();
        UnityEngine.Object.DestroyImmediate(texture);
        return png;
    }

    static bool SameSize(byte[] png, SliceItem item)
    {
        var texture = new Texture2D(2, 2);
        var ok = texture.LoadImage(png) && texture.width == item.w && texture.height == item.h;
        UnityEngine.Object.DestroyImmediate(texture);
        return ok;
    }

    static void ApplyImport(SliceItem item)
    {
        var importer = AssetImporter.GetAtPath(item.fileName) as TextureImporter;
        if (importer == null)
        {
            return;
        }

        importer.textureType = item.group == SliceGroup.Raw
            ? TextureImporterType.Default
            : TextureImporterType.Sprite;
        if (item.group == SliceGroup.Sliced)
        {
            importer.spriteBorder = new Vector4(item.border, item.border, item.border, item.border);
        }

        importer.SaveAndReimport();
    }
}
