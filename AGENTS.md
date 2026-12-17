# LucidRead 项目基线与版本交付记忆

后续任何开发、重构、构建、部署或提审必须先阅读本文件。顶部为当前基线，后文保留历史交付记忆与不可回退约束；发布状态以顶部明确记录为准，历史测试通过不等于全部真机场景已验收。

## V1.2.1 已正式发布与 V1.3.0 开发起点（2026-12-17）

- 用户于 2026-12-17 确认 1.2.1 已正式发布；发布确认来源为用户。本次归档源码和素材，不重新构建、上传、发布服务或合并 main。正式提审构建为 1.2.1 (2026121602)，不是较早的 2026121601；构建号均不可复用。
- 2026-12-16 已通过 Connect 实际提交并观察到“正在等待审核”。英文名称、副标题、描述、关键词、视频、五张 iPhone 与三张 iPad 截图已应用；旧截图覆盖已移除。隐私申报已发布六类数据：其他用户内容、设备 ID、购买历史记录、产品交互、其他使用数据、其他诊断数据；按实际功能/分析用途、与身份关联、全部不用于追踪。不可再恢复为“未收集数据”。
- 发布档案见 `docs/version-planning/V1.2.1-production-release.md`，英文原始素材见 `output/app-store/v1.2.1/en-US/`。`v1.2.1` 标签固定本次归档提交；后续在 `codex/v1.3.0` 开发，不移动已发布标签，不把新需求直接写回 1.2.1。紧急修复从该标签创建独立维护分支并回合到开发分支。
- 正式后台 `https://www.wildgrassx.com/admin-production/`；正式传书 `https://www.wildgrassx.com/transfer`；正式 Supabase `nzksxspznpkquybprqms`。测试后台 `/admin` 与测试项目 `txjgilxfwoxwplwrtgvj` 保持独立。生产 Apple 付费下载开关已开启，不能按历史记录误关或放宽验签。
- 正式发布不等于补齐全部测试：真实付费第六本、续订、退款、恢复与长期后台/功耗仍须专项回归；第三方原生 dSYM、地区版权边界等既有残余风险保留。V1.3.0 尚无功能范围，本次仅建立分支和规划入口，不改 App 版本号或创建新构建号。

## V1.2.1 生产付费下载放行已开启（2026-12-16）

- 用户明确要求开启付费下载开关，覆盖此前保持关闭的操作要求。生产 nzksxspznpkquybprqms 已设置 APPLE_ENTITLEMENTS_ENABLED=true；仅基于设备绑定、Apple Production 已验签账本权益放行超过五本的书城下载，保留既有 lifetime-free 福利流程。未更改五本额度、设备认证、私有下载、测试环境或商店价格。
- bookstore/purchase backend 定向九项测试通过；线上未认证 entitlement 仍返回 401。真实用户付费第六本、续订、退款及恢复尚未端到端验收，不宣称随开关开启自动通过。生产验签仅允许 Production，TestFlight/Sandbox 不应被算作正式付费权益。

## V1.2.1 正式环境构建已上传（2026-12-16，2026121601）

- 用户要求完成正式版本构建上传。1.2.1 (2026121601) 显式 LUCIDREAD_SERVICE_ENVIRONMENT=production 设备归档，包内 Info.plist 回读 production；正式书城/传书/统计/购买同步使用正式 ref。2026-12-16 北京时间 19:03:34 Xcode 返回 Upload succeeded / EXPORT SUCCEEDED，已开始 Apple processing。未监控后续 TestFlight、未提交审核或正式发布，构建号不得复用。
- 归档 build/LucidRead-1.2.1-production-2026121601-signed.xcarchive。只在副本按 vtool 对齐 onnxruntime MinimumOSVersion=15.0 与 iPhoneOS 平台，原签名身份重签框架/App，entitlements 一致，codesign deep/strict 及 production/piper-fp16 两个校验工具通过。设备 App 172,416,446 bytes，不是商店下载大小。
- 上传有 SherpaOnnxC 与 onnxruntime 预编译框架缺 dSYM 警告，未阻断上传，第三方原生崩溃符号化仍有限制。三款 FP16 音色保留，未增加有损压缩。服务器 APPLE_ENTITLEMENTS_ENABLED=false 不变，真实购买/续订/退款验收未因本次上传自动完成。p8key 未跟踪、未打包。

## V1.2.1 Production Apple TEST 通知验签通过（2026-12-16）

- 用户将内购密钥和 Issuer ID 文档放入本地 p8key。已将 /p8key/ 加入 .gitignore，核对 EC P-256 私钥、Key ID 和文档配置一致；不输出或提交私钥、Issuer ID、JWT、测试令牌或 signedPayload。
- 通过 Apple 官方 SDK Production requestTestNotification 发起一次真实 TEST。首次立即查询返回 4040008（尚未就绪），沿用同令牌查询得到 sendAttemptResult=SUCCESS。生产通知表回查记录 environment=Production、notification_type=TEST、received_at=2026-12-16 10:54:56.830987+00（北京时间 18:54:56）。
- 这证明 Apple→生产通知入口→Node 官方验签→生产账本链路通过，不等于月付/年付/永久真实交易同步、续订/退款/恢复均已验收。APPLE_ENTITLEMENTS_ENABLED=false 再次明确写入生产，未开启付费第六本放行。密钥仅本地使用，未上传到 Node/Supabase；临时测试令牌已清理。

## V1.2.1 Production 验签服务已部署（2026-12-16，真实 Apple 通知待验收）

- 用户已配置生产 Apple 通知 URL，授权部署并要求验证前保持付费开关关闭。独立 Node /api/apple-verification-production 使用 Apple SDK、Production、固定 bundle/App ID 和独立生产 relay secret；Supabase purchase-sync v1 已部署，只允许生产 ref+Production 配对。测试 ref+Sandbox 配对不改，禁止跨环境 endpoint/返回值。
- 网站 main 仅发布 355b21e（生产 API 和 Vercel duration 配置），未合并 App 分支。Vercel Node 24 线上认证 health=200/Production/certificate_runtime=true；未认证=401；伪签名=400/invalid_signature。生产 Supabase 通知入口伪签名经中继返回 400/invalid_signature；不是 404/503。
- APPLE_ENTITLEMENTS_ENABLED=false 明确写入生产配置，未给任何真实设备新增权益。生产 apple_purchase_notifications 回查仍为 0，不能声称收到真实 Apple signedPayload 或通过 TEST/续订/退款验收。需 In-App Purchase API key 主动触发官方 TEST（或等待真实生产事件）；不得使用 TestFlight Sandbox 交易冒充 Production。
- Deno 接口/策略/环境隔离 16 项通过；指定 deno config 的 SDK 4 项通过，网站 Node 4 项及完整回归通过，TypeScript noEmit 通过。首次全量 Deno 未指定 config 依赖解析失败，已指定配置复跑相关 SDK 测试。服务间密钥不进入 Git/聊天；临时副本已清理。

## V1.2.1 123 本 F2 生产书城已发布（2026-12-16）

- 用户在了解美国依据与地域未校验后，明确决定全部发布其选定公版书。以用户发行决定生成独立 output/book-catalog-v1.2.1-production-approved/catalog.json 及逐书元数据；rights.review_status=approved 表示用户发布批准，不是助手独立全球法律审核。保留 US、global_distribution_approved=false、来源许可及 PG #164 包装复核残余事项，原草稿和 EPUB 不改。
- 生产 nzksxspznpkquybprqms 发布目录版本 2026-12-16-f2-123-production：123 本、369 个资源，EPUB 98,658,136 bytes，所有文件上传后 SHA 回读通过。先前串行任务安全停止于资源上传阶段，改为最多四路并发后续跑复用相同资源，全部验证后才提交书目/current.json。
- 正式目录 https://nzksxspznpkquybprqms.supabase.co/storage/v1/object/public/book-catalog-assets/catalog/current.json 返回 200、123 个唯一 ID；catalog_items 总数/可用均为 123。首本缩略图 200，私有 EPUB 公共路径 400。原测试 120 本目录及 F1 地址不变，未迁移已有用户阅读进度。
- 发布工具上限显式更新 120→123，124 拒绝及既有检查共四项通过；新增 --catalog-version，避免 F2 误标 F1。未开启 Apple 付费第六本放行、未配置 Production 验签、未上传生产客户端、未提审；当前 Connect 包仍为 test。不得以书城资源发布推断整版上线或全球权利已验证。

## V1.2.1 123 本发行证据核验（2026-12-16，未批准全球分发）

- 用户要求执行逐书审核。新增只读 tools/book-catalog/audit_release_rights.py，123 本全量运行：122 本固定源归档/许可一致性、产物 SHA、书名和来源许可链接检查通过；PG #164 海底两万里列单独人工复核。证据通过不是独立版权法律结论，不自动把 rights 改 approved。
- 清单 docs/book-catalog/release-review-2026-12-16/{README.md,evidence.csv,evidence.json}。来源/EPUB/元数据及草稿标记未改，未上传资源。美国依据不能扩展全球；当前服务端未做地域控制，需要明确美国限定或分地区策略。生产发布工具还有最多 120 本契约限制，123 本发布前需显式修改及测试，不能绕过。

## V1.2.1 生产基础服务发布（2026-12-16，部分完成，未具备提审条件）

- 用户授权继续正式环境发布。生产 ref 为 nzksxspznpkquybprqms。已在独立临时目录读取生产迁移历史，未使用全量 db push。直连 dry-run 两次停在登录阶段，终止后改用管理 API：四条迁移先在事务内验证并回滚，再事务提交，逐条回查历史成功。
- 新增迁移 20261210084838、20261211003000、20261211003100、20261212004000；九张 Apple/catalog 表均开启 RLS，anon/authenticated SELECT 拒绝；book-catalog 私有，book-catalog-assets 公开。未写模拟购买或下载数据，未改传书/福利/统计旧表和数据。
- 正式 bookstore 函数 v1 已部署，未认证下载请求实测 401/invalid_device_auth；生产管理员沿用既有 UUID，正式强制 MFA。部署使用 --use-api 避免项目冒号路径的 Docker 挂载错误。
- 网站 main 单独发布 e8f4317，仅九个后台/政策相关文件，未合并 App 分支。独立副本 npm test/build 通过，正式 https://www.wildgrassx.com/admin-production/ 已回读 EPUB 下载入口。没有登录管理员或验收真实下载数据。
- 仍阻断发布：123 本 F2 生产导出拒绝（draft、逐书权利未 approved），未擅自改审核标志、未上传书籍；purchase-sync 仍限测试 Sandbox，未部署到生产或开启 APPLE_ENTITLEMENTS_ENABLED。最新 Connect 包 1.2.1 (2026121502) 为 test，生产客户端尚未归档上传。本次不得表述为整版正式上线、提审完成或正式购买已验收。

## V1.2.1 英文长句及混排（2026-12-14，本地源码，未上传）

- 在英文书 Piper 路径中保留原始句子和 Locator，合成按句内标点和文字系统拆分，英文每段上限 15 个空白分隔词或 128 字符，非拉丁片段最多 44 字符。起播阈值从 3 秒调整为 1.3 秒可播放音频，不是实测首响延迟。原 12 秒前瞻软上限不变。
- 覆盖此前非拉丁片段直接停止策略。Piper 不支持或合成失败的片段由 Apple AVSpeechSynthesizer.write 输出 PCM，转换至 22050 Hz 单声道，进入同一播放队列；后续英文仍使用原选音色。拉丁字母外语引文继续英文近似发音。没有可用语音或双方失败时保留明确错误，不能静默跳过。系统独立朗读路径未改。
- 模拟器全套 439 通过、2 跳过、0 失败（/tmp/LRBookFix7.xcresult）。含真实中文系统合成、混排顺序与定位、切章迟到回调、长句及旧样书测试。真机首响、听感、锁屏、功耗尚待核对，未替换已上传构建。

## V1.2.1 旧样书及英文引文修正（2026-12-14，本地源码，未上传）

- 截图对应 Alice E / Middlemarch F 比较样书：版本标记在 OPF，非测试环境开关。新导入和读取已存 EPUB 时仅清除已知 B-F 末尾标记，不改写文件和数据库。F1/F2 各 123 本本地 OPF 无标记，spine 资源存在，书末均有 publication-notes.xhtml#source 目录项。
- 将生成的出版说明与章节导航区分，保留手动访问和正文入口。旧标记样书保存位置在该末页时重开定位正文，不批量迁移用户进度。Alice E 截图对应末页，未复现从第一页自然翻页直接跳末页的路径。
- Middlemarch 第二章西班牙语题引触发三音色报错已复现。英文书嵌入拉丁字母引文按英文近似发音，保留原文和 Locator，不解除非拉丁文字保护。不改系统合成引擎。
- 本地模拟器测试使用 TEST_RUNNER_PIPER_CATALOG_ROOT 指向 output/book-catalog-v1.2.0。434 通过、2 跳过（/tmp/LRBookFix3.xcresult），含两本三音色实际往返切章及旧位置恢复；新增 Alice E 实际分页到第一章单测另 1 通过（/tmp/LRBookFix4.xcresult）。非全库真机验收，未更改已上传构建。

## V1.2.1 主工程三音色 FP16（2026-12-13，测试环境，已上传 2026121301）

- 北京时间 2026-12-13 23:40:07，Xcode ContentDelivery 日志核对 `1.2.1 (2026121301)`、`UPLOAD SUCCEEDED with no errors` 及 `Upload State: PROCESSING`。普通 App Store Connect 上传，非仅限内部测试；此构建号不可复用。未确认后续 Apple 处理或 TestFlight 可用状态，未提交审核或发布。

- 用户确认试听与模型商用依据，要求三款直接接入 1.2.1 主工程并普通 Connect 上传供真机测试，覆盖历史仅模拟器/系统语音限制。未授权提交审核、正式发布、切生产或合并 main。无需新增许可页面；保留随包的第三方声明、来源、模型卡片与源码获取信息。
- `PureVoice.xcodeproj` 现链接固定 Sherpa 2.0.4 / ORT 1.28.2；新工作区先执行 `node tools/prepare-piper-local-development.mjs --reader` 准备 `.piper-local/PiperEnglish`。只复制该目录，不提交或打包上游缓存、旧 Lab 词典或 FP32 原文件。设备包不允许使用本地比较工程标记或环境变量。英文新装/重置默认 Kristin；原有音色和书籍覆盖偏好不改，中文和未知语言用系统。主工程测试 432 通过、2 项跳过；工具 5 项通过。
- 本次 `1.2.1 (2026121301)` 以 `LUCIDREAD_SERVICE_ENVIRONMENT=test` 归档，未改 Release 默认 production。原始归档中 Xcode 为静态 onnxruntime.framework 生成的 iOS 二进制 minos 15.0，而 plist 为 13.0 且缺平台。只在归档副本按 vtool 结果对齐该框架 MinimumOSVersion=15.0、CFBundleSupportedPlatforms=[iPhoneOS]，使用原签名身份依次重签框架和 App，验证 App entitlements 未变。未来归档按实际值复核，不关闭最低系统版本校验。
- `build/LucidRead-1.2.1-test-2026121301-signed.xcarchive` 通过 `node tools/validate-archive.mjs <archive> test piper-fp16`、`node tools/validate-system-speech-app.mjs <app> test piper-fp16` 和 codesign deep/strict。归档设备 App 172,362,792 bytes，不是商店下载大小。真机切换音色/切章/后台、VoiceOver、功耗仍待验收，未改服务端。

