# 来源与授权说明

- 晚安茶原创代码和公开版程序合成音效采用 GPL-3.0-only，完整条款见 [LICENSE](LICENSE)。
- UP 主名称仅用于说明二创灵感。创作者形象、名称、作品及平台标识等相关权利归各自权利人，代码许可不授予这些权利。
- 两端使用的雨声、溪水、鸟鸣和风声来自 CC0 录音。作者、原始链接及处理方式见 [iOS 声源清单](Sources/FeatureWhiteNoise/Resources/NatureCredits.txt) 和 [Android 声源清单](Android/app/src/main/res/raw/nature_credits.txt)。Android 另含用于混音的 PCM 版本。
- 长烛火采用 visionear 的 [Aachen_Burning Fireplace Crackling Fire Sounds.wav](https://freesound.org/people/visionear/sounds/501417/)，适用 [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/)。iOS 的 `CandleCrackleLong.mp3` 与 Android 的 `candle.mp3` 为该录音的 MP3 版本。Android 录音混音使用前 30 秒转为 44.1 kHz 单声道、首尾淡化 40 毫秒的 `fire_long.wav`。
- 公开版的铃声、史莱姆与轻柔烛火仍为程序合成。安装 Python 3 与 FFmpeg 后，可在仓库根目录运行 `python3 tools/synthesize.py` 重新生成并覆盖这些音效。
- Gradle Wrapper 来自 [Gradle](https://github.com/gradle/gradle)，适用 [Apache License 2.0](Android/gradle/Apache-2.0.txt)。Android 构建依赖及版本见 [构建配置](Android/app/build.gradle.kts)，各依赖保留原有许可。
