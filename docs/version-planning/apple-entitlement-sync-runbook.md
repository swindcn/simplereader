# Apple 签名权益同步

日期：2026-12-10。适用分支：`codex/v1.2.0`。测试权益同步服务已部署，付费放行开关仍关闭；正式环境未部署。

## 测试部署实绩

### Node 测试接口迁移（2026-12-11，真实交易同步通过）

- 用户重新打开测试 App 后，北京时间 00:01:07 完成真实同步：2 笔 Sandbox 交易（monthly / lifetime），2 条交易链绑定同一设备；服务端直接账本权益为 lifetime/active=true，非人工福利推导。没有新发起购买或写入模拟数据。
- 通知账本仍 0，尚未验证 Apple V2 通知/退款/续订，AppStore.sync 的通用网络报错也未宣称已修复；`APPLE_ENTITLEMENTS_ENABLED=false` 继续保留。下文接线时空表记录为历史，不代表本次检查结果。

- 地址：`https://www.wildgrassx.com/api/apple-verification-test`。这是网站现有 Vercel production target 上的 **Sandbox 专用接口**，不代表正式 Supabase 已部署权益同步。
- Node 24 + Apple SDK 3.1.0，完整验签及在线证书状态检查；Node 无 Supabase 管理密钥、无数据库写入权。Supabase 验证设备后将 JWS 通过 TLS 转发，Node 仅返回规范化元数据，原 RLS/幂等/撤销账本仍由 Supabase 维护。
- Vercel secret `LUCIDREAD_APPLE_TEST_RELAY_SECRET` 与测试 Supabase secret `APPLE_VERIFIER_RELAY_SECRET` 一致；测试 `APPLE_VERIFIER_URL` 固定为上述 HTTPS 地址。密钥只在本机 `~/.config/lucidread/apple-verifier-test-relay.json`（0600）及两端秘密配置中，不打印、不提交。env 文件同目录同权限，不公开。
- 客户端及 Apple Sandbox URL 无需修改；只部署测试 `purchase-sync`，保持 `APPLE_ALLOWED_ENVIRONMENTS=Sandbox` / `APPLE_ENTITLEMENTS_ENABLED=false`。不要执行全目录迁移，不部署 bookstore 或改正式项目。
- 首轮网站提交 `9a8347b` 仅包含接口/依赖/构建配置。Vercel TS 编译必须设置 `rewriteRelativeImportExtensions=true`，否则 Ready 后仍可能因 .ts 导入指向缺失文件而启动失败；需验证编译产物及线上函数调用，不以构建绿灯替代。
- 修正提交 `b00b6dc` 已发布，Vercel 部署 `dpl_8uBEp7hMccesC7eMbWr8JN2Jdqha` Ready。线上未认证 401、认证健康检查 200（Node 24 / Sandbox / certificate_runtime=true）、伪造签名 400。测试 Edge 转发入口已部署，未认证设备 401、伪造通知经两端调用后 400/invalid_signature；未改其他函数、数据库迁移或正式项目。
- 当前本地 18 项 Deno、4 项 Node、网站回归及 TypeScript/编译产物检查通过。接线后测试三张购买账本计数仍为 0，无模拟交易写入；真实 JWS/通知正向验证仍待用户重新打开 App 触发已有权益同步。无需重复购买，不能宣称已完成正向验证，开关继续 false。

