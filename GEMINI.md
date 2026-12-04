# Gemini 开发交接

每次接手先同步 GitHub 的 main 分支，查看根目录 README 中的当前版本。BubbleSwipe 和 FloatEight 是独立项目，请在对应目录的 Sources 中修改代码，Tests 中有现成的测试。源码 ZIP 用来对照发布版本，日常开发直接使用展开的文件。

## 当前基线

- BubbleSwipe `0.3.3-test` 源码已完成（待执行 `zsh BubbleSwipe/build.sh` 打包）：将长按标题搜索优先切换为微信原生「查找聊天内容」（含日期、图片与视频、文件、链接等分类）的 `MsgSearchHelper` 入口（优先复用/懒加载 `m_msgSearchHelper`，无则通过 `[[MsgSearchHelper alloc] initWithContentsController:vc]` 创建并挂载代理启动），避免误跳 `onSearchButton:`。单击标题打开私聊资料页/群聊信息页保持不变。
- FloatEight 0.1.3-r2-test 是回退后重新打包的版本。用户选择了原生动画与布局，并保留小程序右下角浮窗。请从 r2 接续。
- 验收 `BubbleSwipe 0.3.1` 时，请在真机核对：私聊/群聊**单击**顶部标题打开对应原生详情页且返回仍在原聊天；**长按**顶部标题（约 0.40s）展开微信原生搜索页且取消返回原聊天；左上角返回按钮和右上角 `...` 保持原有行为。

## 构建与交付

在配有 Xcode、iOS SDK 和 Python 3 的 Mac 上，从仓库根目录运行对应插件的命令：

- 气泡滑动用 `zsh BubbleSwipe/build.sh`。
- 小程序浮窗用 `zsh FloatEight/build.sh`。手势测试使用 arm64 iOS Simulator，执行前请准备一台已启动且空闲的模拟器。

每次完成用户要求的修改后，更新受影响插件的版本、安装包及根目录 README 中的下载链接，记录测试结果和待真机验证项。将源码、相关说明和对应的 dist 产物一起提交并推送到此仓库，向用户提供提交链接和安装包链接。若当前开发环境缺少 Apple 工具链，请明确说明哪些检查或打包尚未完成，保留上次已打包版本的下载信息。

两个插件目前在微信客户端内运行。如果新需求确实需要后端，将接口、数据和预期行为交给用户转交 Codex 处理。