## V1.2.1 三音色 FP16 试听（2026-12-13，待用户试听，不发布）

- 用户选定三款全部内置、先测 FP16 存储。仅隔离模拟器 `PureVoice-PiperFP16.xcodeproj`（LucidRead FP16，test，Debug）内置三模型、共享词表、英文词典及许可材料。既有 `PureVoice-PiperLocal.xcodeproj` 仍用外部原始权重；`PureVoice.xcodeproj` 正常构建仍只提供系统声音。不要把试听决定当成发布授权。
- 试听版新装或重置后，英文书默认 Kristin，听书首屏优先 Kristin、John、LJSpeech，保留已存选择。非英文或无法确定语言使用系统，TXT 限量识别原文而非采用转换器的合成语言标记。书籍和朗读进度结构不变。
- 原始三模型 241,262,153 bytes，FP16 存储 122,464,929 bytes；不是全程半精度推理。模拟器音频可生成不代表听感、耗电、内存或真机验收。用户试听、设备依赖和许可分发检查通过前不解除设备/发布限制，不上传 Connect。详见 `docs/version-planning/PIPER-local-development.md` 和版本开发状态。

## V1.2.1 Piper 英文前端更新（2026-12-13，隔离模拟器）

- 本节覆盖下文旧词典与数字/OOV 拒绝策略。阅读器使用固定 CMUdict 74790861、独立 ARPAbet/IPA 映射和英文规范化，直接传 Sherpa phonemeCodepoints。旧词典、en_list、eSpeak 数据/代码不进入此路径；原 Lab 独立保留。生词先查词形与专名，再按规则近似或拼读；不承诺同形异音和专名全部准确。保留非拉丁文字明确停止提示，不静默切系统语音。
- 只对 Piper 的 TXT 来源处理原转换器自动生成的中文元数据和占位 h1；不改系统服务、TXT 转换、Book.position 或 EPUB 原文。长句合成分段共用原句 Locator。修正同句暂停恢复状态。仅本地生成工程有三音色，使用 `node tools/prepare-piper-local-development.mjs --simulator-only` 后运行生成工程 Debug scheme；仅点击图标冷启动无环境变量时会回到系统声音。
- 原生 E 21 项全部通过，四本 StarterF2 全文 20,118 个 Readium 片段通过前端；309,222 规范化词次中 1,600 规则推读、425 拼读（含缩写），并非音质准确率。每本抽样实际合成两段，另覆盖 TXT 和 John 2x 真播放器的 Pride 中章连续片段与暂停恢复。首次英文 TXT 占位标题未正确排除，按 Readium 的实际 CSS 标识修正并复测。普通工程 Debug 424 通过、2 项原有诊断跳过；详见 `docs/version-planning/V1.2.1-development-status.md`。
- 固定 HF 787e2bde 权重、配置及 token 表；旧 John 与该 revision 字节不符，受控入口改用同名同档上游原文件追加元数据重建，未改 Lab。18 份许可与两套 Eigen 源码归档已校验；`node tools/piper/source-kit.mjs` 生成本地审查包。证据见 `docs/version-planning/V1.2.1-piper-license-audit.md` 顶部。**不得自动解除设备/发布限制**：尚需实际设备依赖/补丁与来源对账、随附声明和对应源码交付、地区复核及真机验收。不改线上服务，不自动上传 Connect。

## V1.2.1 首轮本地实现（2026-12-13，未部署或分发）

- 已实现 EPUB 下载业务统计本地源码：`20261212004000_catalog_download_statistics.sql` 在服务器收到完成回执时事务聚合，按 UTC/书目/版本提供首次授权与客户端确认入库次数；不把签发 URL、历史 created_at 或 CDN 带宽当完成量。聚合不带设备身份，不联结 analytics/购买/传书账本，原五本下载权限与付费开关不改。
- App 新增独立 Core Data 完成回执，与 Book/binding/ready 同事务提交，删书仍保留待确认回执；启动、前台、入库单飞触发，每轮最多 16 项、指数退避，无后台轮询，不因上报失败阻止阅读。只对 complete 接口的精确 404/409 业务错误终止重试；保留旧 V1.2.0/legacy SQLite 推断迁移，不虚构历史回执。设备时钟大幅前跳可能提前触发本地 30 天淘汰，仍是统计完整性的低优先级限制，不影响书籍或额度。
- 共用后台新增 EPUB 下载页、日期/书名作者/版本筛选、趋势、排行与分页；分页使用已确认查询快照，避免未应用筛选跳到空页。新 bookstore 管理端点复用管理员 UUID 白名单，正式始终要求 AAL2；不会通过 query 参数切环境。两轮审查发现的过期取消、快速分页和跨标签旧数据问题已修正。
- Piper 服务已接原 SpeechService/Readium Locator，句级位置按实际播放时钟发布，保持唯一章节索引与进度；串行单模型、3 秒启动/12 秒软缓存加最多一句、采样级暂停、TimePitch 调速及 generation 隔离。首句前 nil Locator、选择器暂停/恢复、同 Piper 换音色、空内容 EOF 均有专项回归。设置与听书选择器共用可用音色列表，不改旧用户系统默认。
- **当前只能受控本地模拟器实验，不能上传 Piper 包**。正式工程仍不含 Sherpa 原生依赖/模型；忽略 Git 的 `PureVoice-PiperLocal.xcodeproj` 由脚本生成，独立 bundle `com.simplevoice.reader.piperlocal`/显示名 `LucidRead Piper Local`，仅 Debug 模拟器可从外部 SHA 校验目录加载三音色。能力校验拒绝模型/词典复制、未知原生框架或设备/Release 借用本地能力。
- 训练者对三种原模型有 public-domain 声明，但精确转换链/地域复核仍需归档；实际词典含 CMUDict/en_list/compounds，完整分发来源链未清，且缺 her/or 等常见条目。当前适配器对数字、非 ASCII 字母、OOV 明确停止，请用户选择系统音色，不静默漏词。Sherpa/ORT 传递 NOTICE 与 Eigen MPL 对应源码获取材料也未装配。审计 `docs/version-planning/V1.2.1-piper-license-audit.md`；不能只把开关关闭就把未清资源打包。
- 完整 Debug C：423 通过、2 项 opt-in 诊断跳过、0 失败；原生 C：16/16 无跳过，含三音色真实合成、真实 EPUB/TXT 句子/章节来源和恢复。默认工程 test/system-only Release 模拟器构建及实验入口缺失检查通过，保留 iOS 15；无嵌入动态 framework，`.app` 55,072,027 bytes 不是商店大小或设备归档。证据 `/tmp/LucidRead-V121-{Debug,Native}-Final-C.xcresult`。
- 数据库 14 项、Deno 19 项、网站完整构建与回归、后台 MFA/环境隔离、能力工具 3 项、隐私清单 2 项通过；桌面/手机浏览器使用本地拦截 fixture 检查并退出，无 fixture 写库。实绩与首次环境性失败记录于 `docs/version-planning/V1.2.1-development-status.md`。既有 UTI/QoS/XCTest 警告未解决；真机后台/耗电/内存/旁白与完整英文前端尚未验收。
- 没有远端迁移/函数/网站部署、Git 提交/推送、归档、Connect 上传、提审或生产修改。测试与正式地址仍沿用下方基线；`APPLE_ENTITLEMENTS_ENABLED` 不自动开启。1.2.1 仅本地元数据 `2026121202`，不可假称已上传。

## V1.2.1 初始开发基线（2026-12-12）

- 用户确认 1.2.0 尚未正式发布，直接进入 1.2.1 开发；当前分支 `codex/v1.2.1`，从 `codex/v1.2.0` 的 `d6417ab` 创建，并保留未提交的 1.2.0 后续改动及 Piper Lab。没有自动提交/tag/推送/合并 main；该 commit 不是完整上传包源码快照，不得假称最新所有改动已入 Git。1.2.0 最近测试上传仍为 2026121201，归档及旧分支保留。
- 仅两项新增基线：① 将 Piper 英文离线语音接入原阅读器，预置 Kristin/John/LJSpeech 三音色，保留系统声音、既有默认设置、句级跟随和原 Locator/章节/唯一阅读进度，补采样级暂停继续及后台控制；② 后台 EPUB 下载业务聚合统计，含日期/逐书/排行，严格区分授权与客户端确认入库，不统计本地导入/传书/包内书初始化。
- 此授权覆盖历史“系统语音唯一”的禁止接入条款，但仅限本方案的受控开发；不授权跳过模型/实际词典/依赖分发许可、真机后台/耗电/内存/旁白及 TXT/EPUB 验收。许可未清楚前不得把三模型放进待分发包，即使开关关闭。系统默认路径不退化，不引入第二套持久进度、不提高 iOS 15 最低版本；Demo 代码和测试不等于产品接入完成。
- 下载统计需先修现有 `try? authorizer.finish` 回执漏数，持久化幂等重试不阻断已入库阅读；票据清理前事务聚合，不把签发 URL、created_at 或网络失败当成功完成。只向后台返回不带设备身份的业务汇总，不联结 analytics/购买/传书身份。RLS/service-only、管理员白名单、正式 AAL2/MFA 和测试/生产隔离不放宽。
- 开发元数据改为 `1.2.1 (2026121202)` 本地预留，尚无本版归档/上传/部署；后续构建重新核对唯一号。继续测试环境联调/显式 test 归档，Release 默认 production 不改，付费下载开关不自动开。正式发布、服务部署和网站 main 发布均另行授权。
- 规格 `docs/version-planning/V1.2.1.md`，实绩 `V1.2.1-development-status.md`。目前只完成分支/需求/版本元数据建立与现状审查，Piper 产品接入、后台统计代码/部署/真机验收尚未完成。

## 独立 Piper Lab 实验（2026-12-12，后续受控产品接入见 V1.2.1 基线）

- 再次扩展：2000 词按原段落分成 10 章，新增选章、上一章/下一章/下一句与首末禁用；下一句以播放器时间线位置为准，不用预合成位置，章末下一句可跨到下章，全文末禁用。播放中切换会作废旧 generation、清 PCM 队列并自动续播；停止时只选位置。模型同音色继续常驻，不能把旧推理结果或回调调入新位置。50ms 播放期位置采样仅变化时发布，不是逐字/声学对齐。报告 schema 2 记录切换来源和章句位置。17 项测试通过 `/tmp/PiperLab-Chapters-Final.xcresult`，含快速切换与迟到结果隔离；设备 Release 编译、模拟器 Release 构建及 DeviceHub 更新安装完成。仍有 QoS 警告、真机实际切换听感/延迟待验收；正式 App/后端不变。
- 后续按用户要求新增原创 2000 英文词长文（含标题，分句不丢词），完整单次读完，不受 1/5/30 分钟计时限制；新增 John medium 男声与 LJSpeech high 女声，共三种音色，切换前卸载上一模型。SHA/来源纳入独立 manifest。12 项回归通过 `/tmp/PiperLab-Three-Voices-Long.xcresult`，含整篇实际合成及三音色切换；最后停止状态校验另两项通过。最终 Release 设备编译/模拟器构建通过并更新安装 DeviceHub。三模型未压缩设备 .app 289,521,777 bytes，仅独立实验，不进入 LucidRead；下文 112 MB 为初版单音色历史数据。真机音质及长时间性能仍未验收。
- 用户明确授权独立 Demo，作为历史“系统语音唯一”约束的实验性例外，仅限 `prototypes/PiperLab/`；正式 PureVoice 语音、工程依赖、发布配置和后端不变，不能据此恢复产品中的 ONNX/Kokoro 或直接并入正式 App。
- 独立 Xcode 工程、bundle `com.simplevoice.piperlab`，固定 sherpa-onnx 2.0.4 / ONNX Runtime 1.28.2，选 Piper Kristin medium 英语女声；模型卡标注 LibriVox 公有领域素材。采用词典前端，不提取模型压缩包内旧 eSpeak 数据。模型/token/词典 SHA 固定，下载资源忽略 Git；完整词典/模型商用分发许可审查仍待完成。
- 支持音质/极短句/长短混合语料、1x/2x、1/5/30 分钟、仅合成测试、Apple 系统默认声音对照、停止、卸载引擎和本地 JSON/首段 WAV 导出。串行后台合成、3 秒可播放启动缓存、12 秒软缓存上限加最多一段；2x 是 1x 生成加 TimePitch 播放，不混算 RTF。无网络统计、购买或 Supabase 接入。
- 9 项测试通过 `/tmp/PiperLab-Final-Tests.xcresult`，含真实合成、2x 短句队列、停止迟到回调和断流时钟校准；iOS 设备 Release 编译及模拟器 Release 构建通过。独立 Demo 已安装 DeviceHub。Release 模拟器 12 短句冒烟完成、调度断流 0；模拟器使用 Mac CPU，不构成 iPhone 性能、音质或后台验收。
- 未压缩设备 .app 为 112,107,510 bytes，模型 63,531,507 bytes、词典 6,305,773 bytes；不等于商店下载大小。保留一次播放测试 QoS 优先级反转警告，根因未确认；真机音质、30 分钟 2x、锁屏、耗电/热状态及词典覆盖仍待验收。说明与已知限制见 `prototypes/PiperLab/README.md`、`VALIDATION.md`，无 Connect 上传。

## V1.2.0 F2 内置书测试构建（2026-12-12，已上传 2026121201）

- 用户确认模拟器 EPUB 效果并要求测试环境构建；`1.2.0 (2026121201)` 于北京时间 2026-12-12 16:44 上传 App Store Connect，xcodebuild 返回 `Upload succeeded` / `EXPORT SUCCEEDED`。未监控后续处理、未提审或发布；此构建号不得复用。
- 归档 `build/LucidRead-1.2.0-test-2026121201.xcarchive` 显式使用 `LUCIDREAD_SERVICE_ENVIRONMENT=test`，工程 Release 默认 production 未改。通过 test/system-only、框架最低版本、codesign deep/strict、Release 无模拟器测试入口检查；包内四本 F2 逐字节一致，共 1,426,682 bytes，没有旧审核样书及欧·亨利合集。隐私/环境产物工具 4 项回归通过。
- 本包包含最新书城布局、四本本地初始化及系统删除确认。用户已在 DeviceHub 查看四本 F2 效果；不等于完整真机读听/VoiceOver 或 Apple 通知验收。未部署远端 123 本 F2、未改服务器付费下载开关、未改正式服务或代填 Connect 隐私问卷。

## 书架系统删除确认与 DeviceHub 安装（2026-12-12，后续已随 2026121201 上传）

