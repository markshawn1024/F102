<p align="center">
  <img src="F102/Assets.xcassets/AppIcon.appiconset/F102-512@1x.png" width="136" height="136" alt="F102">
</p>
<h1 align="center">F102 · Mac 纪录片制作工具</h1>
<p align="center">
  写采访提纲，画分镜，排拍摄日，把选好的片段交给剪辑师。<br>
  <strong>macOS 14+ · Apple Silicon · 简体中文 · 本地优先</strong>
</p>
<p align="center">
  <a href="https://github.com/markshawn1024/F102/releases/download/v2.1.0/F102-2.1-macOS-arm64.dmg"><strong>下载 F102 2.1</strong></a>　·　
  <a href="https://github.com/markshawn1024/F102/releases/download/v2.1.0/F102-2.1-Trial-arm64.zip">试用完整示例</a>　·　
  <a href="Batch2-Trial.zh-CN.md">十分钟上手</a>
</p>

## 已实现的功能

**故事按叙事顺序写，现场按拍摄条件排。** 采访临时改到第二天，可以把整组镜头拖到新的拍摄日。F102 会重新计算收工时间，列出通告需要更新的内容，同时保留原来的分镜顺序和已确认的通告。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/stripboard-dark.png">
  <img src="docs/images/stripboard-light.png" alt="《数字人下班以后》的排期板。两天拍摄计划、待排区以及第 03 场的工时和机位设置。">
</picture>

*《数字人下班以后》试拍项目 · 6 场、8 镜、2 个拍摄日。第 03 场的两个镜头共用 40 分钟，手部补镜仍在待排区。*

| 工作区 | 可以做什么 |
| --- | --- |
| **创作** | 写人物小传、采访提纲和脚本。在 Moodboard 整理人物、构图和光影参考，选一段文字就能创建镜头。 |
| **分镜** | 在分镜表里选景别、运镜和参数，切到故事板看镜头衔接。支持多选拖动、锁号、补号和参考图版本回退。 |
| **制片统筹** | 用顺场表看故事顺序，用分景表归并实际拍摄地。在排期板（Stripboard）上拆合拍摄条、跨日移动、另排补拍，检查人员和机位冲突。 |
| **拍摄日** | 安排布光、采访、转场与休息，绘制机位灯光图。计划有变时逐项核对通告，保留手工填写的到场时间、停车说明等信息。 |
| **素材** | 按日期、场景、摄影师、机位或标签找素材。在缩略图时间线上标入出点、命名选段、整理精选。支持匹配 Sony 相机 LUT 和手动导入，保留原片名称与位置。 |

| 分镜表 · 调整镜头参数 | 故事板 · 检查画面衔接 |
| :---: | :---: |
| ![分镜表与选中镜头的景别参数](docs/images/shot-list.png) | ![同一份分镜稿的故事板视图](docs/images/storyboard.png) |

### 2.1 新增选片时间线

一条采访里有两句好用的回答，可以分别圈出、命名，再按叙事顺序加入精选。缩略图时间线支持 **1–32 倍缩放**。点已保存的片段就能回看，调整范围后仍保留评分、标签和精选顺序。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/timeline-dark.png">
  <img src="docs/images/timeline-light.png" alt="C0041.MP4 合成素材的选片时间线。黄色手柄选中 90 帧，下面有开场和转场两个片段。">
</picture>

