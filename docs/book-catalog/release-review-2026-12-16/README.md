# 1.2.1 美国书库发行证据核验

日期：2026-12-16。只读核验，不是律师意见或全球发行许可。原索引、EPUB、许可和发布标志未修改，未上传生产资源。

## 结果

- 123 本逐条检查，122 本通过本次证据检查，1 本需单独人工复核。
- 122 本来自 Standard Ebooks：源归档 SHA、固定版本 LICENSE 与旁置存档一致、美国公有领域和 CC0 贡献声明存在；F2 EPUB 与封面 SHA 符合元数据，书末保留来源和许可链接，OPF 书名符合书单。
- 逐书清单见 evidence.csv；机器可读检查及失败原因见 evidence.json。复核脚本：python3 tools/book-catalog/audit_release_rights.py。
- 通过意味着发行方声明和项目产物证据一致，不代表独立证明每篇原文、译文或插图在每个地区均无版权，不把 CC0 贡献声明扩展为全球原文权利。

## 单独复核：《海底两万里》

Project Gutenberg #164 的官方页面注明美国公有领域；项目使用 Mercier 历史英译，保留 12 幅原插图。源包装许可另行存档。当前 F2 来源说明为书末致谢、非背书声明，不能仅因出现 Project Gutenberg 就断言侵权或必须支付版税；官方政策区分致谢引用与商标使用。仍需对照实际源包装、插图来源和收费方式，确认应采用的发行路径，不能套用 Standard Ebooks 的 CC0 结论。

## 发布前必需决定

1. 书库目前只有美国发行依据，服务端尚无可验证的地域限制。不能以语言、Locale 或客户端传入 country 作为安全控制。
2. 明确是否本次只在美国地区上架，并增加与发行范围一致的服务端控制；若保留全球上架，则需分地区书库策略或额外权利审核。
3. 这两个条件满足后，再生成独立的受审发布目录与逐书元数据，不覆盖原 draft 及已发布 F1 地址。
4. 生产发布工具当前最多 120 本，需要对超过上限的目录做显式容量与契约测试，不能绕过或默默截断 123 本。

## 官方参考

- Standard Ebooks 的来源/公有领域及贡献说明：[制作规范](https://standardebooks.org/manual/1.8.8/single-page)；每书具体版本以归档 LICENSE 为准。
- [Project Gutenberg #164](https://www.gutenberg.org/ebooks/164)。
- [Project Gutenberg 许可及商标使用解释](https://www.gutenberg.org/policy/license.html)。
