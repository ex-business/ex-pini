pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.Chat
import "NotificationProjection.js" as Projection
import ExAgent.App as Design

Item {
    id: hub
    required property QtObject chat
    required property WorkspaceController workspace
    required property Design.SessionConsoleWindow terminals
    property var beforeNavigate: null
    function visibleNotices(countOnly = false) {
        if (!notices.entries.length || !chat.teamRuntime) return []
        return Projection.project(notices.entries, chat.teamRuntime.employeeInboxContexts(notices.entries),
                                  chat.projects.rows, chat.teamRuntime.data.participations, countOnly ? null : chat.agent, notices,
                                  countOnly ? [] : hub.terminals.activityRows)
    }
    // 未读只看授权归属和已读标记。审批队首、终端待输入仅影响待办状态，打开通知时再实时核对。
    property int directoryRevision: 0
    Connections {
        target: hub.teams
        function onChanged() { ++hub.directoryRevision }
    }
    readonly property int unread: {
        const revision = directoryRevision
        return visibleNotices(true).filter(row => !row.read).length
    }
    readonly property NotificationCenter notificationCenter: notices
    property string notificationError:""
    signal revealChat()
    signal currentNoticeVisited()
    signal employeeNoticeVisited(var entry)
    signal revealFiles()
    signal activateHost()
    signal teamTargetRequested(var row)
    signal inboxRequested()
    readonly property var teams: hub.chat.directory
    NavigationGuard { id: guard }
    function begin(files: bool) { if (!guard.blocked(jumpDialog)) { teams.reload(); hub.activateHost(); jumpDialog.begin(files) } }
    function queryTargets(query: string): var {
        teams.reload()
        return jumpDialog.queryTargets(query)
    }
    // 命令行索引独立于用户正在输入的快速打开窗口。
    QuickFileIndex { id: commandFiles }
    property string commandRoot: ""
    property string commandProject: ""
    property string commandWorkspace: ""
    property string scanId: ""
    function queryFiles(p, start) {
        if(chat.previewMode || !workspace.writableWorkspace || workspace.rootPath!==chat.workspacePath ||
           p.project!==chat.currentProjectId || p.workspace!==chat.currentWorkspaceId)
            return {failure:"当前工作区已变化。"}
        if(start) {
            commandRoot=workspace.rootPath
            commandProject=p.project
            commandWorkspace=p.workspace
            scanId=Date.now().toString(36)+"-"+Math.random().toString(36).slice(2)
            commandFiles.scan(commandRoot)
            return {id:scanId,loading:commandFiles.loading}
        }
        if(scanId!==p.id || commandRoot!==workspace.rootPath || commandProject!==p.project ||
           commandWorkspace!==p.workspace)return {failure:"文件索引已变化，请重新扫描。"}
        return {items:commandFiles.matches(p.query,workspace.tabs),loading:commandFiles.loading,limited:commandFiles.limited}
    }
    function showInbox() {
        if (guard.blocked(inbox)) return false
        notificationError = ""
        hub.activateHost()
        hub.inboxRequested()
        return true
    }
    function jump(row, source, notification): bool {
        if (guard.blocked(source)) return false
        const participation = notification && row.requestId
            ? hub.chat.teamRuntime?.openParticipationNotice(row.requestId) || ({}) : ({})
        if(participation.error){notificationError=Design.UiText.error(participation.error);return false}
        if(participation.session){hub.revealChat();return true}
        if (notification && row.requestId) return false
        if (row.team) {
            teams.reload()
            if (!(teams.data.teams || []).some(t => t.id===row.team)) return false
            if (row.member && !(teams.data.members || []).some(m => m.id===row.member && m.teamId===row.team)) return false
            hub.teamTargetRequested(row)
        } else if (row.file) {
            if (workspace.rootPath !== row.root || !workspace.writableWorkspace) return false
            workspace.openWorkspaceFile(row.file)
            hub.revealFiles()
        } else if (row.terminal) {
            if (!terminals.navigationTabs.some(tab=>tab.id === row.terminal)) return false
            terminals.openActivityTab(row.terminal)
        } else {
            // 同会话普通通知只收起通知栏，仍须经过当前授权、审批令牌和已读处理。
            const keepSession = notification && !!row.session && row.session === chat.currentSessionId && !chat.previewMode
            if (row.session) {
                if (!chat.projects.rows.some(r=>r.kind === 3 && r.session === row.session)) return false
                if (!keepSession) chat.selectSession(row.session)
                if (chat.currentSessionId !== row.session) return false
            } else {
                if (!chat.projects.rows.some(r=>r.kind === (row.workspace ? 2 : 1) &&
                        r.project === row.project && r.workspace === row.workspace)) return false
                chat.openProject(row.project,row.workspace)
            }
            if (keepSession) hub.currentNoticeVisited()
            else hub.revealChat()
            if (notification && row.employeeId && row.run) hub.employeeNoticeVisited(row)
            const request=chat.agent.approval
            // 旧通知可返回聊天；只有仍然相同的请求才展示审批面板。
            if (request.token && request.runId === row.run &&
                    (row.token === request.token || notices.matchesRequest(row, request.token)))
                Qt.callLater(hub.approvalRequested, request.token)
        }
        return true
    }
    function choose(row, source, notification) {
        if (beforeNavigate && !beforeNavigate(function() { hub.choose(row, source, notification); })) return;
        // 桌面通知、员工收件箱和全局入口都在跳转前复核，防止缓存通知绕过撤权。
        if (notification) row = visibleNotices().find(entry => entry.id === row.id || entry.previousIds?.includes(row.id))
        if (!row) {
            notificationError = Design.UiText.get("通知目标当前不可用")
            return
        }
        if (jump(row, source, notification)) {
            notificationError=""
            if (notification && hub.chat.projects.writable) notices.mark(row.id, true);
            if (source) source.close();
        } else if (notification) { notificationError=Design.UiText.get("通知目标当前不可用"); if (source) source.unavailable = true; }
        else if (source.files) source.begin(true);
        else source.refreshTargets();
    }
    signal approvalRequested(string token)
    NotificationCenter {
        id: notices
        visibleUnread: hub.unread
        managesBadge: hub.chat.projects.writable
        desktopBody: Design.UiText.get("打开 Pini Agent 查看活动")
        onActivated: id => {
            if (!hub.showInbox()) return
            const entry=hub.visibleNotices().find(r=>r.id === id || r.previousIds?.includes(id))
            if (entry) inbox.visit(entry)
        }
    }
    Design.ParticipationNotifications {runtime:hub.chat.teamRuntime;center:notices;writable:hub.chat.projects.writable}
    Connections {
        target: hub.chat.agent
        function onApprovalArrived(session: string, run: string, token: string, title: string) {
            if (hub.chat.projects.writable) notices.record(NotificationCenter.Attention,session,run,token,title)
        }
        function onRunEnded(session: string, run: string, state: int, title: string) {
            if (hub.chat.projects.writable) notices.record(state===2 ? NotificationCenter.Completed :
                state===4 ? NotificationCenter.Stopped : state===5 ? NotificationCenter.Interrupted : NotificationCenter.Failed,session,run,"",title)
        }
    }
    Connections {
        target: hub.terminals
        function onActivityRowsChanged() { if (hub.chat.projects.writable) notices.observeTerminals(hub.terminals.activityRows) }
    }
    Design.QuickOpenDialog {
        id: jumpDialog; chat: hub.chat; workspace: hub.workspace
        teamData: teams.data
        terminalRows: hub.terminals.activityRows; terminalTabs: hub.terminals.navigationTabs
        onTargetChosen: row => hub.choose(row, jumpDialog, false)
    }
    Design.NotificationInbox {
        id: inbox; terminalRows: hub.terminals.activityRows; center: notices; controller:hub.chat; writable: hub.chat.projects.writable
        onVisit: entry => hub.choose(entry, inbox, true)
    }
    Shortcut { sequence: "Ctrl+P"; context: Qt.ApplicationShortcut; onActivated: hub.begin(true) }
    Shortcut { sequence: "Ctrl+J"; context: Qt.ApplicationShortcut; onActivated: hub.begin(false) }
}
