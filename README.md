# LiveDesk

macOS 桌面壁纸与屏幕保护管理工具：管理图片/视频素材，把图片或视频设为桌面壁纸，把普通视频变成屏幕保护和锁屏效果。

要求 macOS 14 及以上。

## 功能

- **素材库**：导入图片和视频（拖放或文件选择），缩略图、搜索、收藏。
- **桌面壁纸**：图片壁纸和视频动态壁纸，按显示器分别设置，支持缩放方式和定时轮换。壁纸由 LiveDesk 自己的桌面窗口显示，不占用系统壁纸。桌面被遮挡、使用电池或低电量模式时视频可自动暂停。
- **屏幕保护**：内置 `LiveDesk.saver`，按播放列表循环播放所选视频，可随机、静音、显示时钟。
- **锁屏视频**（实验性）：把一个系统动态墙纸的视频换成所选视频，并在系统设置中选用它，锁屏界面即播放该视频。另有不改系统文件的备选方式：视频屏保加“屏保启动后立即要求密码”。

壁纸、屏保、锁屏视频各用各的素材，互不影响。

## 构建

工程由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 从 `project.yml` 生成。

```sh
brew install xcodegen
xcodegen generate
open LiveDesk.xcodeproj
```

命令行构建与测试：

```sh
xcodebuild -project LiveDesk.xcodeproj -scheme LiveDesk -configuration Debug build
xcodebuild -project LiveDesk.xcodeproj -scheme LiveDesk test
```

## 结构

| 目录 | 内容 |
| --- | --- |
| `LiveDesk/` | 主应用（SwiftUI + AppKit） |
| `LiveDeskSaver/` | 屏幕保护程序包，构建后嵌入主应用的 Resources |
| `Shared/` | 应用与屏保共用的配置格式 |
| `LiveDeskTests/` | 单元测试 |

屏保运行在系统的沙盒宿主进程中，无法读取应用自己的文件。应用点击“应用”时把配置和视频写入屏保可读的目录（见 `Shared/SaverConfig.swift` 中的 `SaverStore`）。
