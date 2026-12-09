# 正式运营后台

## 地址与账号

- 正式：https://www.wildgrassx.com/admin-production
- 测试：https://www.wildgrassx.com/admin（仍为测试数据）
- 正式账号：`admin@wildgrassx.com`。
- 密码仅存本机受限文件：`~/.config/lucidread/production-admin-nzksxspznpkquybprqms.json`，权限 0600；不是 CI 配置，不上传到 Git，不在聊天发送。

## 首次登录

1. 在正式地址填写邮箱和受限文件中的密码。
2. 使用可信身份验证器扫描页面二维码。该二维码包含二步验证秘密，不要截图分享、提交到仓库或发到聊天。
3. 输入验证器显示的六位码完成绑定。刷新或退出后，可能需要重新登录及绑定未完成的验证器。
4. 成功后应看到正式环境标识及真实统计汇总。无数据应显示真实空状态，不能注入演示数据。
5. 后续登录使用密码及验证器六位码，不重复绑定。

当前部署状态（2026-12-09）：用户本人已完成真实 TOTP 绑定，安全检查确认 `mfaVerified=true`。真实 AAL2 会话已读取正式汇总及历史日汇总，验证刷新、日期筛选请求与退出清空。正式汇总当前为 0、历史为空，未注入模拟数据；非零数据各视图仍需实际数据积累后复核。

## 安全边界

- 生产项目：`nzksxspznpkquybprqms`。测试项目、账号和密码不复用。
- 公开注册关闭；TOTP enroll/verify 开启；JWT 为 300 秒，页面按需刷新令牌。
- 统计 API 同时校验 Auth 验证的用户 UUID 白名单与 AAL2，浏览器标志不能替代服务端检查。
- 前端只有公开连接 key；service_role、管理员密码、TOTP secret 不得进入前端配置。
- token、刷新会话、二维码只在内存中；退出清空界面并撤销当前刷新会话。已签发 access token 的失效受服务端/到期规则约束，不宣称即时完全撤销。
- 恢复访问需由项目拥有者在 Supabase Auth 中处理；不要擅自重置未知用户或删除已验证因子。遗失验证器时先撤销服务端管理员白名单，再走受控恢复。
- 正式页面 noindex/no-store、独立 CSP，不在公共导航或 sitemap 展示；隐藏路径不等于认证机制。

## 运维命令

命令仅允许显式生产 ref；均不得输出密码、服务密钥或 TOTP 秘密。

```sh
node supabase/scripts/provision-production-admin.mjs nzksxspznpkquybprqms
node supabase/scripts/harden-production-auth.mjs nzksxspznpkquybprqms
node supabase/scripts/verify-production-admin.mjs nzksxspznpkquybprqms
```

- provision 幂等复用受管账号；发现已有但不受本机凭据管理的同邮箱账号时停止，不重置密码。
- harden 仅更新公开注册、JWT 期限、TOTP enroll/verify，不推送整份默认 Auth 配置。
- verify 检查未登录拒绝、密码单因素拒绝、直接 RPC 拒绝、公开注册关闭及真实因子状态；不会计算 TOTP 或绕过用户扫码。
- 真实 AAL2 汇总与历史查询必须在用户完成绑定后通过正式页面验证。

## 发布记录

- main：`3e0daae`（独立正式页及 MFA 绑定），`3220042`（短会话在 MFA 前刷新）。
- 不合并 App 或 V1.2.0 开发；正式页从 `admin/` 共用源码经 `scripts/build-production-admin.mjs` 生成，生成目录不提交。
- 网站与 20 项 Deno 测试通过；浏览器 fixture 流程未向生产写入模拟数据。
- 2026-12-09 修复真实 Supabase TOTP SVG 的 XML 声明及约 283 KB 大小兼容问题（`7cb7b55`）。二维码接收上限为 1 MiB，仍拒绝外部 URL、非 SVG 和超限内容；通过 img data URI 显示，不使用 HTML 注入。真实接口验证只检查安全元数据和前端处理结果，不记录秘密或代替用户验证六位码。
