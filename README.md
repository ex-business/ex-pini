<h1 align="center">Pini Agent</h1>
<p align="center"><strong>你提需求，AI 团队分工设计、开发和测试。</strong></p>

**Pini Agent 是一款桌面 AI 协作工作台。** 它让多个 AI 员工在同一个项目里交接任务，省去你在不同聊天窗口之间反复复制需求、转发文件、追问进度的工作。

以官网改版为例，你可以先确认原型，再让团队开发。最后在主会话里收到**设计稿、源码和测试报告**，点开就能核对。

### 把第一个项目交给 AI 团队

1. [启动桌面应用](docs/USAGE.md#启动最新-main)，在「账号与模型设置」中接入模型。
2. 新建项目，绑定工作目录，在「项目团队与流程」里选择团队和流程。
3. 打开「项目主会话」，发送你的目标。可以直接试试这句话。

> 帮我改版官网首页，让第一次来的访客看懂产品能做什么。先给我看原型，确认后再开发。交付时附上源码和手机端测试报告。

<p align="center">
  <a href="#团队会话"><img src="branding/pini-agent/goal.gif" width="30%" alt="提出目标，查看团队分工"></a>
  &nbsp;
  <a href="#协作流程"><img src="branding/pini-agent/team.gif" width="30%" alt="查看团队协作流程"></a>
  &nbsp;
  <a href="#交付成果"><img src="branding/pini-agent/delivery.gif" width="30%" alt="打开交付文件和验收报告"></a>
</p>
<p align="center"><a href="#团队会话">团队会话</a>　→　<a href="#协作流程">协作流程</a>　→　<a href="#交付成果">交付成果</a></p>

*官网改版示例 · 以下三张图为 Figma 界面设计预览，点击可查看高清原图。*

## 团队会话

还没有团队？在团队主会话里说「给官网组建五人团队，前后端并行开发」。查看 AI 提出的分工，确认后应用。需要员工修改文件时，单独授予工作区写入权限。

[![团队主会话设计预览，右侧列出产品经理、设计师、前端、后端和测试工程师](branding/pini-agent/team-chat.png)](branding/pini-agent/team-chat.png)

## 协作流程

平时在会话里沟通，想看进度时再展开流程图。这个例子里，设计完成后前后端并行开发，测试发现缺陷就退回对应任务，复验通过后进入整体验收。

[![研发交付流程设计预览，展示并行开发、测试返工和整体验收](branding/pini-agent/workflow.png)](branding/pini-agent/workflow.png)

## 交付成果

从主会话打开交付文件，查看原型、代码和测试报告。发现问题时，可以引用报告里的具体段落，告诉团队「只修复手机菜单，保留桌面布局，复测后附上操作记录」。核对新版本的结果后，再确认验收。

[![交付成果设计预览，左侧选择文件，中间阅读验收报告，右侧查看本轮交付](branding/pini-agent/deliverables.png)](branding/pini-agent/deliverables.png)

## 设计与架构

**会话是主入口，流程按需展开。** 每个角色可以使用不同的模型和技能，交付文件与原任务、版本和验证记录关联。

| 模块 | 职责 |
| --- | --- |
| [桌面端](ui/ExAgent/App/) | 用 Qt Quick 展示会话、流程图和文件预览。 |
| [运行时](src/runtime/) | 在后台协调任务执行、状态同步和恢复。 |
| [插件](src/plugins/) | 接入模型、编辑器、终端和文件查看器。 |

目前优先支持 macOS。项目文件保存在本地工作区，使用外部模型前请确认发送内容和访问权限。

[使用与构建](docs/USAGE.md) · [架构设计](docs/ARCHITECTURE.md) · [更新记录](docs/CHANGELOG.md)