- 书架长按及旁白删除操作共用原生 SwiftUI alert，保留取消/破坏性删除按钮和书名说明，移除自定义 DeleteBookSheet；取消不删书，确认后才调用原 LibraryViewModel 删除流程。
- 定向 UI 测试验证原生弹窗、取消保留、确认删除通过，证据 `/tmp/LucidRead-System-Delete-Alert-Final.xcresult`。首轮因 iOS 系统重复暴露按钮节点导致测试匹配不唯一，改为 firstMatch 后重跑通过，非删除逻辑失败。
- Debug 测试环境/system-only 产物已安装并启动于 DeviceHub 的 iPhone 17 Pro（iOS 26.5，C7E52E27-312B-4400-95BF-DF159B8C1C98），保留原应用数据；包含四本包内 F2，但已初始化的旧书架不会自动补入。没有上传 Connect。

## 安装包内置四本 F2（2026-12-12，源码已改，未上传）

- 用户明确“内置”指随安装包分发，不是安装后联网下载。采用 The Adventures of Sherlock Holmes、Pride and Prejudice、The Great Gatsby、The Time Machine 四本 F2，位于 `PureVoice/Resources/BundledBooks/StarterF2/`，EPUB 合计 1,426,682 bytes（约 1.43 MB，不等于商店下载增量）。欧·亨利完整 Short Fiction 合集因体积暂不内置，The Gift of the Magi 单篇也未另行制作。
- Xcode 资源引用改为 StarterF2 文件夹，旧 pg79182 审核样书文件保留在源码但不再随包打入。首次空书架仅从本地包资源初始化，固定书籍 ID、逐本检查点支持中断续装；保留旧初始化标记，不给已有用户重新添加或替换书籍，不迁移原进度。删除内置书后不自动补回；不重置三天试用，不占用书城下载授权额度。
- 本地书城身份识别补充这四本精确 F2 SHA，仅用于关联已有本地 Book/进度，不改变远端目录、下载授权或已发布 F1 地址。F2 源文件及原始备份未改，未部署服务或上传 Connect。
- 9 项定向测试通过：包内四本 SHA/封面/首末章节、真实本地初始化及重复调用、中断续装、既有书架保护等，证据 `/tmp/LucidRead-F2-Starter-Four-Final.xcresult`。首轮测试错误地把未导入 EPUB 的旁置 coverURL 当内嵌封面检查，已改用 Readium cover API 后重跑通过；未改写封面或以跳过测试规避。真机读听/VoiceOver 尚未验收。
- Release 测试环境模拟器构建成功；产物回读核对仅含四本 StarterF2、共 1,426,682 bytes、与源副本逐字节相同，无旧审核样书及 Short Fiction 合集。不是设备签名归档或 Connect 上传。

## 书库 F2 封面首页与附页清理（2026-12-12，本地完成，未发布）

- 全部 123 本新版本在 `output/book-catalog-v1.2.0/books/<id>/f2/`，目录为 `docs/book-catalog/catalog-us-123-f2.json`。原根目录 F1、原始备份、封面大图/缩略图及已部署测试目录均保留；不自动替换用户在读版本或迁移进度。
- 每本阅读顺序前新增一个完整等比封面页，与 cover-image 复用同张压缩 JPEG，最高 800×1200、单张不超过 180 KiB；屏幕比例不同允许留边。删除 122 本不参与阅读但仍在包内的旧推广 Imprint，以及被替代的旧扉页/未引用旧封面 SVG，共 685 资源；正文、诗歌、注释、插图、CSS 和原目录字节不变。简短来源/许可仍在书末，不删除必要许可或给 PG 书套用 CC0。
- 123 本 EPUBCheck 零错误零警告，42 项工具回归通过，492 项 F1/原书/封面主图 SHA 保留检查通过；总 EPUB 287.3 MB → 98.7 MB。F2 简声真机分页/滚动、VoiceOver/朗读尚未验收，格式通过不代表真机通过。
- 导出器识别独立 `/f2/` 资源路径并保留原版/F1/F2 三份身份；123 本 runtime test/draft 只读导出通过，未上传或部署。不得将 F2 写回已发布 `/f1/`，不得把本次视为生产或 Connect 发布。报告 `docs/book-catalog/f2-cover-and-cleanup-2026-12-12.md`。

## 书库新增三本（2026-12-11，本地完成，未发布）

- 用户推荐 16 项已逐项核对：13 项原目录已有作品或合集内容，新增 The Great Gatsby、Dubliners、Twenty Thousand Leagues under the Sea（Mercier 历史英译），本地扩展 123 本。新书 ID 为 se-a9c0d51bd736d156、se-dfce375d134139d9、se-pg-164-mercier-1872；se- 是当前接口兼容前缀，PG 来源资料不得改称 Standard Ebooks。
- 三本已完成 F EPUB、新 AI 封面/主图/缩略图/简介和来源备份，EPUBCheck 零警告零错误；海底两万里保留 46 章、两部分、12 插图，原 HTML 与下载 EPUB 正文一致，历史译本自身有删节，未采用现代译文。美国优先，原包许可单独归档，不给 PG 来源套用 SE/CC0。
- 当前扩展目录是 docs/book-catalog/catalog-us-123.json；原 catalog-us-120.json、原 120 本文件及已部署测试目录不变。123 本 runtime test/draft 只读导出已通过，没有部署、迁移、改 App 或启用付费开关；新增三本真机读听/VoiceOver 未验收。资料与核对见 docs/book-catalog/supplement-2026-12-11.md。

## V1.2.0 书城布局调整（2026-12-11，源码已改，未再次上传）

- 用户要求首页分类图标+文字四列两行、分类最多两行省略；Bookstore 改为固定 inline 标题。分类顺序仍取运行时目录，完整名称保留在 VoiceOver 标签，使用 iOS 15 可用系统图标。
- 书城两列卡片为书名固定两行、作者固定一行，按当前应用字体的实际行高保留空间，不固定死字号或改变原书架三列布局。详情封面由 100x150 调为 110x165，标题 title2 改为 title3，文件大小/词数同排。
- 阅读百分比不再在作者下方单列，改为封面右下角半透明圆角徽标，只显示百分数，按当前字体的 `100%` 固定预留宽度；整行卡片顶对齐。未开始为 0%、可靠完成为 100%，仅有章节级位置时不伪造整书百分比；完整状态继续放在卡片旁白标签。单个取消下载按钮居中，失败/中断时保留重试与取消左右排列。这些后续调整尚未上传 Connect。
- 列表继续使用已发布的 280x420 独立缩略图（Pride 样本约 40 KB）；详情先展示缓存缩略图再加载大图，封面缓存合并同 URL 在途请求，保留原磁盘/内存上限。未改写或重发线上图片，不宣称已量化改善冷网络耗时。
- 定向 UI 最终两项通过，包含分类同排/滚动标题固定、搜索/详情/返回；额外首页截图用例也通过并检查分类与卡片截图。证据 `/tmp/LucidReadBookstore-Tiles-Final.xcresult`、`/tmp/LucidReadBookstore-Tiles-Home.xcresult`。新布局尚未重新做完整双语四字号/真机 VoiceOver 矩阵，不属于已上传的 2026121101 包。

## V1.2.0 完整书城测试构建（2026-12-11，已上传 2026121101）

- 用户要求构建到 Connect；`1.2.0 (2026121101)` 于 2026-12-11 21:29 上传成功，xcodebuild 返回 `Upload succeeded` / `EXPORT SUCCEEDED`。包含完整书城与 120 本测试目录接入；未查询后续 Apple 处理、未提交审核或发布，此构建号不能复用。
- 归档 `build/LucidRead-1.2.0-test-2026121101.xcarchive` 显式使用 `LUCIDREAD_SERVICE_ENVIRONMENT=test`，Release 默认 production 未改。通过 test/system-only、框架最低版本、codesign deep/strict 和无模拟器测试入口检查；真机归档 .app 22,648,081 bytes，不等同商店下载大小。
- 付费第六本开关未开启，生产服务未改；五本真机读听、30 分钟后台、VoiceOver、Apple 年付/续订/退款/V2 通知仍待 TestFlight 验收。政策源码与包内声明已更新，但线上政策/Connect 隐私问卷仍待发布前核对；本次上传不是这些验收完成的证明。

## V1.2.0 完整书城执行中（2026-12-11，尚未最终验收）

- 用户要求按计划全部开发并验收，当前继续在 `codex/v1.2.0` 实施，不合并 main、不擅自发布生产书城。已接入四标签、首页/分类/搜索、独立全屏详情、完整分段简介、原书架三列下载占位、后台 URLSession 调度、目录/封面缓存、精确 SHA 旧书关联及共用 ReadingPosition 投影。源码接入不等于整版完成；具体剩余验收见开发进度顶部。
- 新增实现集中于 `PureVoice/Features/Bookstore/`：CatalogCache/CatalogClient、BackgroundCatalogDownloader/CatalogDownloadCoordinator、CatalogLibraryProjection、BookstoreViewModel/BookstoreView/CatalogBookCover。AppDependencies 只建一套协调器；未完成任务不进入可读 Book 仓储、Magic Tap 或读听恢复候选。
- 测试库迁移前核对：现有传书/福利依赖列匹配、catalog 对象为 0、迁移历史仅 Apple 一条，旧历史仍未伪登记。隔离目录 dry-run 只列出两条新增迁移；已应用 `20261211003000_bookstore_catalog_download_quota.sql` 与 `20261211003100_bookstore_limits_maintenance.sql`，部署测试 bookstore，未重跑旧业务迁移。原本地未部署的 20261209154757 迁移已改为新时间戳，不能再用旧路径。CLI 迁移后 pg-delta 快照缓存报缺失 CA 文件警告，但迁移返回成功且远端三条历史已核对；未禁用 TLS。
- EPUB bucket `book-catalog` 私有；`book-catalog-assets` 仅公开 JSON/JPEG/PNG。四张 catalog 表 RLS 开启，anon/authenticated 直接 SELECT 均拒绝。每设备 5 分钟 120 次有效请求限流；每小时清理过期票据/30 天旧票据和一天未用限流记录，绝不删除作品下载权。
- 已通过明确测试草稿审核标志全量发布 120 本测试书籍（8 类、20 精选，EPUB 279,752,048 bytes），上传后逐文件回读 SHA；目录为 `https://txjgilxfwoxwplwrtgvj.supabase.co/storage/v1/object/public/book-catalog-assets/catalog/current.json`，版本 `2026-12-09-f1-120-test`。源文件/原备份未改。发布工具 `tools/book-catalog/publish_catalog.mjs` 默认 dry-run、显式匹配 ref/environment、拒绝同版本覆盖；生产仍需单独审批与地域/许可落实。
- 隔离 PostgreSQL 9 项权限/并发/额度/限流/保留检查、15 项 bookstore Deno 接口检查、3 项发布工具检查通过。阶段 App 定向 28 项通过。首轮完整 Debug：386 通过、2 跳过、1 失败（仅旧三标签断言，已按确认需求更新四标签，仍需重跑）。不能把首次失败记录当成最终通过。
- UI E 三项真实测试通过：中英文四档字号与系统最大辅助字号的八组组合、搜索/详情/返回保留搜索，以及下载入库/详情状态更新/重启保留书籍。模态页显式 appFontSize/appLanguage 修正已复验；下载完成详情更新依赖模型订阅 LibraryRefreshSignal 及直接观察下载协调器，不能恢复为 plain let 的 onChange。UIKit 保留底层隐藏 tabBar 的 AX 节点，无底栏检查不可点击/实际截图，不能要求 `.exists == false`。首轮并发中断和第二轮中文系统标签分隔符导致的测试定位错误已通过独占模拟器、按稳定标题定位重跑解决，不冒充产品 Bug 或抹掉失败记录。
- 已补批量 SHA 匹配及身份/目录版本去重，听书保存进度不反复扫描所有文件；HTTP 接收按块限制 5 MiB，网络等待和磁盘容量预检、过期 URL/失效 resumeData 最多一次自动重试。自动重启使用持久化 generation 比较更新，旧回调/并发取消不能复活任务。下载状态通知只按阶段变化，不能逐字节打断旁白或正在播放的 TTS。
- 完整 Debug G：396 通过、2 项 opt-in 跳过、0 失败；全 120 本 Readium 首/中/末章节与位置往返检查通过；真实测试 API 前五本 200/第六本 402/同书重试 200/计数仍为五/无认证 401/EPUB 非公开均核对。恢复时只清理符合本协调器 UUID-generation 命名的孤儿暂存文件；已取消任务不妨碍后续精确匹配的本地导入，绑定时原子清除取消占位并保留原 Book/位置。最终 Swift 源码 Release 模拟器构建及 test/system-only/iOS 15/测试入口不存在校验通过；约 58.84 MB 的模拟器 .app 不是 App Store 下载大小，不代表归档签名或 Connect 上传。现有 UTI/QoS/XCTest 版本警告未冒充已修复。
- 新 DEBUG+simulator 测试入口 `PUREVOICE_UI_TEST_BOOKSTORE_SUITE=<UUID>` 与 RESET 使用独立临时 SQLite/文件目录/Keychain 身份/恢复记录/购买缓存及独立后台 session namespace，不能对账或取消模拟器正常身份的下载；不可带入 Release。用户于 2026-12-11 选择后续 TestFlight 完成真机五本读听、30 分钟后台及 VO/Apple 年付续订退款通知验收。`APPLE_ENTITLEMENTS_ENABLED=false` 不变，不自动绕过。中英文政策源码及网站回归已补完，本轮尚未发布政策；专用数据库测试容器及隔离部署临时目录已清理。完整发布红线见 `docs/version-planning/V1.2.0-bookstore-release.md`。
- 包内隐私清单为 PurchaseHistory/ProductInteraction 补充 AppFunctionality，用于服务器验签/下载授权；保留原可选统计目的且 Tracking=false。两项专用清单回归通过；不等于已代填或确认 App Store Connect 隐私问卷，生产及新 TestFlight 发布前仍需政策/问卷核对。

## V1.2.0 测试验签 Node 迁移（2026-12-11，真实交易同步已验证）

- 用户重新打开 TestFlight 后，00:01:07（北京时间）真实同步成功：Sandbox 账本新增 monthly / lifetime 两笔已验签交易、两条交易链关联到同一设备；原始交易分别发生于前一日 23:14:48 / 23:17:48。直接账本权益计算返回 lifetime/active=true，未撤销；这是 Apple 交易验证所得，不是人工 lifetime-free 白名单结果。未记录 JWS、交易 ID 或设备 UUID 到文档。
- Apple 通知表仍为 0；本次只验证了客户端 JWS → Node 验签 → Supabase 账本/设备关联的正向链路，不能宣称 V2 通知、退款、续订或 AppStore.sync 恢复错误已验收。付费下载开关继续 false，正式环境不变。

