# 微信插件 WeChatcj

两个 iOS 微信插件的源码、测试和安装包。每个插件独立更新，可按需要选择。

| 插件 | 当前版本 | 功能 | 安装包 |
| --- | --- | --- | --- |
| [气泡滑动](BubbleSwipe/) | `0.3.4` | 左右滑动消息气泡执行引用等动作，引用跳转后可返回阅读位置，聊天页单击顶部标题打开私聊资料页或群聊信息页，长按展开「快速搜索聊天内容」 | [下载 DEB](https://raw.githubusercontent.com/iosjb0819/WeChatcj/main/BubbleSwipe/dist/气泡滑动_0.3.4.deb) |
| [小程序浮窗](FloatEight/) | `0.1.3-r2-test` | 小程序右滑到右下角即可加入微信原生浮窗，普通内容浮窗上限为 8 个 | [下载 DEB](https://raw.githubusercontent.com/iosjb0819/WeChatcj/main/FloatEight/dist/local.floateight_0.1.3-r2-test_iphoneos-arm64.deb) |

## 使用前请看

- **气泡滑动**的设置入口在微信「我 → 插件 → 气泡滑动」。设置入口依赖单独提供的 `wcplugins.dylib`。历史文档中保留了旧版文件名，当前包以本页为准。阅读位置功能的操作和验证范围见[功能说明](BubbleSwipe/READING_RETURN.md)。
- **小程序浮窗**默认生效，适配目标为微信 8.0.79 和 8.0.80。这个版本保留微信原生布局和动画。本版的 94 项 Hook 模拟检查已通过，小程序手势的模拟器测试和本版真机验证仍待完成。
- 两个 DEB 都用于已有的 iOS 微信插件签名安装流程。用签名工具更新时，每个插件选择对应 DEB 或同目录下的 dylib 其中一种，并移除该插件的旧版本。各项目的 `dist/` 也保留了发布时的源码 ZIP 和 SHA-256 校验清单。

## 接着开发

Gemini 接手时先读 [GEMINI.md](GEMINI.md)。两个插件各自的 `Sources/`、`Tests/` 和构建脚本都已展开，可直接查看和修改。

`BubbleSwipe` 已更新并打包至 `0.3.4`（含 `arm64/arm64e` 通用库与 `气泡滑动_0.3.4.deb`），已在微信 `8.0.81` + iOS `27.0.1` 真机验证通过：聊天页顶部标题单击打开微信原生详情页（私聊资料页 / 群聊信息页，返回后仍在原聊天）、长按（0.40s）展开原生「快速搜索聊天内容」（`onSearchItem`），本机 264 项自动化检查全部通过。
