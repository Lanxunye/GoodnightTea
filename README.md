<p align="center"><img src="Android/app/src/main/res/drawable-nodpi/tea_icon.png" width="108" alt="晚安茶的茶杯图标"></p>

# 晚安茶 · Goodnight Tea

一款面向成年听众的本地音声播放器。睡前选一段自己的音频，叠上一层雨声，设置本首结束后停止。也可以到「茶间」录下一段自己调配的声音，留到下次播放。

> **非官方二创作品**<br>
> 晚安茶是受哔哩哔哩 UP 主 [@催眠红茶](https://space.bilibili.com/2053817796) 启发的印象应用。项目仅借用「红茶」的意象做视觉和交互设计，用茶杯、浅灰涟漪和茶红色串起播放器与茶间。项目由爱好者独立开发，未代表 UP 主或哔哩哔哩发布，也不表示获得其授权、合作或背书。
>
> 仓库不收录 UP 主的音声、视频、台本或头像。原作请到 [B 站创作者页面](https://www.bilibili.com/list/2053817796?bvid=BV1M8411q7bX) 欣赏。请仅导入有权使用的内容。

## 第一次使用

1. 在「播放」导入本地音频，在「资料库」整理名称、封面和播放顺序。
2. 选好循环方式、倍速和停止时间。想保留背景声，可在「茶间」单独设置环境声的音量与定时。
3. 在「茶间」试听雨声、溪水、风声和鸟鸣，搭配摇铃、史莱姆、烛火或双耳节拍。录制后先试听，再命名保存。
4. 在「设置」调整夜间外观。「今日」可根据近七日个人基线提供收听风格建议，未授权健康数据时也能播放。

## 选择平台

| 平台 | 工程入口 | 开发环境 | 使用与构建 |
| --- | --- | --- | --- |
| iPhone · iOS 17+ | [GoodnightTeaApp.xcodeproj](App/GoodnightTeaApp.xcodeproj) | macOS、Xcode、Swift 6、SwiftUI | [iOS 指南](docs/iOS.md) |
| Android 9+ | [Android](Android) | JDK 17、Android SDK 37、Kotlin、Compose | [Android 指南](Android/README.md) |

两个客户端独立构建，资料库保存在各自设备上。iOS 支持按时间切换外观，Android 可选择系统、日间或夜间。当前仓库提供源码，真机安装请使用自己的签名。

### 验证源码

在 Mac 仓库根目录运行以下命令，检查 Swift 包和未签名的 iOS 构建。

```sh
swift test --no-parallel
xcodebuild -project App/GoodnightTeaApp.xcodeproj -scheme GoodnightTeaApp \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

配置 Android SDK 路径后，从仓库根目录运行以下命令。Windows 可使用 `gradlew.bat`。

```sh
cd Android
./gradlew testDebugUnitTest lintDebug assembleDebug
```

## 数据与反馈

本地播放无需账号。麦克风用于外录，健康数据由用户选择是否授权，风格建议在设备上计算，仅供日常收听参考。清除数据或卸载前，请另存重要音频和录音。

遇到问题请在 Issues 写明平台、系统版本、操作步骤和预期结果。请勿上传私人录音、健康记录、签名文件或无权分享的作品。权利人如需联系维护者，可提交作品链接和涉及的仓库路径。

## 开源与署名

项目原创代码以 [GNU GPL 第 3 版](LICENSE)（GPL-3.0-only）发布。第三方组件、自然声及创作者相关权益见 [来源与授权说明](NOTICE.md)。