- 用户已确认将 Apple 官方验签迁至现有 Vercel 网站的独立测试接口 `/api/apple-verification-test`，仅允许 Sandbox；Supabase 继续负责设备 UUID/secret 认证、私有账本及幂等/退款排序。App 与 Apple Sandbox 通知 URL 不变，正式 Supabase 与正式通知配置未改动。
- Node.js 24 使用官方 SDK 3.1.0，保留完整证书链、在线证书状态、bundle/app ID/产品类型检查。Node 不持有 Supabase service-role 或 Apple 私钥；服务间使用独立 64 位十六进制 secret，Vercel `LUCIDREAD_APPLE_TEST_RELAY_SECRET` 与测试 Supabase `APPLE_VERIFIER_RELAY_SECRET` 对应，不能放到客户端、聊天、Git 或日志。
- 验签实现的共用源码迁至 `personal-site/server/apple-verification/`；Supabase 原 policy/verifier 路径只保留兼容导出。Edge 实际入口通过 `remote-verifier.ts` 调用固定 HTTPS 测试地址，严格校验回复，拒绝 Production/客户端权益结论，配置失败或服务故障保持关闭。`APPLE_ENTITLEMENTS_ENABLED=false` 不变。
- 网站仅发布独立 main 提交 `9a8347b` / `b00b6dc`，未合并 App 分支。首轮 Vercel 构建成功但调用报 ERR_MODULE_NOT_FOUND（编译后导入仍指向 .ts）；已补 TypeScript `rewriteRelativeImportExtensions`，编译后的 Node 回归及线上调用通过。不能把构建 Ready 或证书自检当作真实 Apple JWS 验签通过。
- 已仅部署测试 `purchase-sync` 转发入口；未执行数据库迁移或替换 transfer/analytics/bookstore。线上 Node 未认证请求 401、认证健康检查 200（Node 24 / Sandbox / X509 操作可用）、伪造签名 400；测试 Edge 未认证设备 401、伪造通知经转发后 400/invalid_signature。两端 secret 已配置且付费开关仍 false。
- 本地 18 项 Deno 接口测试、4 项 Node 验签/认证测试、网站既有回归、TypeScript 检查及编译产物运行通过。接线后测试账本三表计数仍为 0，无模拟交易写入；真实购买/通知正向验签、退款及恢复仍未验收。用户只需重新打开测试 App 触发现有权益同步，不要求反复购买；不得启用付费放行。

## V1.2.0 TestFlight 测试构建（2026-12-10，已上传）

- `1.2.0 (2026121001)` 于 2026-12-10 23:06 上传 App Store Connect，xcodebuild 返回 `Upload succeeded` / `EXPORT SUCCEEDED`，Apple 已开始处理。未监控后续处理、未提交审核或正式发布；此构建号不可复用。
- 归档：`build/LucidRead-1.2.0-test-2026121001.xcarchive`。本次 Release Archive 显式传 `LUCIDREAD_SERVICE_ENVIRONMENT=test`，没有修改工程 Release 默认 production。归档通过 test/system-only、框架最低系统版本及 codesign deep/strict 校验；Release/TestFlight 不包含模拟器免费放行逻辑。
- 本包包含 Apple 签名权益自动同步及第一批书城底层类；完整书城 UI、下载队列仍未接入，不能以本次上传宣称整版书城完成。服务端 `APPLE_ENTITLEMENTS_ENABLED=false` 保持不变。
- 用户已在 App Store Connect 保存 Sandbox 通知 URL，当前编辑弹窗未显示版本选择；不得猜测默认是 V2，需通过真实 Sandbox 通知及签名验证确认。真实购买、设备绑定、退款及通知联调仍待此测试包验收。
- 23:12–23:20 真机测试经 Supabase 浏览器 Logs 确认，transactions 与 notifications 请求已到达，但均出现 HTTP 400（含 23:18:25 的交易同步）；业务账本仍为空。不能再把空账本解释为没有请求。当前尚未确认是请求格式、签名或验签后交易字段校验问题；福利白名单不阻断 StoreKit 同步。
- 为定位 400，已仅更新测试 purchase-sync：记录固定处理阶段、SDK 数字错误码及白名单化 cause 类型/代码，不记录 JWS、设备 secret、账号、完整 Error/stack 或原始请求。13 项本地回归与 lint 通过；验签、环境白名单、数据库及付费关闭开关未放宽。旧日志无细分原因，已请用户再执行一次恢复购买以采集新诊断；根因和真实购买联调仍未完成。
- 23:38 新诊断确认服务端阻断原因：`apple_verification_rejected` 的 stage 为 `transaction_signature`、SDK status=1、cause_code=`ERR_NOT_IMPLEMENTED`，多次重复。与 Supabase Edge Runtime X509Certificate 兼容缺失上游问题 #761 一致；本机新版 Deno 的 X509 自检成功不代表托管 Edge 可用。当前 Apple 官方 Node 验签库不能在此托管环境完成验证，禁止以关闭验签/OCSP、解码即信任或客户端 bool 绕过。
- 已将该运行时内部错误映射为服务不可用 503（此前错误归类为签名无效 400），14 项 Deno 回归及 lint 通过，仅更新测试函数，付费开关仍 false。此变更仅修正错误分类，不是验签能力修复。拟将官方验签库迁至兼容 Node.js 服务，Supabase 保留设备认证及私有账本；新网站/Node 测试接口发布尚待用户确认，不能擅自合并 App 分支或改生产通知 URL。
- 用户截图的“恢复购买失败，请确认网络后重试”来自 `AppStore.sync()` 的 catch，不是 Supabase 请求错误；当前代码把所有恢复错误统称为网络问题，尚无原始 StoreKit 错误码，不能断言设备网络故障或把它与服务端 ERR_NOT_IMPLEMENTED 混为同一异常。测试包仍为 2026121001，未发布新的客户端恢复诊断。

## V1.2.0 Apple 签名权益同步（2026-12-10，测试服务已部署）

- 用户确认采用 StoreKit 已验证 JWS → Apple 官方服务端库验签 → 现有传书设备身份关联路线；不以裸传书码、客户端 bool 或 transaction_id 直接授予付费书城权限。不需要 Apple 私钥完成签名验证，`lifetime-free` 福利仍独立。
- 新 `purchase-sync` 函数同时处理设备交易同步与 Apple V2 通知；固定 bundle `com.simplevoice.reader`、Apple ID `6793768789`、三个既有产品 ID 和正确产品类型。默认测试仅 Sandbox、正式仅 Production；Apple 环境与 Supabase 环境不可混淆。
- 私有 RLS 账本只保存必要交易元数据及设备/交易链关联，不保存 JWS/secret、不接 analytics。旧签名不能回滚新退款状态，通知 UUID 幂等，同链按最近续期判断；恢复购买可关联合法新设备，不独占绑定首台设备。
- 客户端启动/前台、购买/恢复及 Transaction.updates 自动同步；失败不阻断原有本地已验证购买、阅读和听书，不重置三天试用；在途凭证必须串行完成，不能被后来的快照取消而丢失撤销信息。无后台轮询，无原始凭证持久缓存。
- `APPLE_ENTITLEMENTS_ENABLED` 默认关闭；真实 Sandbox 交易/退款/通知联调后方可开启。证书 OCSP 不是购买退款查询；通知启用前的历史退款及长期丢通知需要 App Store Server API 对账补偿，不能宣称无密钥路线解决所有历史状态。生产开启前仍需明确授权、隐私说明和访问限流。
- 用户重新授权并确认继续部署测试环境；通过 CLI 已仅向 `txjgilxfwoxwplwrtgvj` 应用 `20261210084838_apple_signed_entitlements.sql`，部署 `purchase-sync`（线上 ACTIVE，version 2，此为 Supabase 函数部署版本，不是 Apple 通知版本）。通知地址为 `https://txjgilxfwoxwplwrtgvj.supabase.co/functions/v1/purchase-sync/notifications`，用户已保存该 Sandbox URL，Apple V2 实际投递及真实购买联调尚未完成。正式项目、原 transfer/analytics 函数和书城迁移未改动。
- 测试配置已显式设为 `APPLE_ALLOWED_ENVIRONMENTS=Sandbox`、`APPLE_ENTITLEMENTS_ENABLED=false`。三表 RLS、anon/authenticated 表/RPC 拒绝及迁移历史已核对；线上无认证/错误设备返回 401，伪造通知返回 400/invalid_signature，三表均为 0 条；无模拟交易写入。安全 advisor 仅保留部署前已有的 Auth leaked-password protection 未开启警告，未擅自修改 Auth。
- **测试库历史迁移基线尚未对账**：部署前已有传书/统计表，但无 `supabase_migrations.schema_migrations`；此次用隔离目录只推本条迁移并记录历史，没有重跑或伪登记旧迁移。不得从完整源码目录直接 `db push --include-all`，否则会重跑旧业务迁移。后续先对账既有 schema 与历史再扩展部署。
- 当前聊天 Supabase 插件仍报无权限，已授权 CLI 可用；CLI 默认链接继续为测试项目。配置步骤见 `docs/version-planning/apple-entitlement-sync-runbook.md`。
- 本地验证：376 项 Debug 单元测试通过、2 项诊断跳过；11 项 purchase-sync 与 14 项 bookstore 接口回归通过，隔离 PostgreSQL 账本脚本通过（退款回放、续期、重复通知、宽限期及 RLS/RPC 权限）；Release 模拟器构建和 production/system-only 产物检查通过。没有真实 Apple 正向签名交易、退款/通知联调、真机验收或 Connect 上传。

## V1.2.0 第一批底层开发（2026-12-10）

- `codex/v1.2.0` 已新增运行时目录导出/客户端 DTO、独立任务/目录关联 Core Data 实体、已知旧 SQLite 显式推断迁移和 Book+binding+ready 原子提交。阅读位置继续仅存 Book.position，不把占位伪装成可读 Book；原书架布局未改，书城页面及后台下载队列尚未接入。
- 原 ImportCoordinator 共用出版物准备逻辑，书城传入预定 ID 且不改动本机导入状态/恢复记录。下载校验使用后台分块 SHA，取消/失败只清理本次未提交书籍文件；已保存书必须保留。NSManagedObject 仅在 context.perform 内访问，迟到 generation 不得创建书籍。
- 新 bookstore 函数/迁移仅在本地实现并验证，**没有部署**。下载权限在授权事务记入 catalog_download_grants；完成/取消传输票据不删除作品权限，覆盖旧“成功后扣次/取消返还”设计。私有 EPUB bucket、设备 secret 校验和 service-only RPC 不得改为公开链接或客户端 bool 放行。
- 用户尚未创建 In-App Purchase API 密钥；后续已选择签名同步与 V2 通知路线，最新状态见顶部。在真实联调和启用开关前不能放行付费第六本。书目授权账本必须与 analytics 隔离，上线前补隐私说明、地域/许可审核及访问限流。
- 验证：372 项 Debug 单元测试通过、2 项诊断跳过；34 项书库工具、13 项书城接口、7 项隔离 PostgreSQL 并发/权限检查、20 项既有统计回归通过。未做后台下载/整版 UI/真机 VoiceOver 验收。详情及剩余任务见 `docs/version-planning/V1.2.0-development-status.md`。

## V1.2.0 书库素材 F 基线（2026-12-09）

- 当前开发分支为 `codex/v1.2.0`，承接完整 1.1.0 开发交付；不合并 main。用户已授权按书城计划开始开发。原书架布局不改，只增加原封面上的下载状态与必要操作。
- 下载授权最终规则：累计获得 5 本不同书城书籍下载权限免费，第 6 本需有效订阅、永久买断或 lifetime-free；授权后失败/取消/删除均保留同书重试权限，不重复计数，也不返还为其他书名的额度。本地导入与传书不计入。覆盖早期成功入库才扣次/取消返还方案。服务端设备身份额度与可选统计分开；原子授予作品权限与短期传输票据，完成/取消票据不删除作品权限；私有 EPUB 短期下载，不信任客户端订阅 bool。原 3 天读听试用保持不变。

- 用户已确认把 English V2 五张效果图并入书城需求清单；当前视觉参考见 `docs/version-planning/V1.2.0-bookstore-requirements.md` 第 9 节，图像随文档保存在 `docs/version-planning/assets/v1.2.0-bookstore-v2/`。第一版中文图仅作历史；尚未实施 App。

- 书城视觉后续补充：英文为主要设计/验收语言，主标签 Library/Bookstore/Import/Settings；详情页隐藏四个底部标签，顶部左封面右书籍资料，简介完整展开、可滚动和逐段 VoiceOver 聚焦。保留中文本地化和用户既有语言偏好；当前仅效果图/需求，不是已实现的无障碍行为。

- V1.2.0 书城功能需求已整理至 `docs/version-planning/V1.2.0-bookstore-requirements.md`，App 尚未实施。用户确认底部四标签为书架/书城/导入/设置；加入立即创建下载占位，整本下载、校验和入库前禁止阅读/朗读；目录书籍与本地书唯一关联，共享原 ReadingPosition，在书城展示已加入和阅读进度，不新增一套持久阅读位置。

- 用户确认五本 F 样书为 EPUB 优化基线，并授权应用到全部 120 本。当前素材在 `output/book-catalog-v1.2.0/books/<id>/`：`book.epub` 为当前优化版；原 EPUB、旧封面、OPF、记录/原校验报告保存在同书 `original/`，不得覆盖这些来源备份。
- 保留作品正文/诗歌/序言/注释和正文插图；紧凑排版，安全合并纯卷名页，删除插图索引，Colophon/Uncopyright 合并为书末简短来源许可。新 AI 封面按作品采用不同风格，EPUB 内嵌 JPEG 与 `cover-master.jpg` 一致；书城使用 `cover.jpg` / `cover-thumb.jpg`。
- 各书保存英文简介、`metadata.json`、完整许可、AI 素材/生成记录和当前校验结果；目录仍为 draft、无线上下载 URL，美国优先。内容免费，阅读/听书仍共用现有 3 天试用及订阅，不重置试用，不改变系统语音唯一方案。
- 当前目录 `docs/book-catalog/catalog-us-120.json` 指向 F 版并保留原版索引；原始打包脚本不能覆盖当前优化目录。规则/工具见 `docs/book-catalog/epub-f-baseline.md`，交付见 `docs/book-catalog/optimization-f-report.md`。本阶段不包含 App 书城实现、生产发布或全库真机/VoiceOver 验收。

## V1.1.0 已发布基线（2026-12-09）

### 正式运营后台（2026-12-09，已上线并完成真实 MFA 验收）

