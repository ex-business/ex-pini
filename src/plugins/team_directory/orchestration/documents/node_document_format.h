#pragma once
#include <QString>
namespace exagent::teams::orchestration {
// 展示约定不改变任务协议：严格JSON节点仍由现有解析器处理，普通成果按独立文档组织。
inline QString nodeDocumentFormat() {
    return QStringLiteral("\n\n节点成果排版：只交付当前任务的独立成果，不粘贴整个会话或其他节点全文。普通文本使用清晰标题、简短结论、职责相关章节、证据与待验证项；代码标注语言并避免整篇放入代码块。若任务要求严格JSON，优先保留原schema与字段，不输出额外Markdown或过程commentary；仅在允许的summary文本中分段。需求岗位交付需求文档与验收标准；评审交付评分、评审报告和返工条件；开发交付实现说明、真实代码与必要流程图（Mermaid围栏）；UI交付实际Logo、设计稿与设计标准；测试交付实际验证报告、用例和证据，不新增或运行单元测试。文件必须实际存在且属于授权目录，用Markdown相对链接列出；不能写入时明确未生成。不要因排版更改评分、审批或执行状态。\n");
}
}
