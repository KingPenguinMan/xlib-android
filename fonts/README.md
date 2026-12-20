# 按需下载字体

这些字体不打包进 APK，用户在外观里选中时才从本目录（Gitee raw）下载并按需缓存；下载失败会回退到公共源（Google Fonts / GitHub）。

| 文件 | 界面名称 | 来源 | 许可证 |
|---|---|---|---|
| `ZhiMangXing-Regular.ttf` | 志莽行书 | Google Fonts（子集） | SIL OFL 1.1 |
| `LiuJianMaoCao-Regular.ttf` | 刘建毛草 | Google Fonts（子集） | SIL OFL 1.1 |
| `ZCOOLXiaoWei-Regular.ttf` | 站酷小薇 | Google Fonts（子集） | SIL OFL 1.1 |

霞鹜文楷已改为**内置**（`assets/fonts/LXGWWenKai-Regular.ttf`，注册在 `pubspec.yaml`），不再需要下载；许可证在 `assets/fonts/licenses/OFL-LXGWWenKai.txt`。

许可证原文见 `licenses/`。字体均为 GB2312 常用字 + ASCII/标点子集，缺少的生僻字由系统字体自动兜底。

`lib/fonts.dart` 里维护按需字体清单（名称、说明、下载地址、大小、许可证）。新增字体：把 ttf 放本目录 → 在 `kRemoteFonts` 加一条 → 把本目录推到 Gitee `master`。