- 用户确认部署独立正式后台：`https://www.wildgrassx.com/admin-production`。现有 `/admin` 保持测试环境，不通过查询参数切换项目。正式页显式标识正式环境，构建产物从共用后台源码生成；`admin-production/` 不手工维护或提交生成副本。
- 生产管理员为 `admin@wildgrassx.com`，服务端只接受独立管理员 UUID 白名单且强制 `aal2`。随机密码仅保存在本机 `~/.config/lucidread/production-admin-nzksxspznpkquybprqms.json`（0600），不进入聊天、网页或 Git。不得复用测试账号/密码或重置不属于本脚本管理的已有用户。
- 生产 Auth 已关闭公开注册，JWT 有效期为 300 秒，TOTP enroll/verify 均启用；只更新这四项配置，未轮换签名密钥、未改动 App 的传书身份/功能或测试 Auth。短会话在 MFA 验证前和查询时按需刷新，不新增后台轮询。
- 首次生产登录展示验证器绑定二维码，后续登录只验证六位码。二维码、token、会话仅驻留页面内存；退出清空二维码及数据，取消只清理本流程的未验证因子，禁止删除已验证因子。迟到绑定/验证结果不能恢复退出的会话。
- 实际首次绑定回归：生产 Auth 返回 HTTP 200 的 TOTP SVG 为带 XML 声明的 283,032 字符文档，原前端 `<svg>` 前缀与 200 KB 上限误拒绝。现接受有 SVG 根签名的 XML prolog，仍拒绝 URL/非 SVG 和超过 1 MiB 的输入；完整原文仅编码为 img data URI，不插入 HTML。已补大文档/XML 声明/非法格式/超限回归，真实接口处理成功；诊断未打印、保存或分享二维码秘密，未输入 TOTP，测试结束退出并清理本流程未验证因子。main 修复提交 `7cb7b55737fdbfd59831573128b3292a53391a30`，随后用户已完成真实扫码绑定。
- 独立网站 main 提交 `3e0daae` 与 `3220042b67f41c1e90bd6835d569241750300c94` 只发布后台/网站配置，保留隐私政策及测试页；未合并 App 或 V1.2.0 开发。正式 CSP 只允许正式 Supabase，测试 CSP 仍只允许测试 Supabase；两者 noindex/no-store，正式二维码仅额外允许 img data URI，不允许内联脚本。
- 验证：网站构建/测试、MFA/环境隔离及 20 项 Deno 检查通过；线上未登录 401、密码单因子 403/mfa_required、认证角色直接 RPC 被拒绝，公开注册已关闭，配置文件 0600。390px 浏览器验证登录/扫码表单/模拟验证/退出，无横向溢出；这些 UI 自动化使用拦截 fixture，无模拟数据写入正式库。
- 用户于 2026-12-09 亲自完成真实 TOTP 绑定；安全检查返回 `mfaVerified=true`，公开注册关闭、未登录拒绝、密码单因子拒绝及直接 RPC 拒绝均通过。真实 AAL2 浏览器会话已验证正式汇总、刷新、历史日汇总与日期筛选请求，并完成退出，界面清空回到登录页。当前正式汇总为 0、历史为空，未写入模拟数据；空数据验收不代表非零数据各视图均已验证。操作说明：`docs/version-planning/production-admin-runbook.md`。

### 正式发布与仓库交付（2026-12-09）

- 用户于 2026-12-09 明确确认 1.1.0 已正式发布。本地最近正式归档及已上传构建为 `1.1.0 (2026120802)`；本次未重新上传、未代为提审或查询 Apple 发布状态，发布确认来源为用户。
- 正式 Supabase 控制台：`https://supabase.com/dashboard/project/nzksxspznpkquybprqms`，仅有权限的项目成员可访问；正式传书页：`https://www.wildgrassx.com/transfer`。
- 正式统计管理 API 基址：`https://nzksxspznpkquybprqms.supabase.co/functions/v1/analytics/admin`。当时接口已部署但未配置管理员；后续正式后台部署与 MFA 状态见顶部，不可将未登录返回 401 误认为服务未部署。
- 现有 `https://www.wildgrassx.com/admin` 仍为测试后台，线上公开配置实际指向 `txjgilxfwoxwplwrtgvj`。本次后续独立上线 `/admin-production`，没有将测试后台改为正式服务。
- 用户授权提交并推送当前 1.1.0 开发分支到 GitHub；不代表授权合并 main、删除分支或改动生产后台。后续正式维护需保留已发布行为，并继续遵守测试/正式隔离、系统语音唯一及共享章节/进度约束。

### 正式环境与生产统计启用（2026-12-08）

- 正式环境包 `1.1.0 (2026120802)` 已于 2026-12-08 23:12 上传 App Store Connect，工具返回 `Upload succeeded` / `EXPORT SUCCEEDED`。归档 `build/LucidRead-1.1.0-production-2026120802.xcarchive` 通过 production/system-only、框架最低版本、签名与隐私清单检查。29 项统计回归、2 项产物校验脚本测试通过；未监控后续 Apple 处理、未提交审核，此构建号不可复用。
- 用户已明确授权正式环境构建并启用生产统计，覆盖历史“所有包默认 test / 生产统计关闭”约束。Debug 保留 test，Release 现为 production；缺失/未知环境仍回退 test，任何环境均从 `AppServiceEnvironment` 统一派生端点。
- 正式 Supabase `nzksxspznpkquybprqms` 已新增两项统计迁移、`analytics` 函数、8 张启用 RLS 的私有表及每 15 分钟维护任务；已有传书/福利服务未改写。安全 advisors 无问题，服务端写入/去重/字段白名单事务验证通过且回滚，正式统计表仍为 0 条验证数据。未授权 events/admin 请求均返回 401。
- 生产统计仅用户同意后启用；正式 consent 使用 `analytics.consent.production.v1`，不继承旧测试授权。随机身份、缓存目录、密钥链与待传队列仍按环境隔离。生产管理接口未分配管理员，保持关闭；测试后台 `/admin` 仍连接测试服务，不能声称它展示正式数据。
- 生产部署后本机 Supabase CLI 默认链接已恢复至测试项目；后续生产操作必须显式核对目标，不得把开发迁移直接推入生产。App Release 的 production 配置与 CLI 默认链接相互独立。
- 中英文隐私政策已通过独立网站提交 `9e7ee47340b792e5800384db3b9b75cb2a659429` 发布，只有 3 个政策相关文件进入 main，没有合并 App/后台/数据库开发分支。已线上确认日期、同意规则、保留期限及中文内容。欢迎说明不再把可关联随机身份称为完全匿名；隐私清单补充购买结果与可选传书内容。上传时未代填或核对 App Store Connect 实际隐私问卷；用户后续确认发布不等于本代理已验证问卷内容，不能仅凭包内清单声称核对完成。
- `validate-system-speech-app.mjs` / `validate-archive.mjs` 默认仍校验 test；正式包须显式传第二个参数 `production`，未知环境及不匹配均拒绝。系统语音唯一和框架最低版本检查不能关闭。

### 设置确认与欢迎授权布局（2026-12-08，已上传 2026120801）

- 测试环境包 `1.1.0 (2026120801)` 已于 2026-12-08 22:26 上传 App Store Connect，工具返回 `Upload succeeded` / `EXPORT SUCCEEDED`。归档 `build/LucidRead-1.1.0-test-2026120801.xcarchive` 通过 test/system-only、框架最低版本与签名预检。未监控后续 Apple 处理，未提交审核；此构建号不可复用。

- 设置页恢复默认使用系统 `alert` 二次确认，包含取消与破坏性确认，不能恢复为依赖滚动位置的锚点菜单。仅恢复全局及单书偏好，不删除书籍、阅读进度或购买记录。
- 欢迎授权弹窗仅中间说明正文纵向滚动，最大高度 320 pt；品牌标题、并排的隐私/服务条款及同意/暂不允许按钮位于滚动区外。弹窗高度受可用空间约束，短屏使用紧凑间距；保留中英文、深浅色及 VoiceOver 标签/焦点，不因布局调整修改统计授权规则。
- 相关定向检查共 54 项通过（含中英文最大应用字号的按钮可见性、条款横向布局、重置取消/确认及 Analytics/Preferences 回归），无失败或跳过；Release 模拟器构建及 test/system-only 产物校验通过。现已包含在上述 Connect 测试包；真机 VoiceOver 仍由后续验收确认。

- 2026-12-02 测试环境包 `1.1.0 (2026120202)` 已上传 App Store Connect，18:02 上传工具返回 `Upload succeeded` / `EXPORT SUCCEEDED`。包含锁屏封面/章节百分比、串行播放状态与旧回调隔离、“本页听”可见字符定位及长段落匹配优化。归档 `build/LucidRead-1.1.0-test-2026120202.xcarchive` 已通过 test/system-only/框架最低版本预检；本次源码已有 353 项 Debug 单元测试通过（2 项 opt-in 跳过）、5 项 Address Sanitizer 检查通过及 Release 模拟器构建通过。按用户要求未监控 Apple 后续处理、未提交审核；不代表原始用户堆损坏已完全复现定位或真机长期听书已验收。

### 播放状态与可见文字起播加固（2026-12-02，已上传 2026120202）

- 用户 16:31:46 的模拟器报告为 malloc freelist SIGTRAP，栈经 `MediaType.string` / `Locator` / `PublicationSpeechSynthesizer.State` 比较进入 `ReadiumSpeechService`。不是上一项封面 MainActor 断言，也不能仅凭这份栈把原始堆破坏位置断言为已证实。Readium 3.8.0 播放调度的后台可变 state 与主线程比较存在并发风险；不得再从应用逐词读取它做完整相等比较。
- `ReadiumSpeechService` 现以 `SerializedPublicationSpeechPlayer` 管理 MainActor 上的会话局部 iterator/cursor、请求代次和句子代次；继续复用 Readium 的内容提取和默认分句，分句在可取消后台任务完成，不另造 EPUB/TXT 解析器。语音调用使用 `NativeSystemSpeechEngine` 包装 Apple `AVSpeechSynthesizer`，不再依赖 `PublicationSpeechSynthesizer` 的可变播放状态。Readium 依赖仍固定 3.8.0，未修改第三方 checkout、未升级 alpha、未恢复任何 ONNX。
- `NativeSystemSpeechEngine` 的状态/continuation/队列只在 MainActor 改动；原始 AV delegate 明确 nonisolated，只发送不可变 UUID/NSRange 事件回主线程。停止/重启/暂停使旧请求与旧句子回调失效，禁止旧回调回写进度；NSRange 必须在当前字符串中安全转换，不能跨不同字符串直接复用 String.Index。队列有界，只保留当前与最新待播；iOS 15 必须等 didStart 后才取消、等 didFinish/didCancel 后才提交下一项，continuation 只完成一次。
- 原有语速映射、设备系统声音与语言回退、暂停字级检查点、后台 AudioSession、远程控制、购买门槛及共用 ReadingPosition 不变。兼容的 Readium engine factory / RateApplyingAVDelegate 仍需保持 nonisolated/线程安全，不能借此把后台入口加回 MainActor。章节控制继续走共享 chapterIndex，句子级兼容方法不能被接为章节按钮。
- 当前用户模拟器设置为 paginated，无单书布局覆盖。分页 `currentLocation` 是版面比例，不是 TTS 内容元素比例，不能直接作为“本页听”起点；仅 firstVisibleElement 也会退到跨页长段落开头。现在点击时读取实时 DOM 可见字符、CSS 和短上下文，通过同一 EPUB 内容/分句链路起播；异步返回后若翻页、布局变化或弹窗打开则丢弃。失败提示重试，不退回粗略 locator 开始朗读。连续滚动仍按已定义的可见段落起播，此次没有宣称它具备段内像素定位。
- `SpeechResumeContext` 只比较所需的前后上下文，先做短窗口筛选；不得为每个候选字符复制整段文本。已有歧义时保持不裁剪，不能随意选中重复文字中的第一次出现。
- 验证：353 项 Debug 单元测试通过、2 项 opt-in 跳过；5 项 Address Sanitizer 检查通过，包含真实 Apple 语音连续 20 次重启、字级暂停恢复、迟到回调隔离、长段落定位及 WebKit → EPUB iterator → tokenizer 端到端链路；Release 模拟器构建和 test/system-only 产品校验通过。普通非 Sanitizer Debug 包已覆盖安装并启动，未重置数据。现已包含在 `2026120202` Connect 测试包；原始用户崩溃仍需同书复测确认，真机 30 分钟后台/VoiceOver/耗电验收未完成。

### 锁屏封面与章节信息（2026-12-02，已上传 2026120202）

- Now Playing 保留书名作为 title，副标题优先显示当前逻辑章节名和正文定位百分比；作者保留在 album artist 元数据。最终行数/排版由 iOS 决定，不承诺自定义系统面板。无可靠章节百分比时省略，不能把整资源进度当成同文件子章节进度；不写虚假的 elapsed/duration 秒数，不启用拖动定位。
- `PublicationChapterIndex.playbackChapter` 复用已有章节/DOM 索引：独立无锚点章节沿用 Readium progression，同文件多章节按正文块与锚点边界计算近似文字进度。不得为锁屏重新解析整本书。听书模型缓存正文块快照，`RemoteCommandController` 相同内容去重且仅进度变化最多每 3 秒写入一次；切章、播放状态和调速立即同步，不新增后台计时器。
- `NowPlayingArtworkCache` 只读取本地封面，ImageIO 在后台生成最长边 512 像素缩略图；按书籍/URL 缓存，无封面或失败时使用生成书封。停止/换书取消任务并拒绝迟到结果；系统图片请求只返回已有不可变图片，不能在回调解码/绘制。
- **MediaPlayer artwork request handler 绝对不能继承 MainActor。** 开发回归曾在 `*/accessQueue` 触发 Swift 隔离断言，崩溃栈明确指向 `MPRemoteCommandAdapter.publishMetadata` 内部闭包；现经 `NowPlayingArtworkProvider.imageRequestHandler` 的 nonisolated Sendable 只读桥接创建。必须保留后台调用回归，不能改回主线程方法内临时闭包。
- 验证：该阶段 349 项 Debug 单元测试通过、2 项 opt-in 诊断跳过，Release 模拟器构建通过；后续播放加固后的最新验证见顶部。真实锁屏/控制中心排版、后台连续播放和耗电仍待真机验收。改动现已包含在 `2026120202` Connect 测试包。

- 2026-12-02 测试环境包 `1.1.0 (2026120201)` 已上传 App Store Connect，14:51 上传工具返回 `Upload succeeded` / `EXPORT SUCCEEDED`。包含大 TXT/EPUB 索引回归修复、听书时自由浏览与“原进度 / 本页听”、旁白垂直滚动修正及听书语速转子。归档 `build/LucidRead-1.1.0-test-2026120201.xcarchive` 已通过 test 环境、系统语音唯一及框架最低版本预检；完整单元测试 340 通过、2 项 opt-in 诊断跳过。按用户要求上传成功后结束，未监控 Apple 后续处理、未提交审核，也未宣称真机旁白已验收。

### 旁白垂直滚动优先（2026-12-02，已上传 2026120201）

- 取消听书页三指上下滑动调整语速的历史映射；这两个方向必须用于页面滚动，不调整语速或音量。听书页将垂直 accessibility scroll 指令转发至原生 UIScrollView，不能只在外层 handler 空处理而吞掉滚动。语速继续通过减速/加速按钮和 adjustable 滑块调整；三指左右切章、Magic Tap 与 Scrub 不变。帮助页中英文说明同步遵循此规则，历史矩阵中的三指上下调速已废弃。
- 用户确认新增“听书语速 / Listening Speed”自定义转子。仅阅读页当前书有听书会话及听书页安装；两指旋转选中后，单指上滑（rotor previous）加 0.1，下滑（next）减 0.1，范围 0.5–2.0。经 `ListeningViewModel.adjustRateFromRotor` 复用偏好持久化及播放意图，保留触感与中英文倍速 announcement；不修改 VoiceOver 自身语速、不添加原始触摸识别器。`SpeechRateRotorController` 只增删自己的 rotor，保留其他 rotor 和当前焦点，弹窗/失活时禁用，拆除后旧搜索闭包不得继续调速。UIKit 自定义 rotor 是搜索协议，真实旁白发现与重复滑动行为仍需真机验收，不能仅凭单元测试宣称已验证。

