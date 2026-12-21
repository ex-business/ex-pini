set_source_files_properties(WorkbenchPreferences.qml ChatPreferences.qml Theme.qml UiText.qml InteractionMotion.qml PerformanceTrace.qml BlockRendererRegistry.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_qml_module(ex_agent_workbench
    STATIC
    URI ExAgent.App
    VERSION 1.0
    RESOURCES assets/figma/avatar-0.svg assets/figma/avatar-1.svg assets/figma/avatar-2.svg assets/figma/avatar-3.svg assets/figma/avatar-4.svg assets/figma/avatar-5.svg
        assets/figma/human-participation-dark.svg assets/figma/human-participation.svg assets/figma/notification.svg assets/figma/notification-dark.svg assets/figma/team-dark.svg assets/figma/branch-dark.svg assets/figma/folder-dark.svg assets/figma/settings-dark.svg assets/figma/link-dark.svg assets/pini.png assets/figma/team.svg assets/figma/branch.svg assets/figma/folder.svg assets/figma/folder-open.svg assets/figma/settings.svg assets/figma/link.svg assets/figma/search.svg assets/figma/logo.svg
    SOURCES ${CMAKE_SOURCE_DIR}/src/plugins/avatar/avatar_plugin.h ${CMAKE_SOURCE_DIR}/src/plugins/avatar/avatar_plugin.cpp
    QML_FILES
        components/InterfaceLabel.qml components/WorkbenchTab.qml components/WorkflowProgressPane.qml components/ProjectDeliverables.qml components/EvidenceRunDialog.qml components/ProjectRunPanel.qml components/SidebarNavigationItem.qml components/WorkflowDesigner.qml components/GraphRecoveryDialog.qml components/WorkflowGraphRunPane.qml components/WorkflowRunMessageFeed.qml components/GraphParticipationDialog.qml components/WorkflowConnectionEditor.qml components/ProjectContextSummary.qml components/ProjectRoutingDialog.qml components/WorkflowLibrary.qml components/WorkflowGraph.js
        components/WorkbenchPageHeader.qml components/WorkbenchEmptyState.qml components/TeamOverviewCard.qml components/TeamOverview.js
        components/NodeNetworkDialog.qml
        components/TeamWorkspaceDialog.qml components/TeamSkillEditor.qml components/TeamRunDialog.qml components/TeamPlanPane.qml components/TeamReplanControls.qml components/TeamReviewFeedback.qml components/TeamWorkflowCard.qml components/TeamWorkflowDetails.qml components/TeamWorkflowPresentation.js
        components/SharingLifecycleSection.qml
        components/MobileAccessDialog.qml
        components/SshWorkspaceDialog.qml
        components/SshDeploymentPane.qml components/SshTransferPane.qml components/SshRequestQueue.qml components/RemoteAgentPanel.qml components/RemoteWorkspaceDialog.qml
        components/DialogTextArea.qml components/BotManagerDialog.qml
        components/BotExtensionsDialog.qml components/BotChannelActivity.qml components/BotSessionBar.qml
        components/PluginSettingsDialog.qml components/PluginManagerDialog.qml components/PluginManagerPane.qml
        components/BuiltinPluginsPane.qml components/PluginRuntimeStatus.qml components/PluginEntryModel.qml
        components/CodePluginView.qml
        components/PluginSourceDialog.qml
        components/SupervisionDialog.qml
        components/NetworkWorkersDialog.qml
        components/ProjectTaskDialog.qml components/WorktreeResourcesDialog.qml
        components/SessionMailDialog.qml
        components/docking/LayoutPreferences.qml components/docking/PanelTree.js components/docking/DockSurface.qml components/docking/DockPanel.qml components/docking/PanelMoveDialog.qml components/docking/LegacyPanelLayout.qml
        Main.qml WorkbenchPreferences.qml ChatPreferences.qml Theme.qml UiText.qml InteractionMotion.qml PerformanceTrace.qml BlockRendererRegistry.qml
        components/PressFeedback.qml components/HoverTint.qml components/DisclosureHeight.qml components/DisclosureEntrance.qml components/MotionRegistration.qml components/DisclosureRotation.qml
        components/WindowEntrance.qml components/BlockHeader.qml components/ActivityGroupHeader.qml
        components/BlockRenderer.qml components/BlockWindowManager.qml
        components/media/MediaSession.qml components/media/MediaButton.qml
        components/media/ImageTile.qml components/media/MediaToolButton.qml components/media/MediaViewerChrome.qml
        components/media/MediaCanvas.qml components/media/MediaPreview.qml
        components/media/MediaControls.qml components/media/MediaThumbnails.qml components/media/MediaViewer.qml
        components/blocks/BlockRendererContent.qml
        components/blocks/TextBlockRenderer.qml components/blocks/CodeBlockRenderer.qml
        components/blocks/ChartBlockRenderer.qml components/blocks/ImageBlockRenderer.qml
        components/blocks/ImageSequenceRenderer.qml components/blocks/UnknownBlockRenderer.qml
        components/DefaultAvatar.qml components/EntranceMotion.qml components/BrandMark.qml components/PiniMascot.qml components/Icon.qml components/IconButton.qml
        components/ContextMenu.qml components/ContextMenuItem.qml
        components/ConversationSplitView.qml components/ConversationContextHeading.qml components/ConversationPageHeader.qml components/WindowHeadingRow.qml components/ConversationHeaderTitle.qml components/ConversationOrigin.qml components/ConversationRelatedItem.qml components/SessionConversationContext.qml components/DesktopCommands.js components/WorkspaceCommands.js components/ConversationTaskNavigation.js components/RequirementConversationPresentation.js
        components/ContentTransitionLoader.qml
        components/EmployeeIdentity.qml
        components/ProjectGroupManageDialog.qml components/ProjectGroupDialog.qml components/FolderWorkspaceDialog.qml components/Sidebar.qml components/ProjectConversationTree.js components/SidebarModeButton.qml components/ProjectTreeRow.qml components/SkillCenter.qml components/EmployeeWorkbench.qml components/EmployeeDetailsPane.qml components/EmployeeConversationPane.qml components/ScopedConversationPane.qml components/ConversationEntryList.qml components/ConversationStart.qml components/ConfigurationConversationPane.qml components/ConfigurationProposalCard.qml components/TriggerPresentation.js components/TeamConversationDetails.qml components/DeliveryEvidence.qml components/EvidenceReceipt.js components/DeliveryReportFeed.qml components/ConversationProgress.qml components/ConversationDelivery.qml
        components/ThreadSidebar.qml components/ThreadProgress.js components/ThreadProgressPane.qml
        components/ThreadEvidence.qml components/ThreadStage.qml components/ThreadAvatar.qml
        components/ThreadAccessNotice.qml
        components/ParallelDelivery.qml components/ConversationFlowView.qml components/RequirementConversationWorkspace.qml components/RequirementDocumentContents.qml components/RequirementDocumentReader.qml components/RequirementRelatedConversations.qml components/RequirementDocumentAnnotations.qml components/WorkflowConversationContext.qml
    components/WorkflowDecision.qml components/WorkflowDecisionHistory.qml components/WorkflowSettings.qml
    components/WorkflowTriggerIntroduction.qml
    components/WorkflowTriggerSummary.qml components/TriggerEventActionDialog.qml components/EmployeeParticipationPane.qml components/EmployeeList.qml components/EmployeeTaskHistory.qml components/TeamWorkbench.qml components/ProjectWorkbench.qml components/ProjectTaskResult.qml components/ProjectTaskHistoryDialog.qml components/ProjectTaskHistory.qml components/FlowHealth.qml components/RequirementFlowComposer.qml components/RequirementFlowPane.qml components/ProjectRequirementDialog.qml components/RequirementActivityMessage.qml components/ProjectRequirementPane.qml components/ProjectVersionDialog.qml components/ProjectVersionBoard.qml components/VersionTaskCard.qml components/VersionStageColumn.qml components/ProjectNodeDocument.qml components/ProjectTaskPane.qml components/ProjectTaskComposer.qml components/NodeWorkbench.qml components/EmployeeDocumentReader.qml
        components/NodeDocumentReader.qml components/NodeFilesPane.qml components/NodeDiscussionPane.qml components/MessageFlowBody.qml components/MessageFlowEntry.qml components/DesignAttachmentPlugin.qml components/FlowDisclosure.qml components/FlowFormats.js components/MessageFlowPresentation.js components/NodeDocumentPresentation.js components/VerdictPresentation.js components/ProjectTaskPresentation.js components/ProjectEntryCard.qml components/AgentApprovalDialog.qml components/WorkspaceActivityDialog.qml components/GlobalNavigation.qml components/browser/WorkspaceBrowser.qml components/browser/BrowserPages.qml components/browser/DesignPicker.qml components/JumpTargets.js components/QuickOpenDialog.qml components/NotificationInbox.qml components/NotificationFeed.qml components/NotificationProjection.js components/NotificationGroups.qml components/WorkflowOverview.qml components/WorkflowOverviewCanvas.qml components/CompactNavigation.qml components/NotificationWorkspace.qml components/NativeAgentSettings.qml components/AccountProfilesDialog.qml components/ModelRelayDialog.qml components/PrFollowDialog.qml components/AcpConnectionForm.qml components/AgentSettings.qml components/ConversationTransferDialog.qml components/Composer.qml components/FollowUpQueue.qml components/AcceptanceConversationContext.qml components/InformationRequestDialog.qml components/HumanParticipationCard.qml components/ParticipationPresentation.js components/ParticipationImpact.qml components/ParticipationTimingDialog.qml components/ParticipationNotifications.qml
        components/ExecutionIndicator.qml components/ComposerToolbar.qml components/PlanningAccessButton.qml components/MessageActions.qml
        components/UserMessageBubble.qml
        components/SelectionSurface.qml components/SelectableText.qml components/SendButton.qml
        components/MessageLayoutReservation.qml components/ScrollRenderPolicy.qml components/HistoryPagePreloader.qml components/ConversationReading.qml components/ChatScrollView.qml components/ChatSelectionLayer.qml components/ChatSelectionPart.qml
        components/SelectionAutoScroll.qml
        components/EmptyWorkspacePanelPolicy.qml components/SettingsPage.qml components/SettingsModulePage.qml components/AppearanceSettingsPane.qml components/LayoutSettingsPane.qml components/AppearanceMetrics.qml components/AppearanceSwitch.qml components/AppearanceDialog.qml components/AppearanceThemeCard.qml components/ThemeGallery.qml components/WallpaperPane.qml components/WallpaperControl.qml components/WallpaperProposal.qml components/WallpaperIntent.js components/WallpaperSurface.qml components/SvgWallpaper.qml components/AmbientParticles.qml components/TitleBarDragArea.qml components/WorkspaceTabs.qml components/WorkbenchTitleBar.qml components/WorkspaceEditor.qml components/EditorLanguageTools.qml components/LargeFileEditor.qml components/WorkspaceTextPreview.qml components/WorkspaceMarkdownView.qml components/WorkspaceImageViewer.qml components/WorkbenchWindow.qml components/FilePreview.qml
        components/WorkspaceSourcePlugin.qml components/WorkspaceImagePlugin.qml components/WorkspaceViewerStatus.qml components/WorkspaceWebPlugin.qml components/StructuredDocumentToolbar.qml components/ReadonlyTableView.qml components/WorkspaceTablePlugin.qml components/WorkspacePdfPlugin.qml components/WorkspaceNotebookPlugin.qml
        components/EditorDisplaySettings.qml components/EditorDisplayBinding.qml components/ConfigurationValueHeader.qml components/ChatDisplaySettings.qml components/ChatMenu.qml components/AgentCenterMenu.qml components/AgentHistoryDialog.qml components/TeamNavigationMenu.qml components/ConnectionsMenu.qml components/DeveloperToolsMenu.qml components/SessionConsoleWindow.qml components/WorkbenchDialogActions.qml components/WorkbenchConfirmDialog.qml components/WorkbenchDialog.qml components/DialogCheckBox.qml components/DialogAction.qml components/DialogInput.qml components/DialogSelect.qml components/ConfigurationCatalog.js components/EditorTerminalSettings.qml components/LanguageSettings.qml components/TerminalDisplaySettings.qml components/TerminalSettings.qml components/TerminalPane.qml components/TerminalAction.qml components/TerminalHistoryDialog.qml components/AgentLauncher.qml components/AgentProfiles.js
        components/AgentActivityDialog.qml
        components/ShellPresentation.js components/BlockGeometry.js components/ProsePreparation.qml components/MarkdownText.qml components/TableRulesOverlay.qml
        components/ToolActivityRow.qml components/MessageAttachments.qml
        components/ImagePreview.qml components/ChangesSummary.qml
        components/MessageContent.qml
        components/ConversationReadingArea.qml components/DocumentReaderToolbar.qml components/MessageReadingArea.qml
        components/ConversationDocumentCard.qml components/TaskFilePreview.qml
        components/FinalDeliveryMessage.qml components/GraphDeliveryFiles.qml components/AcceptanceMessage.qml components/AcceptanceFileIndex.qml components/AcceptancePresentation.js
        components/TaskMessageLinks.qml components/TaskDeliverablesCard.qml components/DeliveryFilePicker.qml components/TaskDeliverableReader.qml
        components/MessageDelegate.qml components/DispatchDisclosure.qml components/CodeBlock.qml
        components/EmptyState.qml
        components/ChangedFilesCard.qml components/NavigationRail.qml components/NavigationRailButton.qml components/WorkspaceMenu.qml
        components/FileBrowser.qml components/FilePanel.qml components/FileBreadcrumbs.qml components/FileBrowserNavigation.qml components/WorkspaceGitChanges.qml components/WorkspaceTasksDialog.qml components/TaskCenterDialog.qml components/TaskIssueEditor.qml components/TaskPullReviewPane.qml components/DiffScopeBar.qml components/GitActionBar.qml components/DiffReviewDialog.qml
        components/SmoothWheel.qml components/WheelKinetics.qml
        components/ChatOverview.qml
)
target_link_libraries(ex_agent_workbench PUBLIC ex_agent_chat Qt6::Quick Qt6::QuickControls2)
target_link_libraries(ex-agent-code PRIVATE ex_agent_workbenchplugin)

target_include_directories(ex_agent_workbench PRIVATE "${CMAKE_SOURCE_DIR}/src/plugins/avatar")
