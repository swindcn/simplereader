# EPUB 优化基线 F

2026-12-12 补充：本地已有 [123 本 F2 增量版](f2-cover-and-cleanup-2026-12-12.md)，增加整页封面并删除包内未使用的旧推广页，输出在各书 `f2/`。F2 内嵌图片改用不超过 180 KiB 的独立压缩 JPEG，首页与 cover-image 共用该图，因此不再与高分辨率 `cover-master.jpg` 字节相同。下文为原 F1 规则，已部署测试目录仍是 F1；F2 尚未发布或完成真机验收。

2026-12-09 用户确认五本 F 版为后续书库优化基线，授权应用于全部 120 本英文候选。

## 内容与版式

- 保留原书正文、诗歌、序言、题记、后记、注释、正文插图与有效链接；不转换成 TXT，不删减作品内容。
- 普通正文采用紧凑段距、合理首行缩进、英文自动断词和两端对齐；阅读器继续控制字体、字号、行高和主题。
- 诗歌保留换行与诗节，避免普通散文缩进；前置题记取消接近整屏的高度、垂直居中和额外窄栏。
- 将标题页、半扉页和出版说明移出正文阅读顺序；仅含卷名的安全独立页合入下一章，保留卷名锚点。不能可靠合并时保留原页，不删卷名。
- 删除 List of Illustrations 索引页及其目录/landmark 入口，保留正文图片、图注和 frontispiece。
- Colophon / Uncopyright 合并成书末简短 Source & License，保留作者、译者/插画者、转录和扫描来源、源版本链接、美国公版范围和 CC0 链接。完整来源 LICENSE.md 同书保存。
- 目录父条目移除时提升保留的正文子条目，禁止误删章节；目录和正文中的资源/锚点链接必须通过校验。

## 封面

- 使用新 AI 封面，包含正确书名与作者；不使用原先无文字底图充当成品封面。
- 按作品选择媒介、构图和配色，避免全库单一模板。统一 2:3 比例和缩略图可读性，视觉风格不强制统一。
- EPUB 中只有一个主 cover-image，并提供兼容封面元数据；嵌入 JPEG 与 cover-master.jpg 字节相同。
- 导出 master（保持生成素材的实际尺寸，不虚假放大）、书城 cover.jpg（700×1050）和 cover-thumb.jpg（280×420）。AI 原图、提示词和生成记录随书保存。

## 每书交付目录

路径：`output/book-catalog-v1.2.0/books/<id>/`。

| 文件 | 用途 |
| --- | --- |
| book.epub | 当前优化版，书名保持正式名称，使用独立版本标识 |
| cover-master.jpg | EPUB 内嵌封面对应主图 |
| cover.jpg / cover-thumb.jpg | 书城列表、详情及缩略图 |
| cover-generated.png / cover-generation.json | AI 原图、提示词、视觉风格与生成来源 |
| metadata.json | 简介、作者、译者、语言、分类、主题、字数、来源、许可、文件版本和校验和 |
| abstract.txt / description.txt / description.html | 英文短简介及长简介，可直接整理至书城 |
| LICENSE.md | 来源完整许可 |
| content.opf / record.json / optimization-f.json | 当前包元数据、完整来源记录与优化/校验结果 |
| epubcheck-f.json / epubcheck-f.log | 当前版校验报告 |
| original/ | 原 EPUB、旧封面、原 OPF、原记录及已有校验报告，不重复覆盖 |

五本样书中需要独立文字排版的封面同时保留可编辑 SVG 与 AI 插画原画。

## 验收和版本边界

逐书核对原文阅读顺序文本、原插图/资源字节、目录顺序、内链与锚点、封面一致性，并运行 EPUBCheck。通过后才写入当前书籍目录。原文件保留，不更新用户已导入的书，不自动迁移阅读位置。

这些是本地书城交付素材；所有书保持 draft、download_url=null。美国优先，其他地区权利待审核。内容免费，阅读/听书沿用 App 的 3 天试用和订阅授权；不能因下载新书重置试用。App、系统语音和线上服务不在本次修改范围内。

## 复现工具

`tools/book-catalog/plan_f_catalog_covers.py` 保存逐书视觉提示，内置 imagegen 每书独立生成；复用已经确认的五本封面。`optimize_catalog_f.py stage` 创建排版中间版，`finish` 验证并输出当前版，`index` 在全部完成后更新目录。生成和转换均可续跑；原始目录快照保存在 `output/book-catalog-v1.2.0/f-work/source-catalog.json`。

工具依赖和本机 Java 位置见既有封面工具说明。`prepare_catalog.py` 是原始源码打包工具，不能用于覆盖当前优化版；要更新源版本，另建版本工作目录并重新验收。
