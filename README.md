# 九日App · iOS 安装包构建

GitHub Actions **macOS runner** 编译 Cordova iOS 工程，产出 iOS 安装包（IPA）。

- 壳加载线上入口 `https://couple.woshidongxiansheng.com/app`
- 服务端 `/app` 会注入 `window.__NATIVE_APP__`，前端据此启用设备令牌免密登录

## 触发方式

- 推送到 `master` 分支自动构建
- 或 Actions 页面手动触发（可指定版本号）

## 产物

`artifacts/九日App-v<版本>-unsigned.ipa`（未签名，需用证书签名后安装）
