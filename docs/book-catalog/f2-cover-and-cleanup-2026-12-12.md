# F2：123 本封面首页与附页清理

2026-12-12，本地完成；未发布、未替换测试书城目录，未修改 App。

## 核对结果

- 全部 123 本 F1 的阅读顺序、所有包内 XHTML 和外部链接已扫描。阅读顺序中的来源/许可已集中在末尾；未发现第三方捐赠、Patreon 或赞助 URL。
- 发现 122 本仍在 ZIP/manifest 中保留不参与阅读的旧 Imprint，含志愿项目介绍及网站推广。F2 删除这些旧页，同时移除已被书末说明替代的 titlepage/halftitlepage，以及不再引用的旧封面/标题/标志 SVG；共移除 685 个资源。完整原包仍单独归档。
- 普通正文里的 donation 等词属于作品内容，不作为推广删除。所有保留的正文、诗歌、题记、序言、注释、插图、CSS 与原目录均保持 F1 字节一致。
- 书末保留简短 Source & License：作者、译者/插画者、底本与扫描来源、美国公版范围，以及适用的 CC0 链接。Project Gutenberg 来源的《海底两万里》继续使用独立的历史译本说明，不套用 Standard Ebooks/CC0。

来源链接与捐赠推广应区别处理。[Project Gutenberg 官方许可说明](https://www.gutenberg.org/policy/license.html)明确将致谢、参考资料及 colophon 中的来源链接列为不构成商标使用的示例。因此这里保留出处和必要许可，不一律删成仅剩 Public Domain。上述清理不构成 App Store 审核通过保证，也不把美国公版判断扩展到全球。

## 封面首页

- 每本在原阅读顺序前仅增加一个 Cover 页面；后续阅读顺序完全不变，Source & License 仍是末尾。
- 使用现有带书名/作者的 AI 封面，Progressive JPEG，尺寸上限 800×1200；细节较多的书按压缩结果使用 720×1080、640×960 或 600×900。不放大素材。
- 封面等比完整显示，SVG 使用 `xMidYMid meet`。整页指阅读器正文显示区域；屏幕与 2:3 封面的比例不同会留边，不拉伸、不裁掉书名。正文仍为可重排 EPUB，没有将全书变成固定版式。
- 首页与 OPF cover-image 复用同一张 JPEG，包内没有再复制一份封面。保留书城主图/缩略图及高分辨率 AI 原图。
- 内嵌封面 57.0–180.0 KiB，中位数 172.2 KiB。123 本 EPUB 总体积由 287.3 MB 降至 98.7 MB，减少 65.7%；每本均比 F1 更小。

## 文件与版本

- [F2 全库预览](../../output/book-catalog-v1.2.0/books/index-f2.html)
- [F2 本地目录](catalog-us-123-f2.json)
- [逐书审计、体积与校验结果](../../output/book-catalog-v1.2.0/f2-verification.json)
- [123 本运行时草稿导出](../../output/book-catalog-v1.2.0/runtime-catalog-123-f2-draft.json)
- [Pride and Prejudice 样书](../../output/book-catalog-v1.2.0/books/se-3fa468545efdf1bf/f2/book.epub)

每本的新文件均在 `output/book-catalog-v1.2.0/books/<id>/f2/`：

| 文件 | 用途 |
| --- | --- |
| book.epub | 带首页封面的 F2 书包 |
| cover-embedded.jpg | 书包内嵌封面同字节文件 |
| metadata.json | 保留原简介、分类、来源/许可，更新文件版本与校验和 |
| verification.json | 清理前后链接审计、删除资源、正文保持及压缩记录 |
| epubcheck-f2.json / .log | EPUBCheck 报告 |

原 `books/<id>/book.epub` 为 F1，不覆盖；原书城封面、原 `original/`、来源存档及 120/123 本 F1 目录不变。已对 492 项 F1/原书/封面主图校验和复核通过。F2 使用新包标识和 `lucidread-epub-f-2.0.0` 版本，书目 ID 保持不变；运行时导出使用独立 `/f2/` 路径，并保留原版与 F1 的 SHA/包标识关联，不覆盖 `/f1/`，不自动替换用户已导入版本或迁移进度。

## 验证边界

123 本结构、目录内链/锚点检查及 EPUBCheck 5.4.0 均通过，零错误、零警告。逐书确认阅读顺序只前插封面、原保留资源字节不变、封面仅一张且符合压缩上限。42 项书库工具回归全部通过，无跳过；123 本 runtime test/draft 只读导出通过，确认独立 F2 路径和原版/F1/F2 三份身份。

尚未完成 F2 在简声真机中的分页/滚动、深浅色、VoiceOver 和朗读检查；不能把格式校验当成这些场景已验收。新文件仅供本地查看/导入，没有上传 Supabase、Connect 或改动付费开关。

复现：使用带 Pillow 的 `output/book-catalog-v1.2.0/tooling/cover-venv-arm64/bin/python tools/book-catalog/build_f2_cover_editions.py`；`--limit 1` 只输出一本，不生成全库目录。脚本只从 F1 读取，输出至各书 f2，保留 F1。