### 听书时自由浏览（2026-12-02，已上传 2026120201）

- 阅读页手动翻页/滚动、目录选择或切章后暂停自动跟随，音频继续；不得再被每个 TTS locator 拉回。`ReaderViewModel.latestListeningLocator` 只是实时音频检查点，`currentLocator` 可临时表示浏览页；听书活跃时浏览回调不写持久进度，仍由听书会话保存同一份 `ReadingPosition`，不是增加两套持久进度。
- 翻离后浮层显示“原进度 / 本页听”（英文 Follow / Listen Here）。原进度恢复到最新音频点并重新跟随；本页听经原付费门槛调用 `SpeechSessionCoordinator.playFromPage` / `ListeningViewModel.restartFromPage`，不得用已有同书 begin/toggle 逻辑忽略新 locator 或误暂停。复用当前声音与语速、不弹听书面板。停止/结束听书清除跟随状态，不强制挪动正在浏览的页面。
- 分页位置用 Readium 当前 locator；上下滚动取最上方可见段落及其结构化 CSS，不能再把预加载章节 onAppear 当作用户浏览进度。XML 段落选择器必须与正文一一对应，段落惰性显示；跟随高亮不改变段落左右间距。手动交互取消旧的自动导航任务，恢复跟随不能误判为手动翻页。
- 两个用户 SVG 分别为 `ReturnSpeechPosition` / `ListenFromPage` 模板资产。按钮是正文上的浮层，不挤压正文，不被听书时正文 accessibilityHidden 规则隐藏，且排除非旁白盲操识别以免按钮触摸误触播放手势。保留中英文及完整旁白操作标签。

### TXT / EPUB 大目录回归（2026-12-02，已上传 2026120201）

- 重点支持 TXT 与 EPUB：TXT 仍先转换为规范 EPUB，不另造阅读器。禁止章节索引的 TOC × spine 全量扫描、逐条向后扫描去重、为每个滚动章节重新 flatten 整份目录。现使用反向 Set 去重、按规范资源路径分组与 `PublicationResourceLookup`；当前章、跳章 locator、滚动标题均复用索引。相对路径需保留实际后缀匹配关系，不能把不同文件夹的同名文件误合并；歧义别名不能任意选择正文。导航资源判断只要求是否有正文匹配，不因别名歧义误排除正文。
- 回归证据：旧 1,200 章索引准备约 2.67 秒，新版约 0.022 秒；13,100 章合成目录覆盖准备、定位及滚动标题。用户本地约 67 MB TXT 经原转换器生成 12,999 章，转换约 7.14 秒、打开约 0.98 秒，首/中/末章正文读取及位置恢复通过；这些是模拟器测量，不代表真机耗时或已取得真机崩溃日志。主线程平方级阻塞与用户症状一致，但不能伪称已确认具体 watchdog/jetsam 终止类型。
- 完整单元回归 332 通过、1 本地 EPUB 诊断跳过；随后单独启用真实单文件/91 锚点 EPUB 诊断并通过。Release 模拟器构建及系统语音/测试环境产品校验通过。原 TXT、现有书架及书籍文件未改写，私有小说未加入 Git；诊断副本和开关已清理。修复已包含在 `2026120201` 测试包，最新上传记录见顶部。

### 共用逻辑章节索引（2026-12-01）

- 阅读与听书的上一章/下一章统一使用 `OpenedPublication.chapterIndex`（`PublicationService.swift` 中的 `PublicationChapterIndex`），禁止再按 reading-order 文件数或仅顶层 TOC 条目判断章节。
- 必须展开嵌套 TOC、保留同一 XHTML 内的不同锚点；同一目标去重，独立目标的序章、卷首等父条目不能仅因有子条目而删除。
- 章节跳转 locator 必须保留 fragment，并带可供 Readium HTML iterator 使用的 CSS selector；不能只传资源 href 后将 progression 重置为 0。当前章优先按正文 CSS 的 DOM 顺序判断，不能对相同资源使用 lastIndex。
- 同文件多章节的 DOM 索引在打开时准备一次，结构化 selector 查表，旧 selector 使用有界缓存。单资源最多 4 MiB、每本最多 16 MiB 输入、100,000 元素、128 层；超限/不可解析资源使用原生锚点选择器，不改写 EPUB。缺失已解析锚点不能静默跳到文件开头。
- 导航条目与正文共用资源时，仅排除导航条目，不能把整个正文资源加入目录排除表。本次未引入导入转换、未修改原书文件。
- 听书页首章禁用上一章、末章禁用下一章，单章书两者均禁用；按钮可用性直接来自共用章节索引。阅读/听书手势触及边界时显示 2.5 秒中英文提示，并保留旁白 announcement 和警示触感；提示不可拦截触摸或新增旁白焦点，也不能导致播放重启。
- 用户已确认非旁白模式的四项操作：双指双击播放/暂停、双指左滑下一章、双指右滑上一章、双指正常 Z 字返回书架。识别仅限阅读/听书页，旁白开启时立即禁用自定义识别，保留系统旁白机制；按钮、阅读工具栏及听书设置区域不参与。`ReadingGestureControls.swift` 使用屏幕所属控制器的识别器，不得改成全 App/window 全局拦截或覆盖正文的透明触摸层。Z 与左右滑必须完成后互斥分类，不能画 Z 到一半就切章。

### 版本与分支状态

- 2026-12-01 测试环境包 `1.1.0 (2026120102)` 已上传 App Store Connect，23:40 工具返回 `Upload succeeded` / `EXPORT SUCCEEDED`。包含下述听书页卡顿与音色跨页跳动修复；归档为 `build/LucidRead-1.1.0-test-2026120102.xcarchive`，已通过测试环境、退役资源与框架最低版本预检。按用户要求不监控后续 Apple 处理，未提交审核。

- 听书页卡顿修复已包含在 `2026120102` 测试包：`ListeningViewModel.state` 仍逐词更新真实状态/定位，但只有句子、正文节点或播放阶段改变才通知整页重绘；不可为流畅度丢掉逐词进度/跟随回调。系统声音按实例缓存，通过 `refreshVoices()` 在初次显示、前台返回及声音偏好变更时显式刷新，禁止每次 body/单词回调枚举系统语音，也不能永远冻结启动快照。锁屏相同命令状态/元数据去重；封面按 URL 加载一次；手势安装不再挂在每次布局回调。音色块按声音 ID 标识，页码只初次对齐选中项，之后不能被选中值或前台刷新自动拉走，只允许显式翻页或目录缩减后的范围修正。

- 2026-12-01 测试环境包 `1.1.0 (2026120101)` 已上传 App Store Connect，21:53 上传工具返回 `Upload succeeded` / `EXPORT SUCCEEDED`。包含共用章节索引、边界反馈、非旁白四手势、标题透明背景、听书声音块/语速按钮及按词暂停恢复；不含已退役 ONNX 方案。归档 `build/LucidRead-1.1.0-test-2026120101.xcarchive` 已通过测试环境、退役资源和框架最低版本预检。按用户要求上传确认后结束，未监控后续处理、未提交审核。

- 2026-12-01 听书控制更新：语速条两侧为减速/加速按钮，0.1 倍步进；听书页直接显示每批四个音色块（女声粉色、男声蓝色、名字首字与系统人物图标），右侧循环下一批，保留系统默认选项；“＋”打开系统下载指引。设置页继续使用 `VoiceSelectionView` 列表，不得将系统语音下载伪装为 App 内自行下载。整块音色是单一旁白焦点，切换后按应用语言播报当前声音。
- 暂停恢复不能直接调用 Readium 默认 `synthesizer.resume()`，该实现会重播整句。当前通过非 MainActor 的 `makeTokenizerFactory` 与锁保护 `SpeechResumeContext`，在原生按句分词后按 word locator 的 before/highlight/after 唯一定位并截取当前句前缀，保留后续句与定位上下文。先取消旧任务再设置一次性恢复点；换书/跳章/停止不得残留旧点。继续使用 AVTTSEngine 与线程安全 `RateApplyingAVDelegate`，不修改依赖源码或恢复退役引擎。系统 willSpeak 回调不能提供采样级位置，允许重复当前未完整读完的词，不可为跳过该词而漏读；无可靠唯一匹配时保留原文，不能猜测位置。此改动不声称实现跨进程逐词恢复。

- V1.1.0 开发中，尚未完成真机及正式发布验收。2026-11-26 已成功上传测试环境包 `1.1.0 (2026112602)` 至 App Store Connect；上传工具返回成功并进入 Apple 处理，不代表已提审或正式发布。
- 2026-11-27 已上传包含离线连续播放优化的测试环境包 `1.1.0 (2026112701)`，11:09 上传工具返回 `Upload succeeded`；按用户要求未继续监控 Apple 后续处理，也未提交审核。归档保存在 `build/LucidRead-1.1.0-test-2026112701.xcarchive`。上游 SherpaOnnxC / onnxruntime 缺失匹配 dSYM 的非阻塞警告仍存在。
- 当前开发分支为 `codex/v1.1.0-offline-tts`，承接 `codex/v1.1.0-analytics-backend`。未获明确指示，不得将整个开发分支合并 main。
- 用户单独授权发布了测试传书网页：main 上提交 `fe98f0a80bcecf2c939756ff4861edf24d906166` 只含 10 个网站文件，不包含 V1.1.0 App、统计后台或数据库改动。后续合并要保留这次网页发布，不能覆盖回旧页面。
- 2026-11-27 用户授权发布测试统计后台，main 上提交 `037343a8613a00a20cd666b787377718dbb1dcb6` 仅包含 14 个后台/网站构建配置文件；已由 Vercel 上线并验证，不包含 App、服务端源码或数据库迁移。后续合并必须保留这次独立网站发布。
- App 标识继续使用 `com.simplevoice.reader`，产品为 LucidRead / 简声。代码中方法名 `production()` 表示真实依赖构造，不代表当前连接生产服务；环境以 `AppServiceEnvironment` 为准。
- 本地 Info.plist 已递增为版本 `1.1.0`、build `2026120802`，此正式环境构建号已上传，不可复用。每次 Connect 上传前仍须核对远端已用 build 并递增。`2026112601` 曾在 Apple 分析阶段因 ONNX 框架元数据不一致被拒绝。

### 环境与构建默认值

- 用户于 2026-12-08 明确要求正式构建：Debug 模拟器默认 test，Release / Connect 默认 production；以后测试包仍须显式指定 test，不得混用两套服务。
- Debug 设置 `LUCIDREAD_SERVICE_ENVIRONMENT=test`，Release 设置 production。该切换来自用户明确授权，不是仅因 Archive/Release 自动推断；未知值继续安全回退 test。
- 构建设置通过 Info.plist 的 `LucidReadServiceEnvironment` 进入 `PureVoice/App/AppDependencies.swift` 中的 `AppServiceEnvironment`。只有显式字符串 `production` 选择生产；缺失、未知值均选择 test。
- 端点必须从统一环境派生，禁止分别硬编码或恢复旧的进程环境变量覆盖，造成一个包同时连接两套后端。`LucidReadAnalyticsEndpoint` 和 `LUCIDREAD_VOICE_BASE_URL` 不再是当前配置入口。
- StoreKit 交易环境由 Apple 决定；切换 Supabase 测试服务不等于替换 StoreKit 商品或购买验证。
- 用户已授权当前模拟器使用本地免费测试开关 `debug.simulatorFreeAccess`。实现位于 `PurchaseAccessStore.swift`，仅编译于 `#if DEBUG && targetEnvironment(simulator)`，并再次要求服务环境为 test；默认关闭，不写入 StoreKit/福利授权缓存，不延长试用日期。Release / TestFlight / Connect 不得包含此放行逻辑。
- 为模拟器启用/关闭：`xcrun simctl spawn <UDID> defaults write com.simplevoice.reader debug.simulatorFreeAccess -bool YES`（关闭用 `NO`），随后完全重启 App。此时设置页仍可显示“未订阅”，不等于授权失败。测试命令须显式使用 `-configuration Debug`，避免条件编译测试未运行；核对 xcresult 实际测试数，不能只看退出码。

| 项目 | 测试环境 | 正式环境 |
| --- | --- | --- |
| Supabase ref | `txjgilxfwoxwplwrtgvj` | `nzksxspznpkquybprqms` |
| Supabase 根地址 | `https://txjgilxfwoxwplwrtgvj.supabase.co` | `https://nzksxspznpkquybprqms.supabase.co` |
| 传书网页 | `https://www.wildgrassx.com/transfer-test` | `https://www.wildgrassx.com/transfer` |
| 传书 API | `https://txjgilxfwoxwplwrtgvj.supabase.co/functions/v1/transfer` | `https://nzksxspznpkquybprqms.supabase.co/functions/v1/transfer` |
| 福利授权查询 | 传书 API 下的 `/entitlement` | 传书 API 下的 `/entitlement` |
| 统计上报 | `https://txjgilxfwoxwplwrtgvj.supabase.co/functions/v1/analytics/events` | `https://nzksxspznpkquybprqms.supabase.co/functions/v1/analytics/events`，2026-12-08 已部署；同意后启用 |
| 统计管理 API | `https://txjgilxfwoxwplwrtgvj.supabase.co/functions/v1/analytics/admin/summary`，另有 `/admin/history` | 同路径已部署，独立生产管理员白名单及 MFA；真实绑定验收状态见顶部 |
| 运营后台网页 | `https://www.wildgrassx.com/admin` | `https://www.wildgrassx.com/admin-production`，必须完成 TOTP 后读取数据 |
| 已退役音色资源（客户端不再使用） | 测试 voice-assets bucket 保留旧客户端/历史资源，未删除 | 未发布验收；当前客户端不连接音色下载服务 |

### 测试隔离与部署边界

