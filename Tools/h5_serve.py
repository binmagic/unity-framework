#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""H5Build 本地静态服务器（Unity WebGL gzip 预压缩产物专用）。

[INPUT]: --directory 指定 H5Build 目录（默认 ../H5Build 相对于本脚本所在仓库），--port 默认 8080
[OUTPUT]: 在 127.0.0.1:<port> 托管 index.html + Build/*.gz + StreamingAssets/AssetBundles
[POS]: Unity WebGL 产物不能通过 file:// 打开（浏览器禁止 fetch 本地文件），且 .gz 预压缩
       必须带 HTTP Content-Encoding: gzip，否则 framework.js.gz / wasm.gz 会解析失败。
       本脚本只用于本地预览；正式部署请用 Nginx/CDN 配置等价的 MIME 与压缩头。
"""

import argparse
import functools
import http.server
import mimetypes
import os
import socketserver

DEFAULT_DIR = os.path.abspath(
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "H5Build")
)

# Unity WebGL 关键 MIME；.gz 文件按去掉后缀后的真实类型返回
EXTRA_TYPES = {
    ".wasm": "application/wasm",
    ".js": "application/javascript",
    ".bundle": "application/octet-stream",
    ".gz": "application/gzip",
    ".br": "application/octet-stream",
}


class UnityWebGLHandler(http.server.SimpleHTTPRequestHandler):
    def guess_type(self, path):
        if path.lower().endswith(".gz"):
            inner = os.path.splitext(path[:-3])[1].lower()
            return EXTRA_TYPES.get(inner) or super().guess_type(path[:-3])
        ext = os.path.splitext(path)[1].lower()
        if ext in EXTRA_TYPES:
            return EXTRA_TYPES[ext]
        return super().guess_type(path)

    def send_head(self):
        path = self.translate_path(self.path)
        low = path.lower()
        if os.path.isfile(path) and low.endswith(".gz"):
            # 预压缩文件：必须告知浏览器内容已用 gzip 编码
            self.send_response(200)
            self.send_header("Content-Type", self.guess_type(path))
            self.send_header("Content-Encoding", "gzip")
            self.send_header("Content-Length", str(os.path.getsize(path)))
            self.send_header("Last-Modified", self.date_time_string(os.path.getmtime(path)))
            if low.endswith(".data.gz"):
                self.send_header("Cache-Control", "must-revalidate")
            else:
                self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return open(path, "rb")
        # AssetBundle 不能返回 304：UnityWebRequestAssetBundle 在 WebGL 下会把 304 空响应
        # 判为 "Received no data in response"；不带 Last-Modified，强制 200 完整内容。
        if low.endswith(".bundle") and os.path.isfile(path):
            self.send_response(200)
            self.send_header("Content-Type", self.guess_type(path))
            self.send_header("Content-Length", str(os.path.getsize(path)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return open(path, "rb")
        return super().send_head()

    def end_headers(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        super().end_headers()


class ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main():
    parser = argparse.ArgumentParser(description="本地预览 Unity WebGL H5Build 产物")
    parser.add_argument("--directory", default=DEFAULT_DIR, help="H5Build 目录")
    parser.add_argument("--port", type=int, default=8080, help="监听端口（仅 127.0.0.1）")
    args = parser.parse_args()
    if not os.path.isfile(os.path.join(args.directory, "index.html")):
        raise SystemExit("找不到 index.html: " + args.directory)
    handler = functools.partial(UnityWebGLHandler, directory=args.directory)
    httpd = ThreadingHTTPServer(("127.0.0.1", args.port), handler)
    print("Serving %s at http://127.0.0.1:%d/" % (args.directory, args.port), flush=True)
    httpd.serve_forever()


if __name__ == "__main__":
    main()
