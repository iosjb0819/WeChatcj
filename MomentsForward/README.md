# MomentsForward（朋友圈转发）

适用于微信 8.0.81 的独立朋友圈转发插件（`0.1.18-test`）。

## 功能范围
- 支持所有常见朋友圈内容类型：纯文字、单图/多图、视频、实况图（Live Photo）、网页链接/公众号文章、视频号卡片、音乐、小程序。
- 未点开过的多图在点击「转发」时并发走微信原生通道加载，未缓存视频直连微信原生高速通道后台加载（带实时进度与取消按钮），平时刷朋友圈不额外预加载、不浪费流量。
- 转发按钮直接融入微信原生菜单，不改动界面样式。
- 点击「转发」后弹出系统原生三按钮确认框（发表 / 编辑 / 取消，带精简内容预览）：选「发表」直接静默发布到朋友圈，选「编辑」打开微信原生发朋友圈编辑页（已修复九宫格多行文案被图片遮挡问题）。
- 不附带自动复制文案、一键存原图/视频等额外功能。

## 构建与打包
在仓库根目录运行：

```zsh
chmod +x MomentsForward/build.sh
zsh MomentsForward/build.sh
```

输出位于 `MomentsForward/dist/`：
- `local.momentsforward_0.1.18-test_iphoneos-arm64.deb`
- `MomentsForward.dylib`
- `MomentsForward.plist`
- `MomentsForward-source.zip`
- `SHA256.json`

## 真机调试日志
插件会将菜单命中、内容类型识别和发朋友圈跳转状态写入微信沙盒缓存目录 `Library/Caches/MomentsForward.log`（自动限制大小不超过 128 KB），方便在微信 8.0.81 真机上核对原生菜单和编辑页兼容情况。