- 测试与正式传书 Keychain service 分别为 `com.taotaoxiaoshuo.purevoice.web-transfer.test` 和无 `.test` 后缀的原 service。环境切换会使用独立身份和独立固定码，不改写正式身份；同一环境内不能反复换码。
- 统计 Keychain service 分别为 `com.simplevoice.reader.analytics.test` 和 `com.simplevoice.reader.analytics`。测试待上传队列为 Application Support 下 `LucidRead/Analytics-test`，生产为 `LucidRead/Analytics`，不得跨环境发送旧队列。
- 福利授权缓存分别为 `purchase.serverGrantEntitlement.test` 与 `purchase.serverGrantEntitlement`。测试福利不能继承到生产，反向也不可以。
- 本地书架、导入文件、阅读/听书进度、已校验下载音色不随环境切换清空。
- 网站由现有 Vercel 自动部署，不需要新增域名。测试页固定连接测试 API，正式页固定连接生产 API；禁止通过查询参数或用户输入任意切换 API。
- 测试页由 `personal-site/scripts/build-test-transfer-page.mjs` 从正式模板生成；公共上传逻辑在 `personal-site/js/transfer.js`。修改模板后需重建并运行环境隔离测试。
- 测试页显示中英文测试标识，不加入公共导航或 sitemap；保留 robots、HTML 与响应头的 noindex。隐藏路径不是认证机制，不能因此降低接口校验、RLS 或防刷要求。
- 两网页的浏览器上传历史与验证限流缓存分别存储；上传成功不能清空已输入的传书码。不要把 Supabase `/transfer/web` 当作正式网页地址：已实际验证网关将 HTML 改为 `text/plain`。
- 测试项目已部署 transfer、analytics，建立传书私有 bucket、福利表和音色 bucket。六张 public 传书/福利相关表均已开启 RLS；统计表另在独立 schema 管理。此前生产未改动，2026-12-08 统计部署例外见顶部记录。
- 运营后台源码在 `personal-site/admin/`，测试后台已上线：`https://www.wildgrassx.com/admin`。2026-11-27 已验证浏览器管理员登录、真实汇总加载、音色视图及退出；390px 宽度无页面横向溢出、无 JS 错误。页面显式标注测试环境，默认公开连接配置在 `test-deployment-config.js`，仅含测试 URL 与 publishable/anon key，不是私密凭证；构建脚本拒绝切换到其他项目。仍不在官网公共导航或 sitemap 展示，保留 noindex/no-store、CSP、服务端管理员校验。
- 测试统计 CORS 白名单已增加 `https://www.wildgrassx.com`，保留本机 4173/4174；未允许泛域名或 `*`，未改动生产。真实管理员账号仍为 `admin@lucidread.test`，密码沿用本机受限凭据文件，不提交 Git。
- 管理员密码、服务角色密钥和部署凭证不能写进本文件或 Git。测试管理员凭证仅在本机 `~/.config/lucidread/test-admin-txjgilxfwoxwplwrtgvj.json` 等受限配置中，保持 `0600`；不得把这些本机路径当成 CI 可用配置。

### 本阶段核心产出

- 用户统计：客户端同意/拒绝、独立随机身份、持久队列、批量上报、页面与阅读/听书计时；服务端字段白名单、限流、去重、日汇总、保留与维护；后台聚合视图及音色统计源码。
- 欢迎授权弹窗：品牌 Logo、系统中英文、深浅色与 VoiceOver；按钮为“同意并继续 / 暂不允许”，英文为 `Allow & Continue / Not Now`。拒绝仅阻止统计，不退出 App，不影响阅读、听书或购买。欢迎语不能替代清晰的可选统计说明。
- 听书仅保留 Apple 系统语音；英文离线方案于 2026-12-01 按用户最终决定移除，历史开发/测试包不代表现有能力。
- 声音选择统一为 `VoiceSelectionView.swift`，设置和听书共用。保留 Moira、Samantha、Tessa、Daniel、Fred、Rishi，按实际可用情况取最高质量；UI 白名单不限制底层语言匹配。
- 2026-11-30 修正系统质量映射：使用 Apple SDK `.default`/`.enhanced`/iOS 16+ `.premium`，对应内部 medium/high/higher；禁止恢复错误的 0 起始数字映射。系统行展示中英文“标准/增强/高品质”，并与名称合并为单一 VoiceOver 焦点；未知质量不伪造标签，System Default 不宣称 Premium。系统声音下载由 iOS 管理，应用仅提供说明与 Apple 链接，不使用私有设置 URL；返回前台重查声音列表，不自动修改当前选择，服务/听书 VM 不能再使用初始化时的过期声音快照阻止刚下载的音色。
- 手势帮助已采用用户确认的 A 高对比手部插画，七类 PNG 在 `Assets.xcassets/Help*` 中；中指略长、手指数和箭头方向必须正确，Scrub 保持正常 Z 字方向。图示放大展示，不能替代原有的中英文文字及合并旁白描述。
- 测试环境联调：音色下载、统计接收/去重/汇总、设备注册、固定传书码、网页验码、收件箱、福利查询均已验证。线上测试页已实际上传合成 TXT，测试数据库存在对应待接收记录，上传后保留传书码；不等于所有真实书籍和真机流程均已验收。

### 系统语音唯一方案（2026-12-01 最终决定）

- 用户明确终止 ONNX / Kokoro / sherpa-onnx 路线；覆盖此前共享模型随包、四内置/七下载音色、固定推理版本、预缓存与性能实验的全部约束。不能依据历史文档重新引入。
- 仅保留 Apple AVSpeechSynthesizer，经 Readium AVTTSEngine 播放。删除混合引擎、离线下载/试听/实验入口、CPU/XNNPACK 实验工厂、大模型、音色包、两个本地 Swift Package 和原生框架；不改成云端 TTS 或其他第三方模型。
- 原 Packages/OfflineVoiceKit、Packages/OfflineVoiceRuntime、PureVoice/Resources/OfflineSpeech、prototypes/OfflineSpeechLab 和资源准备脚本已移至本机废纸篓供人工恢复历史，不再构建或打包。已有历史归档不改写。
- 系统选择器为 PureVoice/Features/Speech/VoiceSelectionView.swift，设置/听书共用。保留 System Default、六命名声音按设备可用性取最高质量、Standard/Enhanced/Premium 标识、下载指引、返回前台刷新和整行 VoiceOver。底层自动语言匹配不受 UI 白名单限制，不能破坏中文。
- SystemVoiceMigration.swift、ReaderPreferences.sanitized、PreferencesStore 只把 lucidread.kokoro. 前缀的全局/单书旧选择迁为系统默认并持久化；不重置语速、书籍、进度、语言/字体和其他偏好，Apple voice identifier 不改写。
- 启动后台清理 Application Support/LucidRead/OfflineVoices 和严格匹配原 UUID 命名的临时 speaker bank/provider config；失败不阻断启动，下次重试。不得删除 Books、Analytics、传书身份或整个 Application Support/tmp。
- 声音弹层关闭后恢复原播放意图；原先暂停、期间手动停止/暂停、系统中断或耳机拔出不能误恢复。系统语速变化不人为暂停。章节走可读章节导航、跳过目录，共享进度不变。
- AV factory 和 RateApplyingAVDelegate 继续 nonisolated/线程安全，不得重新引入 MainActor 崩溃。
- 2026-12-01 大 XHTML 首次听书加速：ReadiumContainer 通过 Readium ContentService 扩展处理 256 KiB–4 MiB、段落型 HTML，使用已锁定的 SwiftSoup 2.13.6 线性构造结构 CSS selector，不再逐节点扫描同级元素。解析在可取消 detached task 中；上限 20,000 段 / 100,000 节点 / 深度 64，保留语言、旧 CSS/锚点恢复和共享 locator。复杂结构、段外正文、段内语言变化、非法 selector、未知长度等回退 Readium 原解析器，不改 EPUB、书籍路径或导航/TTS 引擎，不引入第三方语音模型。恢复/跟随听书位置的自动导航不报“所选章节”错误；异步失败仅对仍为最新的手动请求上报。真实本地样本的首次正文提取由约 45.75 秒降到约 0.16 秒（Debug 模拟器，不是实际首声/真机保证）。详细计划见 docs/superpowers/plans/2026-12-01-large-epub-speech-startup.md。
- 新音色统计只使用 system；历史枚举仅用于旧队列/后台解码，不创建离线下载/试听事件。不回滚数据库、不清理服务器 bucket 或历史统计，旧 TestFlight 客户端可能仍使用它们；外部删除须另获授权。
- 产品预检：node tools/validate-system-speech-app.mjs <app>；归档预检：node tools/validate-archive.mjs <archive>。必须无 ONNX / Sherpa / Kokoro 模型、框架或链接，环境仍 test。旧 tools/voices 命令退役。
- 目录导航必须保留完整 HREF 的 fragment：Readium 的 linkWithHREF 可能只返回去掉锚点的资源链接，不能直接拿它替代原选章地址。ReaderNavigationRequest.resolvedLink 在验证资源后恢复完整请求 HREF，支持同一 XHTML 内的章节锚点。
- 旧资源/性能/许可/dSYM 文档已标注历史退役。当前计划：docs/superpowers/plans/2026-12-01-retire-onnx-voices.md。

### 统计契约与隐私红线

- 客户端入口为 `PureVoice/Features/Analytics/`；服务端为 `supabase/functions/analytics/`，迁移为 `20261125151659_analytics_foundation.sql` 和 `20261126034824_offline_voice_analytics.sql`。客户端枚举、服务端 schema、数据库约束和后台汇总必须同步演进。
- 用户同意前不生成统计身份、不记录、不上报；拒绝或撤回不限制任何核心/付费功能。撤回清空待传队列并取消在途请求，但不能声称撤回了已送达数据。
- 统计身份独立于传书身份；不上传正文、朗读内容、书名、作者、文件名/路径、传书码、硬件号、设备原始语音 ID、原始异常或 VoiceOver 状态。持久随机身份仍可关联统计，不能宣称其完全不可关联。
- 音色事件固定为 `voice_selected`、`voice_preview_result`、`voice_download_started`、`voice_download_result`、`voice_deleted`、`voice_playback_started`、`voice_usage_duration`，仅固定音色 ID、操作 UUID、枚举结果/错误与有界秒数。系统音色统一为 `system`。
- 异步音色操作携带 consent epoch；撤回后或重新同意后，旧任务不得补发。缓冲不累计时长或重复播放开始；音色时长是既有听书时长的拆分，不再次加进总时长。
- App 端采用 uptime 差值计时，服务端按北京时间自然日汇总；日期字段保持 UTC ISO 8601。暂停/加载/失败不计听书，后台实际播放不计阅读页面时长。
- 本地队列上限为 2,000 条、2 MiB、7 天，每批最多 50 条；原始事件最多 60 天，日汇总与最小身份元数据最多 2 年。修改保留期限须同步维护任务、披露与测试。
- 生产统计于 2026-12-08 获用户明确授权启用，官网政策、欢迎文案与包内隐私清单已同步；App Store 隐私问卷仍待正式提审前核对。以后修改采集字段须继续同步所有披露与服务端白名单，不能只改 URL 或客户端。

### 验证基线与未完成项

- 2026-12-01 大 EPUB 首次听书与导航反馈修复后：308 项单元测试通过、1 项本地 opt-in 诊断跳过，无失败；真实本地书籍诊断另已通过，含 CSS 定位恢复。Debug/Release 模拟器构建及系统语音唯一产物检查通过，仍为 test。详情见大 EPUB 启动计划；未上传 Connect，未替代真机/手动 VoiceOver/实际首声验收。

- 2026-12-01 移除第三方离线语音后：304 项 Debug 主应用单元测试通过，无跳过/失败；全新目录的 Debug/Release 模拟器构建均通过且为 test，产物检查无 ONNX/Sherpa/Kokoro 资源、框架或链接，Release 符号检查亦无原生推理符号。Node 防回退测试通过；已安装启动模拟器且未卸载/重置数据。未上传 Connect，未做真机/手动 VoiceOver/后台验收。旧测试数和旧模型包仅为历史，不能当作当前功能。证据见移除计划。

- 2026-11-30 朗读加固：主应用单元测试 308 通过、1 项可选网络测试跳过；另增真实资源缺失回调测试 1 项通过；OfflineVoiceKit 14 项通过；Debug 模拟器构建通过。未重跑完整 UI，先前 7 项 UI 失败仍待处理。当前改动未上传 Connect。记录见 `docs/superpowers/plans/2026-11-30-offline-speech-stabilization.md`，候选评估见 `docs/version-planning/V1.1.0-speech-engine-evaluation.md`。
- 2026-11-30 系统声音质量展示后，主应用单元测试更新为 314 通过、1 项可选网络测试跳过；Debug 模拟器构建通过。真实标准声音错误映射有红绿测试证据，新增三级映射/排序/中英文标签/动态声音可选且不改旧偏好测试。真机下载及 UI/VoiceOver 完整验收仍待用户复测，不因这些单元结果宣称 Premium 已安装或所有音色都提供高品质。

- 本阶段记录过主应用 290 项测试通过、OfflineVoiceKit 9 项通过、服务端 schema 19 项通过；后续欢迎页/环境切换另跑针对性测试。以上是对应时间点的证据，不能替代下一次代码变更后的验证。
- 2026-11-30 按秒缓存及播放意图改动后，Debug 主应用单元测试 319 通过、1 项网络测试跳过，OfflineVoiceKit 18 通过；显式 Debug 模拟器构建通过并安装，环境仍为 test。实际离线 fixture 验证上下章、调速、换音色自动延续和跨章顺序；未做手动 VoiceOver/UI 或真机验收。完整证据及归一化合成耗时见 `docs/superpowers/plans/2026-11-30-duration-buffer-and-playback-intent.md` 和 `docs/version-planning/V1.1.0-speech-engine-evaluation.md`。
- Debug 与 Release 模拟器构建均已通过，包内 `LucidReadServiceEnvironment` 验证为 `test`。线上正式页仍连接生产，测试页连接测试，已检查中英文、深浅色与手机无横向溢出。
- 真机门槛仍未完成：至少 30 分钟锁屏连续听书、低配设备首句延迟/内存/耗电/发热、长文本后段暂停恢复、音频中断及 VoiceOver 全流程。不得宣称已具备正式发布验收。
- 后台 UI 独立部署、统计流程覆盖/披露审查、生产资源与许可验收仍需按各详细计划推进，不能把整个 V1.1.0 标记完成。
- 当前路径含冒号，会影响 Swift 依赖 `.d` 文件解析；可同步源文件、项目及 Packages 到纯 ASCII 临时路径构建，不移动用户仓库，也不把临时绝对路径写入项目。最近验证使用 `/tmp/lucidread-v110-main-check` 和 `/tmp/lucidread-v110-main-derived`。
- 最近测试设备为 iPhone 17 Pro / iOS 26.5。多 runtime 情况下显式指定 OS；本机 Xcode 27.2 通过 Device Hub 管理模拟器，不能假定 `Simulator.app` 路径仍存在。
- 详细记录：`docs/version-planning/V1.1.0-service-environments.md`、`V1.1.0-offline-voices-delivery.md`、`V1.1.0-analytics-deployment.md`；后两者也在同一目录。早期规划中“统计未接入/离线 TTS 未实现”等状态已过时，须以当前代码、部署验证和本节为准。

## V1.0.0 历史基线

以下保留 LucidRead / 简声 iOS 1.0.0 阶段的核心产出、技术决策、踩坑结论与后续开发红线。历史版本号和交付结果仅用于追溯，当前环境及 1.1.0 交付状态以上文为准。

## 核心功能产出

本阶段完成了一个面向盲人和视弱群体的极简无障碍阅读器，并已以 `1.0.0` 版本提交 App Store Connect。核心目标是降低小说阅读与听书的操作复杂度，同时把 VoiceOver、TTS、本地导入和网站传书作为一等功能。

主要业务逻辑与页面如下：

- 书架首页：支持品牌栏、帮助入口、刷新网站传书、继续阅读、三列“我的书籍”布局、书名两行保留、阅读进度展示、长按/VoiceOver 自定义操作重命名与删除。
  - `PureVoice/Features/Library/LibraryView.swift`
  - `PureVoice/Features/Library/LibraryViewModel.swift`
  - `PureVoice/Features/Library/BookRow.swift`
  - `PureVoice/Features/Library/ContinueReadingSection.swift`
  - `PureVoice/Features/Library/LibraryNavigationBarStyle.swift`

