# iPass

账号密码记录本：标签页（标签当服务名用）、点账号/密码的值即复制、
密码默认隐藏、一个编辑开关管全列表。Objective-C / UIKit，
部署目标 iOS 15.0，Bundle ID `com.jack.ipass`。

v3.0 起界面为原生液态玻璃、无品牌强调色（全黑白灰语义色）：
顶部标签胶囊、右下 ＋、编辑模式 ••• 都是真 `UIGlassEffect`，
编辑钮是系统导航栏按钮，菜单/弹窗/键盘/符号动画/弹簧全部走系统。
玻璃只在浮动控制层，卡片是内容层、不上玻璃。

## 数据

全部本地存储（`NSUserDefaults`，键 `ipass_tabs_v1` /
`ipass_last_tab`），不联网、不同步。覆盖安装（Bundle ID 不变）
数据不丢；删 App 数据一起没。

## 云端编译

GitHub Actions（macos-latest，官方 Xcode 26+ / iPhoneOS SDK 26+）
自动编译：push 到 main 或手动 Run workflow，`build.sh` 产物
`iPass-unsigned.ipa` 发布到 dist 分支（base64 分片 + sha256），
下载后用自己的自签工具签名安装。`build.sh` 会自动选 Xcode 26+
并断言 SDK ≥ 26——旧 SDK 链接的包在新系统上只有不透明回退材质，
没有真液态玻璃。

本地构建脚本 `build.sh` 只依赖 Xcode 自带 clang，无需 Theos。
图标以 base64 文本存放在 `Resources/*.png.b64`，构建时解码。
`Makefile` / `control` 是旧 Theos 构建的参考文件，云端构建不用。
