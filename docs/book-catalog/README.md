# V1.2.0 英文精选内容交付

2026-12-12 新增 [F2 封面首页与附页清理](f2-cover-and-cleanup-2026-12-12.md)：123 本均另存各书 `f2/`，加入压缩封面首页、清理包内未使用的推广页。[F2 预览](../../output/book-catalog-v1.2.0/books/index-f2.html) · [F2 目录](catalog-us-123-f2.json)。原 F1 与已发布测试书城未覆盖。

最新补充：[推荐书单核对与新增三本](supplement-2026-12-11.md)；本地扩展至 **123 本**，原 120 本测试发布版本保持不变。[123 本预览](../../output/book-catalog-v1.2.0/books/index-123.html) · [123 本本地目录](catalog-us-123.json)。

范围：120 本英文精选候选，美国优先。书籍免费提供下载，阅读和听书继续使用现有 3 天试用及订阅规则。

- [F 优化基线](epub-f-baseline.md)与[120 本交付报告](optimization-f-report.md)：当前采用的全库规则与逐书输出。
- [本地书库预览](../../output/book-catalog-v1.2.0/books/index.html) · [逐书文件索引](../../output/book-catalog-v1.2.0/books/README.md)。
- [120 本书单](catalog-us-120.md)：分类、作者、字数、来源和本地 EPUB 链接。
- [首屏编辑推荐 20 本](editors-picks-20.md)：各书的选书理由。
- [JSON 目录](catalog-us-120.json)：结构化元数据、许可证据、固定来源版本、文件 SHA-256 和逐书 QA。
- [CSV 目录](catalog-us-120.csv)：原始打包阶段的历史筛选表（UTF-8 BOM / CRLF），不作为当前 F 文件大小或发布校验值来源；当前值以 JSON 和逐书 metadata 为准。
- [F 版：五种 AI 封面与精简附页](comparison-5-f.md)：最新五本样书，删除插图索引，合并来源许可，导出配套书城封面。
- [D 版：前置排版与完整封面、AI 封面 E 版](comparison-5-d.md)：5 本 D EPUB、书城封面包及 Alice 新封面试用。
- [C 版：精简独立页面](comparison-5-c.md)：减少扉页、半扉页及独立卷名页。
- [5 本 A/B 排版对照样书](comparison-5.md)：当前版与紧凑版、导入说明及压缩包。
- [实际准备结果](preparation-report.md)：完成数量、大小、检查结果和发布前门槛。
- [执行计划](../superpowers/plans/2026-12-09-curated-english-books.md)。

## 本地素材

项目根目录 `output/book-catalog-v1.2.0/books/<id>/` 保存 `book.epub`、封面、完整 `LICENSE.md`、原始 `content.opf`、逐书 `record.json`，以及已运行的 EPUBCheck 报告。源码快照在同级 `sources/`。大文件目录已加入 `.gitignore`，应另行备份；Git 中的书单不会自动携带这些素材。

源文件来自 Standard Ebooks 官方 GitHub 仓库；两个插图版使用固定 commit 的稀疏检出，只保存打包必需的源码和封面，未取得或使用受限的官方 feed。其他快照来自公开 codeload。每本均保留来源声明的美国公版/贡献 CC0 证据，不将该判断扩展为全球许可。

当前 `books/<id>/book.epub` 为 F 基线优化版，配套新 AI 封面、简介和书城元数据；原始源码打包版已保存在各书 `original/` 中。源声明及其 `normalizations` 保留为来源记录，不能将它当成当前优化的完整改动清单。当前版不是 Standard Ebooks 官方发行，尚未执行简声真机读听/VoiceOver 全库验收。

## 维护与复核

```sh
output/book-catalog-v1.2.0/tooling/cover-venv-arm64/bin/python -m unittest discover -s tools/book-catalog -p 'test_*.py' -v
output/book-catalog-v1.2.0/tooling/cover-venv-arm64/bin/python tools/book-catalog/verify_catalog_f.py
```

F 批量工具和续跑方式见基线文档。`prepare_catalog.py` 用于原始源码打包，不要在当前交付目录中重新运行并覆盖优化版；更新源版本应另建版本目录。更新当前书城目录也不能自动替换用户正在阅读的版本。

## 上架交接

本地来源条目保持 `publication_status=draft`、`download_url=null`。2026-12-11 已经显式测试审核参数生成独立 120 本测试运行时目录并上传，未修改来源草稿；全库 Readium 打开与章节定位检查通过。真机读听/VoiceOver 和生产许可、地域/预算审批仍待完成，详见 [书城发布验收](../version-planning/V1.2.0-bookstore-release.md)。公开地址本身不构成地区限制。更新目录不得上传用户的具体书目、重置试用或改变系统语音唯一方案。
