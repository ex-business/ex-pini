pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design

Control {
    id:root
    required property ChatController controller
    property string requirementId:""
    property string projectId:""
    property bool readingDocument: false
    property bool expandedDocument: false
    readonly property bool documentOnly: readingDocument && (expandedDocument || width < 1000)
    onReadingDocumentChanged: if (!readingDocument) expandedDocument = false
    onRequirementIdChanged: {
        readingDocument = false
        explanation.checked = false
        const viewport = relatedList.contentItem as Flickable
        if (viewport) viewport.contentY = viewport.originY
    }
    onProjectIdChanged: readingDocument = false
    readonly property var runtime:controller.teamRuntime
    readonly property bool selecting:conversation.selecting
    readonly property var record:(runtime.data.requirements || []).find(r=>r.id===requirementId && r.project===projectId) || ({})
    readonly property var version:record.versions?.[record.versions.length-1] || ({})
    // 新需求确认后升级同一会话归属，页面同步引用正式需求，不复制历史或丢失草稿。
    function restoreRequirement(){
        if(!requirementId && conversation.sessionId){const id=runtime.configurationRequirement(conversation.sessionId);if(id)conversation.preserveIdentity(()=>{root.requirementId=id})}
    }
    Connections {target:root.runtime;function onChanged(){Qt.callLater(root.restoreRequirement)}}
    signal conversationRequested(string session, string task, var anchor)
    signal detailsRequested(string project,string requirement)
    signal backRequested()
    signal workspaceRequested()
    signal fileRequested(string path)
    signal imageRequested(var image)
    signal approvalRequested()
    background:Rectangle {color:Design.Theme.background}
    contentItem:ColumnLayout {
        spacing:0
        Design.ConversationPageHeader {
            Layout.fillWidth: true
            title: Design.UiText.get("需求与计划")
            subtitle: [root.controller.projectName, root.version.name].filter(Boolean).join(" / ")
            workspaceEnabled: !!conversation.sessionId
            contextEnabled: !root.readingDocument
            contextVisible: conversationLayout.contextVisible
            actionsVisible: true
            onBackRequested: root.backRequested()
            onWorkspaceRequested: root.workspaceRequested()
            onContextRequested: conversationLayout.toggle()
            onActionsRequested: anchor => requirementMenu.popup(anchor, 0, anchor.height)
        }
        Item {
            id: readingArea
            Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumWidth: 0
        // 阅读面板与会话各保留一个实例；展开和缩窄只调整可见区域，避免销毁草稿及批注。
        Design.ConversationSplitView {
            id:conversationLayout
            contextEnabled: !root.readingDocument
            visible: !root.documentOnly
            width: Math.max(0, readingArea.width - (root.readingDocument && !root.documentOnly ? 424 : 0))
            height: readingArea.height
            Design.ConfigurationConversationPane {
                id:conversation
                anchors.fill:parent;anchors.margins:24
                controller:root.controller;kind:root.requirementId?3:4;ownerId:root.requirementId || root.projectId;projectId:root.projectId
                onFileRequested:path=>root.fileRequested(path)
                onImageRequested:image=>root.imageRequested(image)
                onApprovalRequested:root.approvalRequested()
            }
            contextContent: Pane {
                anchors.fill:parent;padding:16
                background:Rectangle {color:Design.Theme.sidebar}
                contentItem:ColumnLayout {
                    spacing: 8
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Label {
                            Layout.fillWidth: true
                            text: Design.UiText.get("关联会话")
                            color: Design.Theme.text
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                        Design.DialogAction {
                            id: explanation
                            visible: !!root.record.id
                            quiet: true
                            checkable: true
                            text: Design.UiText.get(checked ? "收起说明" : "说明")
                            font.pixelSize: 12
                            ToolTip.text: Design.UiText.get("查看说明与计划阶段")
                            ToolTip.visible: hovered
                        }
                        Design.IconButton {
                            iconName: "right"
                            tooltip: Design.UiText.get("收起") + " · " + Design.UiText.get("关联会话")
                            onClicked: conversationLayout.closeContext()
                        }
                    }
                    ScrollView {
                        id: relatedList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        contentWidth: availableWidth
                        clip: true
                        ColumnLayout {
                            width: relatedList.availableWidth
                            spacing: 12
                            Label {
                                visible: explanation.visible && explanation.checked
                                Layout.fillWidth: true
                                text: Design.UiText.get("需求文档、审核与任务仍保留原版本归属；在会话中讨论，确认后进入实施。")
                                wrapMode: Text.Wrap
                                color: Design.Theme.secondary
                                font.pixelSize: 12
                            }
                            Design.RequirementRelatedConversations {
                                Layout.fillWidth: true
                                runtime: root.runtime
                                projectId: root.projectId
                                requirementId: root.requirementId
                                revision: root.version.revision || 0
                                mainConversation: true
                                showPlan: explanation.checked
                                onMainRequested: {
                                    if (conversationLayout.compact) conversationLayout.closeContext()
                                    conversation.focusDraft(conversation.sessionId)
                                }
                                onConversationRequested: (session, task, anchor) => root.conversationRequested(session, task, anchor)
                            }
                            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Design.Theme.border }
                            Label {
                                Layout.fillWidth: true
                                text: Design.UiText.get("文档与成果在消息中查看")
                                font.pixelSize: 12
                                color: Design.Theme.secondary
                                wrapMode: Text.Wrap
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                visible: !!root.record.id
                                spacing: 4
                                Design.DialogAction {Layout.fillWidth:true;quiet:true;text:Design.UiText.get("需求文档");onClicked:root.readingDocument=true}
                                Design.DialogAction {Layout.fillWidth:true;quiet:true;text:Design.UiText.get("需求文档与任务");onClicked:root.detailsRequested(root.projectId,root.requirementId)}
                            }
                        }
                    }
                }
            }
        }
        Design.RequirementDocumentReader {
            visible: root.readingDocument
            x: root.documentOnly ? 0 : readingArea.width - width
            width: root.documentOnly ? readingArea.width : 424
            height: readingArea.height
            expanded: root.expandedDocument
            canResize: root.width >= 1000
            onResizeRequested: root.expandedDocument = !root.expandedDocument
            controller: root.controller; record: root.record
            canQuote: !!conversation.sessionId && root.controller.currentSessionId === conversation.sessionId
                      && conversation.inputReady && root.controller.projects.writable
            onQuoteRequested: reference => {
                if (conversation.appendDraftReference(reference)) root.readingDocument = false
            }
            onCloseRequested: root.readingDocument = false
        }
        }
    }
    Design.ContextMenu {
        id:requirementMenu
        // 关联侧栏收起后仍能进入文档和工作区，窄窗口不能丢失专业入口。
        Design.ContextMenuItem {text:Design.UiText.get("需求文档");enabled:!!root.record.id;onTriggered:root.readingDocument=true}
        Design.ContextMenuItem {text:Design.UiText.get("需求文档与任务");enabled:!!root.record.id;onTriggered:root.detailsRequested(root.projectId,root.requirementId)}
        Design.ContextMenuItem {text:Design.UiText.get("查看工作区");enabled:!!conversation.sessionId;onTriggered:root.workspaceRequested()}
    }

}