- 23:38 新安全日志已确认真实客户端凭证在 `transaction_signature` 阶段遇到 SDK status=1 / cause_code=`ERR_NOT_IMPLEMENTED`。托管 Edge 的 Node/X509 兼容缺失使官方库无法验签，与 [上游问题 #761](https://github.com/supabase/edge-runtime/issues/761) 一致。本地 Deno 成功和伪造签名负向测试都不能证明托管运行时能处理真实证书链。
- 已修复错误分类：此服务器内部兼容错误返回服务不可用 503，而不是把合法客户标记为无效签名。14 项接口回归通过；仅部署测试函数，权益开关仍 false，真实验签仍未修复。计划保留 Supabase 身份/账本，并把官方库移到兼容的 Node 服务；部署新测试接口需要用户确认，不能为赶进度关闭证书链或 OCSP。
- 客户端“恢复购买失败，请确认网络后重试”由 AppStore.sync 异常触发，旧代码没有分类错误，尚不清楚实际 StoreKit 错误码；它不是服务端 HTTP 400 的直接弹窗。不要继续要求用户重复购买来诊断服务器问题。

- 后续真机测试：23:12–23:20 的浏览器函数 Logs 有 transactions/notifications HTTP 400，含 23:18:25 交易请求；不是没有请求到达。旧处理器未记录细分失败原因。测试服务已补不含敏感数据的诊断事件 `purchase_sync_rejected` / `apple_verification_rejected`，13 项回归通过，等待用户恢复购买触发新事件；不能因此宣称签名验证已通过或根因已修复。

- 仅测试项目 `txjgilxfwoxwplwrtgvj`：迁移 `20261210084838` 已记录，`purchase-sync` 为 ACTIVE/version 2。原 transfer(version 4)、analytics(version 5) 未替换，bookstore 函数及其迁移仍未部署。
- `APPLE_ALLOWED_ENVIRONMENTS=Sandbox`、`APPLE_ENTITLEMENTS_ENABLED=false` 已明确配置。
- 线上无认证和错误设备身份返回 401，伪造 Apple 通知返回 400/invalid_signature；三表 RLS 开启且匿名/普通登录角色无访问及 RPC 权限，三表计数均为 0，未写入模拟购买数据。11 项本地 purchase-sync 回归通过。
- 安全 advisor 与部署前一致，仅有既存的 Auth 泄露密码保护未开启警告；本次不调整 Auth。
- 测试库部署前已有业务表，但没有迁移历史表。因此以临时隔离目录仅放入本次迁移执行 db push，没有执行旧迁移、没有伪登记旧历史。后续必须先对账历史基线，不能对完整迁移目录直接 `db push --include-all`。
- 真实 Apple V2 投递、有效购买/恢复/退款仍待联调，不能以负向安全测试声称购买链路已验收。

## 权限模型

- StoreKit 本地验证继续决定原有阅读/听书权益。网络同步失败不撤销本地购买、不延长或重置三天试用，也不把成功购买显示为失败。
- 客户端只上传 `.verified` 的 Apple JWS。服务端使用 Apple 官方 `@apple/app-store-server-library@3.1.0` 和 Apple G2/G3 公共根证书验证签名、证书状态、Bundle ID、Apple ID、交易环境及产品类型。
- Bundle ID：`com.simplevoice.reader`；Apple ID：`6793768789`。产品 ID 保持 monthly、annual、lifetime 三个既有值。
- 八位传书码不是购买凭证或认证口令。使用现有设备 UUID + secret 认证，将已验签交易链关联到设备；运营查询仍可用传书码找到该设备。
- 恢复购买允许同一 Apple 购买在多台合法设备上恢复，不把交易强制独占绑定到第一台设备。不新增账号或硬件识别码。
- `lifetime-free` 继续是独立人工福利授权，不伪造 Apple 交易。

## 接口及存储

新 Edge Function：`purchase-sync`，网关 `verify_jwt=false`，由处理器执行设备认证或 Apple 通知签名验证。

| 方法/路径 | 输入与作用 |
| --- | --- |
| `POST /transactions` | 设备认证；`{"signed_transactions":["<Apple JWS>"]}`，每批 1–3 个，只接受三个已知产品；不接受 entitled/到期日/套餐等客户端结论 |
| `GET /entitlement` | 设备认证；返回服务器有效权益；未启用时 `active=false, verification_ready=false` |
| `POST /notifications` | Apple V2 回调；`{"signedPayload":"<Apple JWS>"}`；同时验证外层通知、内层交易及续订信息 |

私有表：`apple_verified_transactions`、`apple_device_purchase_bindings`、`apple_purchase_notifications`。RLS 开启，anon/authenticated 无表/RPC 权限，仅服务角色可用。只保存必要交易元数据，不保存原始 JWS、设备 secret 或通知全文，不接入可选 analytics。

同一交易只接受较新签名状态；退款/撤销在相同时间优先，旧凭证不能回滚新退款。订阅链按最近购买的续期交易判断，不因更早一期的退款撤销新一期。Apple notificationUUID 去重；有效宽限期只来自已验签续订信息。

书城 `/downloads` 仅接收 `catalog_book_id`，不再接收裸 transaction_id。服务端先查人工福利，再查已验证账本；客户端 bool 永不放行。

## 测试与正式隔离

| 项目 | 测试 | 正式 |
| --- | --- | --- |
| Supabase ref | `txjgilxfwoxwplwrtgvj` | `nzksxspznpkquybprqms` |
| 通知 URL | `https://txjgilxfwoxwplwrtgvj.supabase.co/functions/v1/purchase-sync/notifications` | `https://nzksxspznpkquybprqms.supabase.co/functions/v1/purchase-sync/notifications` |
| 默认 Apple 环境 | Sandbox | Production |

`APPLE_ALLOWED_ENVIRONMENTS` 为明确的逗号分隔白名单，仅允许 `Sandbox` / `Production`。Supabase 环境与 Apple 交易环境不是同一概念；生产 TestFlight/审核的 Sandbox 是否允许，需要单独配置并核验，不可因为 Release 就忽略 Apple 环境。

`APPLE_ENTITLEMENTS_ENABLED` 默认关闭。它控制 purchase-sync 查询及 bookstore 付费下载放行；关闭时仍可记录已验签交易和通知以便联调。两个函数必须使用相同白名单和开关。保留原五本免费额度及人工福利。

## 用户需要配置什么

1. 测试函数已部署，用户已在 App Store Connect 的 LucidRead → App 信息 → App Store 服务器通知中保存上表 Sandbox URL。用户当前编辑弹窗没有版本选择；不能根据 URL 或 Supabase 函数 version 2 推断 Apple 使用 V2，需实际接收 signedPayload 并验签确认。不要修改正式通知地址。
2. 用 Sandbox 账号或 TestFlight 完成月/年/永久购买及恢复测试，包含退款/撤销/过期。提供配置完成的确认即可，不在聊天发送 JWS、Apple 私钥、设备 secret 或支付信息。
3. 真实通知和交易联调通过后，才将测试 `APPLE_ENTITLEMENTS_ENABLED` 设为 `true`，验证第六本放行、退款后拒绝新书但同书既有下载权限仍保留。
4. 正式发布前另外授权生产迁移/函数部署，配置 Production V2 URL、Apple 环境白名单、隐私政策和必要访问限流，再启用生产开关。不能只修改 App Release 配置而假设服务端已经部署。

该验签路线不需要 In-App Purchase API 私钥。但**证书在线检查不等于查询购买是否已退款**。通知启用前发生的历史退款、通知长期丢失和历史对账，不能仅凭旧签名证明当前有效；必要时仍需 App Store Server API 密钥做补偿查询。未完成真实联调不得声称这一风险已解决，也不启用生产放行。

## 验证方式

- `deno test --allow-env --config supabase/functions/purchase-sync/deno.json supabase/functions/purchase-sync/`
- `deno test supabase/functions/bookstore/handler_test.ts supabase/functions/bookstore/backend_test.ts`
- `ledger_test.sql` 只能在隔离 PostgreSQL 中执行，先创建测试角色及最小 transfer_devices，再应用该迁移；脚本事务回滚。不能对正式数据库执行 fixture。
- 客户端 `AppleEntitlementSyncTests` 覆盖重试、成功去重、未知产品、在途交易不丢失、请求字段及设备认证。真实 Apple 正向凭证必须通过 Sandbox 联调，不能用伪签名测试替代。

官方参考：[Apple 服务端库](https://github.com/apple/app-store-server-library-node)、[Apple 根证书](https://www.apple.com/certificateauthority/)、[配置服务器通知](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/enter-server-urls-for-app-store-server-notifications/)。
