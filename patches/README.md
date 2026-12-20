# 版本补丁（不用发版的小修复）

App 在「我的 → 历史版本」顶部自动检查本目录 `manifest.json`，按需下载并安装补丁。
补丁只改**数据**（线路域名、配色预设），不能改 Dart 代码或桌面图标。

## 目录结构

```
patches/
  manifest.json          ← App 只读这个
  0.3.2/
    <补丁id>.json        ← 补丁原文
```

`manifest.json` 每条：

| 字段 | 说明 |
|---|---|
| `id` | 唯一标识；同 id 内容更新（sha256 变）时 App 会显示为可重新安装 |
| `title` / `description` | 历史版本页显示的文字 |
| `kind` | `route`（线路）/ `theme`（配色） |
| `url` | 补丁原文的 HTTPS 地址（Gitee raw） |
| `sha256` | 补丁原文的 SHA-256（小写十六进制），App 下载后校验 |
| `size` | 字节数（仅展示） |
| `minVersion` / `maxVersion` | 适用版本区间（可空；如 0.3.2 版就填 minVersion=0.3.2） |

## 现有补丁类型

**线路域名（route）** —— 官方换域名时用：

```json
{
  "type": "route",
  "addHosts": ["new-mirror-1.example", "new-mirror-2.example"]
}
```
装好后立刻追加到线路列表并重新检测；卸载即失效。

**配色预设（theme）** —— 给「自选配色」增加颜色：

```json
{
  "type": "theme",
  "presets": [
    {"name": "焦糖拿铁", "color": "#b07a4a"}
  ]
}
```

**液态玻璃纯色（theme · glassTints）** —— 给「玻璃背景 · 纯色」追加颜色，
例如纯黑（#000000 等极深颜色会自动按深色玻璃渲染）：

```json
{
  "type": "theme",
  "glassTints": [
    {"name": "纯黑", "color": "#000000"}
  ]
}
```

`presets` 与 `glassTints` 可同时写在一个 `theme` 补丁里。

## 加一个新补丁

1. 在 `patches/<版本>/` 新建 `<id>.json`，写内容
2. 算 sha256：`certutil -hashfile patches\0.3.2\xxx.json SHA256`（或用任意 sha256 工具），转成小写、去掉空格
3. 在 `patches/manifest.json` 的 `patches` 数组里加一条（`url` 指向 Gitee master 的 raw 地址）
4. 提交并推送到 Gitee `master` 即可，不需要发新版本

## 发新版本时

把已生效的补丁内容并入代码（变成内置），然后从 manifest 删掉该条（或用 `maxVersion` 限制只对旧版本生效）。
