## 下载

- `XingtanDianjing-Admin-macOS.zip`：macOS 管理客户端「杏坛点睛管理端」（macOS 14+）。解压后把 `杏坛点睛管理端.app` 拖入「应用程序」。当前为 ad-hoc 签名、未公证，首次打开如被拦截，请右键选择「打开」，或执行：
  `xattr -dr com.apple.quarantine /Applications/杏坛点睛管理端.app`
- `XingtanDianjing-iOS-unsigned.ipa`：iOS 客户端「杏坛点睛」（iOS 17+），未签名 IPA。需要使用 Sideloadly、AltStore、爱思助手等工具用自己的 Apple ID 重签后安装；免费 Apple ID 签名有效期约 7 天。也可以直接克隆源码用 Xcode 运行到真机。
- `SHA256SUMS.txt`：上述压缩包的 SHA-256 校验值。

## 客户端说明

- iOS 与 macOS 客户端均默认连接 `http://127.0.0.1:8000`，可在登录页/设置中改为局域网或公网服务器地址。
- macOS 管理端仅 `admin` 角色可登录；LLM API Key 只保存在服务端数据库，界面只显示掩码。
- iOS 客户端支持学校服务器模式与本地直连大模型模式。
