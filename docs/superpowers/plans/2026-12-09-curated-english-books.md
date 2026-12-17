# V1.2.0 英文精选书库准备执行计划

> **For agentic workers:** 使用当前对话内顺序执行；每项以实际文件和校验结果更新复选框。用户已授权列计划并执行，不额外等待启动确认。

**Goal:** 整理 120 本面向美国的英文精选书，交付可复核书单、来源许可证据、本地 EPUB 候选包、封面及机器校验报告。

**Architecture:** 人工确定标题和分类，通过官方公开 GitHub 源码获取版本与元数据；保留原文和许可，以源码目录打包 EPUB3 候选。目录与本地大文件分离，未经完整验收的版本保持未发布，不使用受限 OPDS 或成品下载路径，不操作生产服务。

**Tech Stack:** Python 标准库、GitHub codeload、XML/ZIP 校验、JSON/CSV/Markdown；Readium/VoiceOver 真机验收为后续上架门槛。

## 交付结构

- `docs/book-catalog/english-selection-120.json`：人工选书种子（来源路径、分类、选书理由）。
- `tools/book-catalog/prepare_catalog.py`：低并发获取、版本/校验和、源码打包、结构检查及导出。
- `docs/book-catalog/catalog-us-120.json` / `.csv` / `.md`：实际获取后生成的目录与可读书单。
- `docs/book-catalog/preparation-report.md`：实际数量、分类、来源、检查和未完成项。
- `output/book-catalog-v1.2.0/`：源码 ZIP、EPUB 候选、封面、逐书许可与检查结果；本地交付，不将书籍大文件纳入 Git。

## Task 1：范围与来源

- [x] 确认美国优先、内容免费、沿用 3 天试用及订阅规则。
- [x] 保存官方 feed/robots/单书许可证据，决定合法公开的获取路径。
- [x] 定义 120 本唯一标题，平衡分类，优先早期英文原著及明确版本的早期英译。

## Task 2：获取与整理

- [x] 对每本从官方 GitHub 仓库取得源码 ZIP；记录 archive SHA-256、快照 commit、获取日期。
- [x] 提取实际 OPF 标题、作者/译者、语言、简介、字数、来源、公版声明、封面和完整 LICENSE。
- [x] 保留正文，按 EPUB OCF 规则打包源码版本；目录 nav 标签兼容改动逐书记录：mimetype 首项且不压缩，其余路径保留；明确不是官网兼容性构建成品。
- [x] 失败项留日志并重试或替换，不能只根据猜测 URL 声称已获取。

## Task 3：校验与交付

- [x] 校验 ZIP CRC、mimetype、container/OPF、manifest/spine/nav、资源引用、正文非空、英文语言及许可证据；保存逐书结果。
- [x] 导出 JSON/CSV/Markdown 和分类统计；验证 120 个稳定 ID/标题唯一、文件存在、校验和匹配。
- [x] 标明来源声明审核、结构检查、EPUBCheck、App/VoiceOver/听书验收各自状态，不能互相替代。
- [x] 更新 V1.2.0 规划，列明发布前门槛和本地文件位置；不上传、合并或部署生产。

## 执行结果（2026-12-09）

- 完成 120 本候选，8 个分类；另列 20 本编辑推荐。
- 实际来源均为 Standard Ebooks 官方 GitHub；3 个无可用源码的原候选已替换，2 本插图书以固定 commit 稀疏检出获取所需文件。
- 120 本结构检查及 EPUBCheck 5.4.0 通过；EPUB 合计 149.5 MiB。
- 独立检查验证 360 个文件校验和，确认 120 本除已记录目录标签转换外正文与资源保持来源内容；所有源 commit 固定。
- 工具回归 9 项通过。JSON、CSV、书单、许可及逐书报告已生成。
- 内容发布状态保持 draft；App 内读听/VoiceOver 与上架编辑复核是下一阶段门槛，本计划未部署生产资源或实现书城 UI。

交付入口：[英文精选内容交付](../../book-catalog/README.md)。