保留完整的 Sony 卡目录时，F102 会核对 S-Log3 的色域和相机记录指定的 LUT。匹配成功后，播放器和时间线缩略图同步预览，随时可以切回原片。也可[手动导入 .cube](docs/Guide.zh-CN.md#21-视频预览与相机-lut)。LUT 只用于选片预览。

### 导出与交接

**交付给摄制组**　创作稿、分镜表、故事板、顺场表、分景表、排期板、拍摄计划、通告单和机位灯光图均可导出 A4 PDF。机位灯光图还可导出 PNG。

**交付给剪辑师**　导出 Final Cut Pro 用的 FCPXML、DaVinci Resolve 用的 Final Cut Pro 7 XML，以及素材、选段和标记 CSV。精选时间线对帧率和音轨有要求，交接前请看[支持范围与核对方式](docs/Guide.zh-CN.md#交接复核)。

## 下载与使用

适用于配备 Apple 芯片的 Mac，系统需为 macOS 14 或更新版本。两个下载包都包含完整应用，**任选一个即可**。

| 用途 | 下载 | 打开方式 |
| --- | --- | --- |
| 先体验制片流程 | [隔离试用包 ZIP](https://github.com/markshawn1024/F102/releases/download/v2.1.0/F102-2.1-Trial-arm64.zip) | 完整解压，退出其他 F102，双击 `隔离试用.command`。确认窗口显示「隔离工作区」。示例和修改保存在独立目录，AI 使用本地模拟。 |
| 使用自己的项目 | [正式安装包 DMG](https://github.com/markshawn1024/F102/releases/download/v2.1.0/F102-2.1-macOS-arm64.dmg) | 打开镜像，把 `F102.app` 拖到「应用程序」，推出镜像后从「应用程序」启动。直接打开应用会使用正式资料库。 |

> **首次打开**　v2.1.0 使用本地临时签名，尚未经过 Apple 公证。若 macOS 拦截，请先核对[发布来源和 SHA-256](https://github.com/markshawn1024/F102/releases/tag/v2.1.0)，参阅 [Apple 的安全打开说明](https://support.apple.com/zh-cn/102445)。请勿关闭系统防护。
>
> **已有旧版项目**　退出所有版本，保留旧应用，完整备份 `~/Library/Application Support/F102/` 后再升级。新格式无法由旧版安全写回。[升级与回退步骤](Batch2-Trial.zh-CN.md#使用正式库升级与回退)

### 用试拍项目完成一次临时改期

1. 在「制片统筹 → 排期板」拖住「查看直播数据」左侧的拖柄，放到 DAY 02「转场至南山」之后。确认后，第一天缩短为 **75 分钟**，第二天延长为 **220 分钟**，预计 **20:10** 收工。
2. 进入「拍摄日」，把 05 号条从 50 分钟改成 55 分钟。打开通告单 V2 草稿，逐项核对变化。新计划在 **20:15** 收工，V1 仍保留原安排。
3. 按 ⌘S 保存。下次用同一个启动器打开，可以从上次的排期继续。想再拍一次请选「补拍」，原来的拍摄安排会保留。

### 只负责筛片？从「素材」直接开始

1. 选择「打开素材文件夹」。试用时打开包内的「测试素材」，正式使用时选择已备份的素材目录。
2. 点时间线缩略图，按 **I** 设入点、**空格** 播放或暂停、**O** 设出点。也可以按住 **⇧** 拖选。拖动黄色手柄微调，出点包含当前帧。
3. 填写片段名，点「加入精选」保存。再点「新选段」继续挑选。在「精选」中排好顺序，点「交给剪辑师」选择交接格式。

[十分钟试用说明](Batch2-Trial.zh-CN.md) · [进阶操作与源码构建](docs/Guide.zh-CN.md) · [2.1 发布与验证记录](https://github.com/markshawn1024/F102/releases/tag/v2.1.0)

## 技术架构

F102 是用 Swift 编写的原生 macOS 应用。项目资料保存在本机，创作、制片和素材整理均可离线使用。

| 层次 | 实现与设计取舍 |
| --- | --- |
| [窗口与交互](F102/Application.swift) | SwiftUI 组织工作区和检查器，AppKit 处理原生窗口、键盘和[排期板拖放](F102/StripboardDrag.swift)。 |
| [制片数据](F102/ProductionPlan.swift) | 分镜描述要拍什么，排拍记录哪天拍、拍几次。两者用稳定 ID 关联。排期板和单日计划共享同一组执行记录，[通告](F102/Notices.swift)按版本保留快照。 |
| [本地存储](F102/Workspace.swift) | 稿件与关联数据写入 drafts.json，导入的图片保存在 Images。[SQLite 索引](F102/Media.swift)单独保存素材引用和人工整理结果。 |
| [媒体预览](F102/Viewer.swift)与[输出](F102/Delivery.swift) | AVFoundation 和 AVKit 负责播放。[选片时间线](F102/SourceFilmstrip.swift)按原片的帧时间戳提取可见缩略图，与播放器共用 [Core Image 调色逻辑](F102/CameraLook.swift)。剪辑交接保留源时间信息。[印刷输出](F102/Print.swift)使用 PDFKit。 |
| [AI 服务](F102/Bailian.swift) | 百炼连接配置与[请求处理](F102/Assistant.swift)分开，凭证保存在本机钥匙串。试用包使用[离线模拟](F102/OfflineReview.swift)。 |

## 参考项目与工作流

- **分镜设计参考**　[闪电分镜](https://apps.apple.com/cn/app/%E9%97%AA%E7%94%B5%E5%88%86%E9%95%9C/id1615425017) 展示了从填写镜头参数到预览故事板的流程。F102 让两种视图共用一份镜头数据，便于在现场调整拍摄顺序。
- **排期工作流对照**　[StudioBinder 的 Stripboard](https://www.studiobinder.com/film-scheduling-software/) 可用于了解拍摄条与拍摄日的组织方式。F102 还允许没有分镜的采访先按整场排期，之后再补入镜头。
- **剪辑交接依据**　Final Cut Pro 参考 [Apple FCPXML 规范](https://developer.apple.com/documentation/professional-video-applications/fcpxml-reference)。DaVinci Resolve 参考 [Blackmagic Design 使用手册](https://documents.blackmagicdesign.com/UserManuals/DaVinci_Resolve_20_Reference_Manual.pdf#page=155) 中的 XML 导入流程。本版已做文件结构检查，尚未在两款剪辑软件中重新实测导入。

## 为什么选择阿里云百炼

拍摄同一个镜头，策划需要从中文采访稿里拆出画面，摄影需要看懂参考图里的光线和构图，导演可能还想先看线稿、再决定是否生成精细图。百炼让团队可以用同一套服务完成这三件事。

- **一套配置覆盖文字、读图与出图。** 文字与[视觉理解](https://help.aliyun.com/zh/model-studio/qwen-vl-compatible-with-openai)共用兼容接口，[千问图像生成与编辑](https://help.aliyun.com/zh/model-studio/qwen-image-generation-and-editing-api-reference)负责分镜参考画面。用户可以为线稿和精细图分别设置模型。
- **按任务决定是否调用。** 写提纲、拆镜、分析视觉参考和生成分镜图都由用户发起。发送前可检查选中的文字与图片，生成结果经确认后才采用。已有手绘图或勘景照也可以直接导入。
- **便于区分团队的服务配置。** F102 按地域和业务空间管理密钥与请求地址。更换项目环境时可以分别核对文字、读图和出图权限。各地域可用模型及凭证范围以[百炼官方说明](https://help.aliyun.com/zh/model-studio/get-api-key/)为准。

正式模式按 **⌘,** 打开设置，选择地域、按需填写业务空间 ID，导入自己的 API Key 后再测试。在线测试和生成可能计费。未配置密钥也能完成手动作业。拍摄原片不会作为 AI 输入自动上传。
