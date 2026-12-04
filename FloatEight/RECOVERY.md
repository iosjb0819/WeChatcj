# FloatEight 0.1.3-test 源码恢复记录

恢复日期：2026-10-26。

从本机 Codex 2026-10-20 开发记录按顺序恢复 Sources、Tests、build.sh 和 README；18 种语言测试数据从当时的微信 8.0.79 IPA 重新提取。package.py 参照现有打包脚本重建，生成 DEB、源码 ZIP 和 SHA256 清单。

原始安装包及其解包内容保存在 original/，下载目录原文件未修改。

验证结果：
- 91 项 Objective-C mock host 集成检查通过；不代表微信真机测试。
- arm64、arm64e 编译通过，Clang 静态分析无诊断。
- 重新编译的 dist/FloatEight.dylib 与原始 DEB 内动态库逐字节一致。
- 动态库 SHA-256：2e935f4eed010e126c09d053efe3214673728f2cc4f01ad07d828482a985369a。
- 注入过滤 plist 内容一致：Executables/WeChat。
- DEB 压缩元数据可能因打包时间变化而不同，不声称整个 DEB 逐字节一致。

构建：在此目录运行 `zsh build.sh`，需要 Xcode 的 macOS 和 iPhoneOS SDK。
