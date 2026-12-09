# LiveDesk

macOS 上的桌面壁纸、屏幕保护和锁屏视频管理工具。把图片和视频导入素材库，再分别用到桌面、屏保和锁屏上，三者各用各的素材，互不影响。

要求 macOS 14 及以上。以 [MIT 协议](LICENSE) 开源。

## 界面

| 素材库 | 桌面壁纸 |
| --- | --- |
| ![素材库](Screenshots/ld-library.png) | ![桌面壁纸](Screenshots/ld-wallpaper.png) |

| 屏幕保护 | 锁屏视频 |
| --- | --- |
| ![屏幕保护](Screenshots/ld-saver.png) | ![锁屏视频](Screenshots/ld-lockscreen.png) |

## 功能

### 素材库

- 拖放或通过文件选择导入图片和视频，文件会复制到 LiveDesk 自己的素材库，原文件不受影响。
- 缩略图、搜索、收藏、重命名；删除前会确认，并提示该素材是否正在使用。

### 桌面壁纸

- 图片壁纸和视频动态壁纸，可按显示器分别设置，支持填充、适应、拉伸、居中。
- 壁纸由 LiveDesk 自己的桌面窗口显示，在所有桌面空间生效，不占用系统壁纸。因此需要 LiveDesk 保持运行：关闭窗口后它留在菜单栏并隐藏程序坞图标，“退出 LiveDesk”（⌘Q）才会真正退出。
- 视频壁纸可在桌面被完全遮挡、使用电池或低电量模式时自动暂停，可设置静音和音量。
- 可按间隔自动轮换，来源可选全部素材、收藏、仅视频或仅图片。
- 可选“同步到系统壁纸”，让调度中心等系统界面与桌面壁纸一致；设置了锁屏视频后该选项自动暂停。

### 屏幕保护

- 内置 `LiveDesk.saver`，按播放列表循环播放所选视频，可随机、静音、显示时钟。
- 使用步骤：把视频加入播放列表，点击“应用”，然后在“系统设置 › 墙纸 › 屏幕保护程序…”中选中 LiveDesk。最后一步 macOS 不允许应用代劳，只需做一次。

### 锁屏视频（实验性）

macOS 没有提供自定义锁屏视频的公开接口，锁屏界面显示的是系统墙纸。LiveDesk 的做法是把一个已下载的系统动态墙纸的视频文件换成所选视频：

1. 在“锁屏”页选一个系统动态墙纸作为载体。
2. 选择锁屏视频并替换，视频会转码为系统动态墙纸使用的格式。
3. 在“系统设置 › 墙纸”中把该动态墙纸选为墙纸，只需做一次。

需要知道的限制：

- 这会改动系统的动态墙纸文件。原文件会先备份，可在“锁屏”页随时恢复。
- 系统更新或重新下载该墙纸可能使替换失效。
- 更换锁屏视频时系统墙纸会短暂重新加载。
- 退出 LiveDesk 后，桌面会露出锁屏视频的画面。

### 访达右键

在访达中右键图片或视频，可以直接：

| 菜单项 | 适用文件 | 效果 |
| --- | --- | --- |
| 用 LiveDesk 设为桌面壁纸 | 图片、视频 | 导入并设为所有显示器的壁纸 |
| 用 LiveDesk 设为屏保 | 视频 | 导入并立即应用为屏保，替换原播放列表 |
| 用 LiveDesk 设为锁屏视频 | 视频 | 导入并替换锁屏视频 |

菜单项随应用一起注册，打开过一次 LiveDesk 后即可使用；菜单项较多时系统会把它们收进“服务”子菜单。同一个文件重复操作不会在素材库里产生副本。

### 使用指引

首次启动会显示一页使用指南，之后可从菜单栏图标或“帮助”菜单再次打开。各页面的步骤带完成状态，操作后会提示结果和下一步。

## 构建

工程由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 从 `project.yml` 生成，生成的 `LiveDesk.xcodeproj` 也在仓库里，可以直接打开。修改 `project.yml` 后重新生成：

```sh
brew install xcodegen
xcodegen generate
open LiveDesk.xcodeproj
```

命令行构建与测试：

```sh
xcodebuild -project LiveDesk.xcodeproj -scheme LiveDesk -configuration Debug build
xcodebuild -project LiveDesk.xcodeproj -scheme LiveDesk -destination 'platform=macOS' test
```

目前使用 ad-hoc 签名，未开启沙盒，适合本机构建运行。

## 结构

| 目录 | 内容 |
| --- | --- |
| `LiveDesk/App` | 应用入口和各服务的装配 |
| `LiveDesk/Services` | 素材库、壁纸引擎和桌面窗口、屏保安装与发布、锁屏视频替换与转码、访达服务 |
| `LiveDesk/Views` | 界面（SwiftUI） |
| `LiveDeskSaver/` | 屏幕保护程序包，构建后嵌入主应用的 Resources |
| `Shared/` | 应用与屏保共用的配置格式 |
| `LiveDeskTests/` | 单元测试 |
| `Screenshots/` | README 使用的界面截图 |

实现上的几个要点：

- 屏保运行在系统的沙盒宿主进程中，无法读取应用自己的文件。应用点击“应用”时把配置和视频写入屏保可读的目录（见 `Shared/SaverConfig.swift` 中的 `SaverStore`）。
- 锁屏视频的替换逻辑在 `AerialLockScreenService`。macOS 26 的动态墙纸在用户目录下，无需管理员权限；macOS 14 和 15 在系统目录下，替换时需要管理员密码。
- 访达右键项声明在 `Info.plist` 的 `NSServices` 中，处理逻辑在 `LiveDesk/Services/QuickActions.swift`。

## 协议

本项目以 [MIT 协议](LICENSE) 开源。