- 阅读页：基于 Readium 展示 EPUB，支持上下滚动与左右分页语义、阅读主题、阅读字号、控制层浮层、章节选择、朗读位置跟随、听书模式下降低 VoiceOver 正文干扰。
  - `PureVoice/Features/Reader/ReaderView.swift`
  - `PureVoice/Features/Reader/ReaderViewModel.swift`
  - `PureVoice/Features/Reader/EPUBNavigatorController.swift`
  - `PureVoice/Features/Reader/ReadiumContainer.swift`
  - `PureVoice/Features/Reader/ReaderToolbar.swift`
  - `PureVoice/Features/Reader/PublicationService.swift`

- 听书功能：支持本地 TTS、语速调节、设备已下载语音库枚举、后台音频、锁屏远程控制、上一章/下一章、Magic Tap 与 VoiceOver 手势、朗读进度持久化。
  - `PureVoice/Features/Speech/ReadiumSpeechService.swift`
  - `PureVoice/Features/Speech/ListeningView.swift`
  - `PureVoice/Features/Speech/ListeningViewModel.swift`
  - `PureVoice/Features/Speech/SpeechService.swift`
  - `PureVoice/Features/Speech/SpeechSessionCoordinator.swift`
  - `PureVoice/Features/Speech/RemoteCommandController.swift`
  - `PureVoice/Features/Speech/MiniPlayerView.swift`

- 本地导入：支持 TXT、EPUB；支持从系统“打开方式”进入 LucidRead 后导入；TXT 支持编码识别、智能分章、转换为规范 EPUB 后进入统一阅读链路。
  - `PureVoice/Features/Import/ImportView.swift`
  - `PureVoice/Features/Import/ImportCoordinator.swift`
  - `PureVoice/Features/Import/ImportPipelineConverter.swift`
  - `PureVoice/Features/Import/ExternalDocumentImporter.swift`
  - `PureVoice/Features/Import/DocumentPicker.swift`
  - `PureVoice/Features/Import/BookFormatDetector.swift`
  - `PureVoice/Features/Import/TXT/TXTDecoder.swift`
  - `PureVoice/Features/Import/TXT/ChapterParser.swift`
  - `PureVoice/Features/Import/TXT/EPUBBuilder.swift`

- 网站传书：App 固定生成长期有效传书码；网页上传 TXT/EPUB 后，App 在书架刷新即可接收；上传文件保留 72 小时；支持 Supabase 存储、验证、下载、清理任务与服务端福利授权预留。
  - `PureVoice/Features/WebTransfer/TransferIdentityStore.swift`
  - `PureVoice/Features/WebTransfer/WebTransferClient.swift`
  - `PureVoice/Features/WebTransfer/WebTransferView.swift`
  - `PureVoice/Features/WebTransfer/WebTransferViewModel.swift`
  - `supabase/functions/transfer/index.ts`
  - `supabase/functions/transfer-web/index.html`
  - `supabase/functions/transfer-cleanup/index.ts`
  - `supabase/migrations/20260722082037_create_web_transfer.sql`
  - `supabase/migrations/20260722122352_web_transfer_limits.sql`
  - `supabase/migrations/20260730094814_server_grant_entitlements.sql`

- 设置页：支持中英文应用语言、应用字体小/中/大/极大、阅读偏好、深色/浅色/护眼主题、订阅入口、隐私条款、服务条款、版本号与检查更新入口。
  - `PureVoice/Features/Settings/SettingsView.swift`
  - `PureVoice/Features/Settings/ReaderPreferences.swift`
  - `PureVoice/Features/Settings/PreferencesStore.swift`
  - `PureVoice/Core/Models/AppVersionInfo.swift`
  - `PureVoice/Core/Models/LegalDocument.swift`

- 订阅与付费墙：新设备 3 天免费；到期后在进入阅读或听书播放时拦截；支持月订阅、年订阅 7 天试用、永久买断、恢复购买；预留服务端 `lifetime-free` 福利授权。
  - `PureVoice/Features/Purchases/PaywallView.swift`
  - `PureVoice/Features/Purchases/StoreKitPurchaseManager.swift`
  - `PureVoice/Features/Purchases/PurchaseAccessStore.swift`
  - `PureVoiceTests/PurchaseAccessStoreTests.swift`

- 内置审核书籍与资源：为审核准备默认内置书籍；品牌图标、深色图标、帮助图标、刷新图标、导入/网络/复制 SVG 均已接入资产目录。
  - `PureVoice/App/BundledBookInstaller.swift`
  - `PureVoice/Resources/BundledBooks/pg79182-images-3.epub`
  - `PureVoice/Resources/Assets.xcassets/BrandLogo.imageset/`
  - `PureVoice/Resources/Assets.xcassets/BrandLogoDark.imageset/`
  - `PureVoice/Resources/Assets.xcassets/HelpAction.imageset/`
  - `PureVoice/Resources/Assets.xcassets/RefreshAction.imageset/`

## 架构与技术决策

技术栈与模块原则：

- 客户端使用 SwiftUI + Swift Concurrency + Core Data + Readium + AVFoundation / AVSpeechSynthesizer 体系。
- EPUB 与阅读导航统一走 Readium；TXT 通过本地转换为 EPUB 后进入同一阅读链路，不再维护两套阅读器。
- 数据持久化以 `BookRepository` 抽象为边界，Core Data 为生产实现，测试使用内存或 recording fake。
- 文件持久化通过 `BookFileStore` 管理。App 更新后不能依赖旧 bundle/container 绝对路径，必须通过可迁移、可重定位路径恢复书籍文件。
- App 依赖统一从 `AppDependencies` 注入，避免页面直接 new 复杂服务。
- 书籍导入、阅读、听书、设置、传书、订阅分模块拆分，目录以 `PureVoice/Features/<Feature>` 为边界。
- UI 需要同时服务普通视觉用户与 VoiceOver 用户。极简指的是功能路径极简，不代表视觉设计粗糙。
- 服务端使用 Supabase Edge Functions + Postgres + Storage + Cron；GitHub Pages/静态页作为传书网页入口方案之一。
- StoreKit 作为订阅底层方案；当前保留将来接入 RevenueCat 的可能，但客户端不能被 RevenueCat 强绑定。

绝对不能推翻的历史决策：

- 不能把盲人核心操作依赖复杂视觉 UI。Magic Tap、三指滑动、Scrub、自定义操作等 VoiceOver 标准机制是核心体验。
- 不能引入广告、登录注册、信息流、视频、音频平台化等复杂功能。LucidRead 必须保持纯阅读/听书。
- 不能使用 iPhone IMEI、IDFA 或需要额外授权的设备标识。传书 ID 必须是 App 本地生成的随机稳定 ID，不是硬件号。
- 传书码必须长期固定，不应每次打开或每次上传后变化；网页端上传成功后也不能清空本次输入的传书码。
- 网站传书的 Storage 路径必须使用安全 ASCII 结构，例如 `设备ID/上传ID/book.epub`，避免中文文件名、括号、空格等导致 Storage 或 URL 编码问题。上传 ID 保证同设备多次上传不冲突。
- 书架刷新必须能直接接收网站传书，不应要求用户进入导入页才能接收。
- 听书进度与阅读进度必须共享并持久化。暂停、关闭听书、App 进入后台、杀进程前后的恢复逻辑不能回到章节首页。
- 后台朗读必须使用 audio background mode，并正确配置音频会话。开始朗读时不应与其他音乐混播。
- Readium TTS 相关闭包和 delegate 不能继承 MainActor 隔离；Readium 可能在后台 cooperative queue 调用播放引擎。
- 听书章节切换必须跳过目录页、TOC、Contents 等导航资源，不能朗读目录章节名导致卡在目录。
- App Store 版本号当前为 `1.0.0`，本阶段提交 build 为 `2026073004`；后续上传 App Store Connect 必须递增 `CFBundleVersion`。

## 踩坑与未决问题

已解决的隐蔽 Bug：

- 文件大小误判：导入 41.6MB TXT 时被误报超过 250MB，后续导入逻辑需要始终使用真实文件大小而不是错误的中间数据大小。
- EPUB/TXT 分章误识别：部分小说前 1-221 章被识别为“序章”，导致超长章节。已增强章节解析，但分章仍是启发式算法，不可假设所有盗版/精校文本格式统一。
- 上下滚动模式错误：曾经把“滚动”做成横向平滑分页。最终语义必须是“左右分页”和“上下滚动”两种不同阅读模式。
- 阅读主题丢失：分页与滚动切换时曾丢失深色/护眼主题。阅读主题属于阅读偏好，切换布局不能重置。
- 深色模式不一致：系统深色 + 跟随系统时，阅读页曾仍显示浅色。当前规则是系统深色对应深色主题，系统浅色对应护眼主题，除非用户手动选择主题。
- 顶部/底部安全区颜色割裂：深色和护眼模式下，状态栏和底部控制区必须跟随主题，不能突然出现白条。
- 听书进度不同步：听到第 N 句后退出再进入曾回章节首或更早句子。当前必须以朗读 locator/range locator 持久化为准。
- “无法定位到所选章节/无法跟随当前听书位置”频繁弹窗：当正在听 A 书而打开 B 书时，不跟随是正常状态，不能持续弹错误提示。
- Readium TTS Swift 6 崩溃：`ReadiumSpeechService` 为 `@MainActor`，但 `PublicationSpeechSynthesizer.engine` 会在后台队列调用 `engineFactory`。修复为 `nonisolated makeSpeechEngineFactory`，并让 `RateApplyingAVDelegate` 线程安全且非 MainActor。
- 听书时目录页卡住：部分 EPUB 的 reading order 或 TOC 包含目录资源，朗读时会一直读目录名。已通过 `PublicationReadingFilter` 和 `ReadiumSpeechService` 跳过导航资源，但 EPUB 结构复杂，仍需对异常书籍持续加 fixture。
- VoiceOver 焦点碎片化：书架卡片必须合并封面、书名、作者、进度为单一 accessibility focus，否则盲人浏览成本过高。
- 听书时 VoiceOver 与 TTS 双声道冲突：听书模式下正文文本不应被 VoiceOver 当成可读焦点，按钮和控制项仍必须可访问。
- 阅读控制层遮挡：浮层不能把阅读内容向下挤压，否则文字位置变化会破坏阅读/朗读同步。
- App 更新后书籍失效：不能依赖安装包路径或旧容器绝对路径，必须保证导入书籍在 Documents/Application Support 中可恢复。
- Supabase Edge Function 直接返回 HTML 时浏览器显示源码：需要正确 Content-Type；后来传书页改用独立静态部署规避了部分 Edge Function HTML 展示问题。
- Supabase CLI/Docker 部署受本机路径、网络和 TLS 影响不稳定。线上静态页 + Supabase API 是更稳的分离方式。

可能成为技术债的临时兼容方案：

- 分章规则、目录过滤、导航资源识别仍是启发式，需要沉淀更多真实 EPUB/TXT 样本测试。
- StoreKit 当前保留本地/接口抽象和截图价格兜底，真实产品状态、价格、本地化、试用资格仍依赖 App Store Connect 配置和沙盒验证。
- 服务端 `lifetime-free` 福利授权已有迁移与接口方向，但仍需补齐管理后台、审计、撤销与缓存策略。
- 网站传书当前主要面向家人辅助上传，上传限制、防刷、清理、安全策略要继续强化，测试阶段曾临时放宽每日 3 本限制。
- UI 多语言已覆盖核心文本，但部分异常提示、法律文本、帮助文本仍需逐项审校英文表达。
- Readium 目录过滤目前以标题与 href 特征为主，若 EPUB 把正文错误标为 nav/toc，可能需要更细的内容密度判断。
- App Store Connect 上传流程依赖本机 Xcode 登录与自动签名，CI/CD 尚未固化。

## 下阶段（vX.X+1）开发红线

后续版本开发必须遵守以下红线：

- 不得破坏 `1.0.0` 已提审的产品定位：无广告、无注册、无复杂内容平台，只做本地小说阅读、听书、导入和传书。
- 不得引入需要额外隐私授权的设备唯一标识。传书 ID 必须继续由 `TransferIdentityStore` 生成、长期保存、可复制，但不可频繁变化。
- 不得让网站传书码在上传成功后自动清空；网页端本次会话必须保留传书码。
- 不得把网站传书接收入口藏到导入页。书架刷新必须是主要接收路径。
- 不得绕过 `BookRepository`、`BookFileStore`、`AppDependencies` 直接操作持久化文件或全局单例。
- 不得在阅读和听书之间维护两套进度。任何进度更新必须能回写 `ReadingPosition`，并能被书架、阅读页、听书页共同读取。
- 不得把 Readium/AVFoundation 的后台回调闭包标成或隐式继承 `@MainActor`。所有可能被 Readium 后台调用的 factory/delegate/helper 必须是 `nonisolated` 或明确线程安全。
- 不得把 `RateApplyingAVDelegate` 改回 `@MainActor` 或普通非线程安全状态；这是已验证的崩溃根因。
- 不得用 `synthesizer.previous()` / `synthesizer.next()` 直接实现章节切换。章节切换必须走可读章节导航，跳过目录资源。
- 不得让“听书时打开另一本文档无法跟随位置”弹出错误提示。这属于正常跨书状态，应静默处理。
- 不得让阅读控制层改变正文布局高度或挤压阅读页。浮层必须覆盖显示，显示/隐藏不能造成正文重排。
- 不得让听书 mini player 在停止时占据无意义空白或成为 VoiceOver 焦点。
- 不得让书架图书卡片拆成多个 VoiceOver 焦点。卡片 accessibility label 必须包含书名、作者、进度，双击进入阅读。
- 不得把 VoiceOver 手势替换成自定义冲突手势。优先使用 Magic Tap、accessibilityScroll、accessibilityAction、accessibilityCustomActions、escape/scrub。
- 不得在听书模式下让正文文本继续被 VoiceOver 朗读。听书时正文应避免成为 VoiceOver 文本焦点，控制按钮除外。
- 不得让应用字体设置影响阅读正文字号。应用字体小/中/大/极大只影响非阅读正文 UI；阅读字体由阅读设置独立控制。
- 不得让首次安装默认应用字体不是中等。默认阅读主题需要符合系统主题规则：跟随系统时，系统深色对应深色，系统浅色对应护眼。
- 不得引入未测试的 EPUB/TXT 解析变更。任何分章、目录过滤、阅读定位改动都必须增加 fixture 或单元测试。
- 不得上传重复 `CFBundleVersion` 到 App Store Connect。每次提交 Connect 前必须递增 build number。
- 不得提交未本地构建通过的包。最低验证为 `xcodebuild build -scheme PureVoice -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`；涉及核心逻辑时必须跑对应测试。
- 不得在未说明风险的情况下大规模重构 SwiftUI UI。这个项目的无障碍交互优先级高于视觉微调。
- 不得把 Supabase RLS、Storage 路径、上传有效期、防刷策略随意放宽到生产环境。测试放宽必须有明确回滚点。
