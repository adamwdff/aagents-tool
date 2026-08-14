# AudioAgent 中文说明

## 项目简介

AudioAgent 是一个面向 macOS 的本地音频录音与整理工具，当前版本聚焦单一主界面“录音清单”，不再包含登录、项目分类、文档分类，以及历史上的音频合并/分割链路。

当前核心能力：

- 录音
- 导入本地音频文件
- 搜索录音清单
- 重命名
- 删除
- 预览
- 在 Finder 中打开文件位置

英文文档见 [README.md](README.md)。

## 当前架构

当前仓库已经收敛为原生 macOS 应用：

1. **原生宿主层**
   - 主程序：[M4BToolApp.swift](M4BToolApp.swift)
   - 负责窗口、录音、文件导入、Quick Look 预览、Finder 打开等系统能力

2. **内置界面层**
   - 界面资源位于 `web/`
   - 这些资源作为本地静态页面打包进应用，由 `WKWebView` 直接加载
   - 不再依赖本地 PHP server，也不再通过 `api.php` 提供后端接口

3. **打包层**
   - 构建 App： [make-app.sh](make-app.sh)
   - 构建 DMG： [make-dmg.sh](make-dmg.sh)

## 当前功能范围

当前版本只保留 `recordings-only` 主流程：

- `Record Now`
- `Import`
- `Search`
- `Rename`
- `Delete`
- `Preview`
- `Reveal in Finder`

当前版本已移除：

- Google 登录与登录态
- Projects 分类
- Documents 分类
- split / merge
- PHP CLI / Web API 运行链路

## 如何运行

### 方式 A：直接使用构建产物

如果你拿到的是构建好的包：

- `AudioAgent.app`：双击运行
- `AudioAgent.zip`：解压后运行 `.app`
- `AudioAgent.dmg`：挂载后拖入 `Applications`

### 方式 B：从源码构建

当前源码运行方式以构建原生应用为主：

```bash
./make-app.sh
```

输出：

- `build/AudioAgent.app`
- `build/AudioAgent.zip`

如需构建 DMG：

```bash
./make-dmg.sh
```

## 运行要求

- macOS
- Swift 编译环境（用于从源码构建）
- 若需要录音与音频时长解析，系统中应可使用 `ffmpeg`

说明：

- 当前主界面不依赖 PHP、Composer、本地 HTTP 服务或浏览器访问
- `web/` 目录现在只是被打包进 App 的本地界面资源

## 目录速览

```text
M4BToolApp.swift      主应用入口与原生能力
web/                  打包进应用的本地界面资源
build/                构建产物（.app/.zip/.dmg）
make-app.sh           构建 macOS 应用
make-dmg.sh           构建 DMG
```

## 发布建议

建议在仓库 Release 中上传：

- `AudioAgent.zip`
- `AudioAgent.dmg`
